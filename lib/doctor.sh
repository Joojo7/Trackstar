# shellcheck shell=bash
# `trackstar doctor`: every check, pass or fail, including a break-out test in a throwaway clone.

DOCTOR_FAILS=0

d_pass() { printf '  %sPASS%s  %s\n' "$C_GREEN$C_BOLD" "$C_RESET" "$1"; }
d_fail() { printf '  %sFAIL%s  %s\n' "$C_RED$C_BOLD" "$C_RESET" "$1"; DOCTOR_FAILS=$((DOCTOR_FAILS + 1)); }
d_warn() { printf '  %sWARN%s  %s\n' "$C_YELLOW$C_BOLD" "$C_RESET" "$1"; }
# d_must_fail "ok label" "bad label" command...: passes when the command fails (something is blocked).
d_must_fail() {
  local ok="$1" bad="$2"
  shift 2
  if "$@" >/dev/null 2>&1; then d_fail "$bad"; else d_pass "$ok"; fi
}
d_check() { # d_check "label" command...
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then d_pass "$label"; else d_fail "$label"; fi
}

doctor_host() {
  ui_heading "Host"
  if [ "$(uname -s)" = Darwin ]; then d_pass "macOS ($(sw_vers -productVersion 2>/dev/null || echo unknown), $(host_arch))"; else d_fail "not macOS"; fi
  if limactl_path >/dev/null 2>&1; then d_pass "Lima: $(limactl_run --version 2>/dev/null | head -1)"; else d_fail "Lima is not installed"; fi
  d_check "curl and jq are installed" bash -c 'command -v curl && command -v jq'
  local free
  free="$(df -g "$HOME" 2>/dev/null | awk 'NR==2{print $4}')"
  if [ -n "$free" ] && [ "$free" -ge 40 ]; then d_pass "free disk: ${free} GB"; else d_warn "free disk: ${free:-unknown} GB (a base VM needs about 30 GB plus one clone per job)"; fi
  if pmset -g 2>/dev/null | awk '$1=="sleep"{exit ($2!=0)}'; then d_pass "the Mac never sleeps on power"; else d_warn "the Mac sleeps: run 'sudo pmset -c sleep 0' so jobs are not missed"; fi
}

doctor_github() {
  ui_heading "GitHub"
  local result
  result="$(token_check || true)"
  case "$result" in
    OK*) d_pass "token is valid (expires: ${result#OK })" ;;
    MISSING) d_fail "no token in the keychain: run './trackstar setup'" ;;
    REJECTED) d_fail "GitHub rejected the token (expired or revoked): run './trackstar token rotate'" ;;
    *) d_fail "could not reach GitHub" ;;
  esac
  local repo
  while IFS= read -r repo; do
    [ -n "$repo" ] || continue
    # A brand-new token can take a few seconds to become valid everywhere, so try twice.
    if gh_api GET "/repos/$repo/actions/runs?per_page=1" >/dev/null 2>&1 || { sleep 3; gh_api GET "/repos/$repo/actions/runs?per_page=1" >/dev/null 2>&1; }; then d_pass "can read the Actions queue of $repo"; else d_fail "cannot read the Actions queue of $repo (token needs Actions: read)"; fi
    repo_is_public "$repo"
    case $? in
      1) d_pass "$repo is private" ;;
      0) if [ "$ALLOW_PUBLIC_REPOS" = 1 ]; then d_warn "$repo is PUBLIC (acknowledged)"; else d_fail "$repo is PUBLIC and not acknowledged"; fi ;;
      *) d_warn "could not tell whether $repo is public" ;;
    esac
  done <<<"$(queue_repos)"
}

doctor_service() {
  ui_heading "Service"
  if service_loaded; then d_pass "launchd agent $TS_SERVICE_LABEL is loaded"; else d_fail "launchd agent is not loaded: run './trackstar resume' or setup"; fi
  [ -e "$TS_PAUSE_FILE" ] && d_warn "paused (run './trackstar resume')"
  if vm_exists "$(vm_base_name)"; then
    local age
    age="$(vm_base_age_days || echo '?')"
    d_pass "base VM exists (${age} day(s) old, rebuilt every $REBUILD_DAYS)"
  else
    d_fail "no base VM: run './trackstar rebuild'"
  fi
}

# What jobs need to work, checked as the job user. $1 is the function that runs a command in the VM.
doctor_capabilities() {
  local run="$1" out
  d_check "git is installed" "$run" 'git --version'
  d_check "docker buildx is installed" "$run" 'set -a; . ~/actions-runner/.env; docker buildx version'
  d_check "docker compose is installed" "$run" 'set -a; . ~/actions-runner/.env; docker compose version'
  out="$("$run" 'curl -s -o /dev/null -m 15 -w "%{http_code}" https://ghcr.io/v2/' 2>/dev/null || true)"
  case "$out" in 200 | 401) d_pass "ghcr.io is reachable (image pushes can work)" ;; *) d_fail "ghcr.io is not reachable (got '${out:-nothing}')" ;; esac
  d_check "a container image can be pulled and run" "$run" 'set -a; . ~/actions-runner/.env; docker run --rm hello-world'
  if rosetta_active; then
    d_check "Rosetta is registered in the VM (x86-64 programs run)" "$run" 'grep -q enabled /proc/sys/fs/binfmt_misc/rosetta'
    out="$("$run" 'set -a; . ~/actions-runner/.env; docker run --rm --platform linux/amd64 alpine uname -m' 2>/dev/null | tail -1 || true)"
    if [ "$out" = x86_64 ]; then d_pass "an x86-64 container image runs"; else d_fail "an x86-64 container image did not run (got '${out:-nothing}')"; fi
  fi
}

# The break-out test: from a throwaway clone, as the job user.
doctor_isolation() {
  info "Isolation (throwaway clone of the base VM)"
  vm_exists "$(vm_base_name)" || { d_fail "no base VM to test"; return; }
  local vm out
  vm="$(vm_job_prefix)doctor-$$"
  if ! vm_clone "$vm"; then d_fail "could not start a clone"; vm_delete "$vm"; return; fi
  as_runner() { limactl_run shell "$vm" sudo -u runner -H bash -c "$1"; }
  d_must_fail "the job user has no sudo" "the job user has sudo" as_runner 'sudo -n true'
  out="$(as_runner 'id -nG')"
  case " $out " in *" docker "*) d_fail "the job user is in the docker group" ;; *) d_pass "the job user is not in the docker group" ;; esac
  d_must_fail "the job user cannot change the firewall" "the job user can flush the firewall" as_runner 'nft flush ruleset'
  d_must_fail "the Mac is unreachable from jobs" "the job user can reach the Mac (192.168.5.2:22)" as_runner 'timeout 5 bash -c "</dev/tcp/192.168.5.2/22"'
  d_must_fail "the Mac's web ports are unreachable from jobs" "the job user can reach the Mac (192.168.5.2:80)" as_runner 'timeout 5 bash -c "</dev/tcp/192.168.5.2/80"'
  d_must_fail "private ranges are unreachable from jobs" "the job user can reach 10.0.0.1" as_runner 'timeout 5 bash -c "</dev/tcp/10.0.0.1/80"'
  out="$(as_runner 'curl -s -o /dev/null -m 15 -w "%{http_code}" https://github.com' 2>/dev/null || true)"
  if [ "$out" = 200 ]; then d_pass "jobs can reach the internet"; else d_fail "jobs cannot reach the internet"; fi
  out="$(as_runner 'set -a; . ~/actions-runner/.env; docker info --format "{{.SecurityOptions}}"' 2>/dev/null)"
  case "$out" in *rootless*) d_pass "Docker is rootless" ;; *) d_fail "Docker is not rootless ($out)" ;; esac
  doctor_capabilities as_runner
  out="$(as_runner 'set -a; . ~/actions-runner/.env; docker run --rm --network=host alpine sh -c "wget -q -T 5 -O /dev/null http://192.168.5.2:80 && echo REACHED || echo blocked"' 2>/dev/null | tail -1)"
  case "$out" in blocked) d_pass "a host-network container cannot reach the Mac" ;; REACHED) d_fail "a host-network container reached the Mac" ;; *) d_warn "container network test skipped (could not run a container)" ;; esac
  vm_delete "$vm"
}

doctor_run() { # doctor_run [--quick]
  DOCTOR_FAILS=0
  doctor_host
  doctor_github
  doctor_service
  [ "${1:-}" = --quick ] || doctor_isolation
  printf '\n'
  if [ "$DOCTOR_FAILS" -eq 0 ]; then ui_ok "All checks passed."; else printf '%s%s check(s) failed.%s\n' "$C_RED$C_BOLD" "$DOCTOR_FAILS" "$C_RESET"; return 1; fi
}
