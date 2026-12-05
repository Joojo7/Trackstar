# shellcheck shell=bash
# The VM layer. Everything that touches Lima lives here, behind small functions
# (vm_create_base, vm_clone, vm_run, vm_delete), so another backend can replace it.

TS_ROOT="${TS_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
TS_LIMA_DIR="${TRACKSTAR_LIMA_DIR:-$TS_STATE_DIR/lima}"

limactl_path() {
  if [ -x "$TS_LIMA_DIR/bin/limactl" ]; then printf '%s\n' "$TS_LIMA_DIR/bin/limactl"
  elif command -v limactl >/dev/null 2>&1; then command -v limactl
  else return 1; fi
}

limactl_run() {
  local bin
  bin="$(limactl_path)" || die "Lima is not installed. Run './trackstar setup'."
  "$bin" "$@"
}

vm_base_name() { printf '%s-base\n' "$VM_PREFIX"; }
vm_job_prefix() { printf '%s-job-\n' "$VM_PREFIX"; }

# Lines of a block of text, indented by N spaces.
indent_lines() {
  local pad line
  pad="$(printf '%*s' "$1" '')"
  while IFS= read -r line || [ -n "$line" ]; do printf '%s%s\n' "$pad" "$line"; done
}

# Image references end up in a shell command inside the VM, so only plain reference characters are allowed.
validate_preload_images() {
  local image
  for image in $PRELOAD_IMAGES; do
    case "$image" in *[!A-Za-z0-9._/:@-]*) die "PRELOAD_IMAGES: '$image' is not a valid image reference" ;; esac
  done
}

# Commands that pull the configured images into the rootless daemon of the base VM.
preload_script() {
  local image
  [ -n "$PRELOAD_IMAGES" ] || return 0
  # shellcheck disable=SC2016
  printf 'sudo -u runner -H env XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" systemctl --user start docker.service\n'
  for image in $PRELOAD_IMAGES; do
    # shellcheck disable=SC2016
    printf 'sudo -u runner -H env XDG_RUNTIME_DIR="/run/user/$uid" DOCKER_HOST="unix:///run/user/$uid/docker.sock" docker pull %s\n' "$image"
  done
}

# Lines that point the job user's rootless Docker daemon at registry mirrors (REGISTRY_MIRRORS).
mirrors_script() {
  local mirror list=""
  for mirror in $REGISTRY_MIRRORS; do list="${list:+$list, }\"$mirror\""; done
  [ -n "$list" ] || return 0
  printf '%s\n' 'sudo -u runner -H mkdir -p /home/runner/.config/docker'
  printf "printf '%%s\\n' '{\"registry-mirrors\": [%s]}' >/home/runner/.config/docker/daemon.json\n" "$list"
  printf '%s\n' 'chown -R runner:runner /home/runner/.config'
}

ROSETTA_BINARY="${TRACKSTAR_ROSETTA_PATH:-/Library/Apple/usr/share/rosetta/rosetta}"

rosetta_installed() { [ -e "$ROSETTA_BINARY" ]; }

# True when the VM should run x86-64 programs: switched on, and this Mac is Apple Silicon.
rosetta_active() { [ "$ROSETTA" = 1 ] && [ "$(host_arch)" = aarch64 ]; }

# The Lima setting that turns Rosetta on. Rosetta is Apple's x86-64 translator; with binfmt on, x86-64
# programs and `--platform linux/amd64` images just run. Intel Macs run x86-64 natively, so it is ignored there.
rosetta_yaml() {
  [ "$ROSETTA" = 1 ] || return 0
  if [ "$(host_arch)" != aarch64 ]; then
    warn "ROSETTA is on, but this Mac is Intel and runs x86-64 natively; ignoring it."
    return 0
  fi
  rosetta_installed || die "Rosetta is not installed. Run: softwareupdate --install-rosetta --agree-to-license"
  printf 'rosetta:\n  enabled: true\n  binfmt: true\n'
}

# Renders the Lima template from the config to stdout.
vm_render_yaml() {
  local line template="$TS_ROOT/templates/base.lima.yaml.tpl"
  [ -f "$template" ] || die "missing template: $template"
  validate_preload_images
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      '@NFT_RULES@') guard_nft_rules | indent_lines 6 ;;
      '@PRELOAD_IMAGES@') preload_script | indent_lines 6 ;;
      '@REGISTRY_MIRRORS@') mirrors_script | indent_lines 6 ;;
      '@ROSETTA@') rosetta_yaml ;;
      *)
        line="${line//@CPUS@/$(resolve_cpus)}"
        line="${line//@MEMORY@/$(resolve_memory)}"
        line="${line//@DISK@/$DISK}"
        printf '%s\n' "$line"
        ;;
    esac
  done <"$template"
}

vm_exists() { limactl_run list --quiet 2>/dev/null | grep -qx "$1"; }

vm_list_jobs() { limactl_run list --quiet 2>/dev/null | grep "^$(vm_job_prefix)" || true; }

# run_with_progress LOGFILE MESSAGE cmd...: runs the command with its output going to LOGFILE,
# prints one status line (with a ticking timer on a terminal) and the log tail if it fails.
run_with_progress() {
  local log="$1" msg="$2" pid start rc=0
  shift 2
  : >"$log"
  "$@" >>"$log" 2>&1 &
  pid=$!
  start="$(date +%s)"
  if [ -t 2 ]; then
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r%s (%ss)' "$msg" $(($(date +%s) - start)) >&2
      sleep 1
    done
    printf '\r%s ... ' "$msg" >&2
  else
    printf '%s ... ' "$msg" >&2
  fi
  wait "$pid" || rc=$?
  if [ "$rc" -eq 0 ]; then
    printf 'done (%ss)\n' $(($(date +%s) - start)) >&2
  else
    printf 'FAILED\n' >&2
    tail -n 15 "$log" >&2
    printf 'Full log: %s\n' "$log" >&2
  fi
  return "$rc"
}

# Builds (or rebuilds) the stopped base VM. Refuses if the host home folder is visible inside.
vm_create_base() {
  local base yaml
  base="$(vm_base_name)"
  yaml="$(mktemp -t trackstar-lima).yaml"
  vm_render_yaml >"$yaml"
  if vm_exists "$base"; then
    limactl_run stop --force "$base" >/dev/null 2>&1 || true
    limactl_run delete --force "$base"
  fi
  run_with_progress "$TS_LOG_DIR/base-build.log" "Building the base VM" \
    limactl_run start --tty=false --mount-none --name="$base" "$yaml" || { rm -f "$yaml"; return 1; }
  rm -f "$yaml"
  if limactl_run shell "$base" test -e "$HOME"; then
    printf 'refusing: %s is visible inside %s\n' "$HOME" "$base" >&2
    limactl_run stop --force "$base"
    return 1
  fi
  limactl_run stop "$base" >/dev/null 2>&1
  touch "$TS_STATE_DIR/base-built"
}

vm_base_age_days() {
  local dir
  dir="${LIMA_HOME:-$HOME/.lima}/$(vm_base_name)"
  [ -d "$dir" ] || return 1
  age_days "$dir"
}

vm_base_is_stale() {
  local age
  age="$(vm_base_age_days)" || return 0
  [ "$age" -ge "$REBUILD_DAYS" ]
}

# Lima chatters on stderr when it starts a clone; show it only if something fails.
vm_clone() {
  local out
  out="$(limactl_run clone "$(vm_base_name)" "$1" 2>&1)" || { printf '%s\n' "$out" >&2; return 1; }
  out="$(limactl_run start --tty=false "$1" 2>&1)" || { printf '%s\n' "$out" >&2; return 1; }
}

# vm_run NAME: the encoded JIT config arrives on stdin and goes straight to the
# runner inside the VM, so it is never on the host's command line.
vm_run() {
  # The single quotes are deliberate: $jit must expand inside the VM, not here.
  # shellcheck disable=SC2016
  limactl_run shell "$1" sudo -u runner -H bash -c \
    'read -r jit; exec /home/runner/actions-runner/run.sh --jitconfig "$jit"'
}

vm_stop() { limactl_run stop --force "$1" >/dev/null 2>&1 || true; }
vm_delete() { limactl_run delete --force "$1" >/dev/null 2>&1 || true; }

# Removes clones left behind by a crash or a reboot.
vm_sweep_orphans() {
  local vm n=0
  for vm in $(vm_list_jobs); do
    vm_delete "$vm"
    n=$((n + 1))
  done
  [ "$n" -eq 0 ] || log "removed $n orphaned job VM(s)"
}
