# shellcheck shell=bash
# The friendly layer: `trackstar config`, `enable`/`disable` and `features`.
# Nobody has to know the config file format or which keys need a rebuild.

# Keys that change the VM itself: they take effect at the next base VM rebuild.
SETTINGS_NEED_REBUILD="CPUS MEMORY DISK PRELOAD_IMAGES REGISTRY_MIRRORS EXTRA_ALLOWED_CIDRS ROSETTA"

setting_help() { # one plain sentence per setting
  case "$1" in
    SCOPE) echo "repo (one repository) or org (an organisation)" ;;
    TARGET) echo "the repository (owner/name) or organisation to serve" ;;
    POLL_REPOS) echo "org only: repos to watch, or 'auto' for every active repo" ;;
    LABELS) echo "the label your workflows use in runs-on" ;;
    RUNNER_GROUP_ID) echo "GitHub runner group (1 is the default group)" ;;
    CPUS) echo "CPUs per job VM, or 'auto' (half the Mac's cores, 2 to 8)" ;;
    MEMORY) echo "RAM per job VM, like 6GiB, or 'auto' (a quarter of the Mac's RAM, 4 to 8 GiB)" ;;
    DISK) echo "disk per job VM, like 30GiB" ;;
    CONCURRENCY) echo "how many jobs may run at the same time" ;;
    MAX_JOB_MINUTES) echo "a job is stopped after this many minutes" ;;
    REBUILD_DAYS) echo "rebuild the base VM when it is this many days old" ;;
    POLL_SECONDS) echo "how often to check GitHub for queued jobs (5 or more)" ;;
    EXTRA_ALLOWED_CIDRS) echo "extra IPv4 ranges jobs may reach (weakens isolation)" ;;
    PRELOAD_IMAGES) echo "container images to pre-pull into the base VM" ;;
    KEYCHAIN_SERVICE) echo "keychain item that holds the token" ;;
    VM_PREFIX) echo "name prefix for Trackstar's VMs" ;;
    ALLOW_PUBLIC_REPOS) echo "1 allows public repositories (risky; see SECURITY.md)" ;;
    MIN_FREE_MEMORY_MB) echo "hold jobs when the Mac has less free memory than this (0 = off)" ;;
    MAX_HOST_LOAD) echo "hold jobs when the Mac's load average is above this (0 = off)" ;;
    NOTIFY_URL) echo "https webhook for alerts (Slack, Discord, Teams); empty = off" ;;
    WARM_SPARE) echo "1 keeps one booted VM ready so jobs start about 14 s sooner" ;;
    REGISTRY_MIRRORS) echo "https Docker registry mirrors for jobs" ;;
    ROSETTA) echo "1 lets jobs run x86-64 programs and images (Apple Silicon only)" ;;
    AUTO_CLEANUP) echo "1 removes leftover job VMs and trims big logs about once an hour" ;;
    MIN_FREE_DISK_GB) echo "warn when free disk space is under this many GiB (0 = off)" ;;
    *) echo "" ;;
  esac
}

setting_needs_rebuild() { case " $SETTINGS_NEED_REBUILD " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# Changes one setting: validates it first, then saves it. Prints what to do next.
config_set() { # config_set KEY VALUE
  local key="$1" value="$2" old problem
  config_key_known "$key" || die "unknown setting '$key'. See './trackstar config'."
  case "$value" in *\$* | *\`* | *\\*) die "that value contains a forbidden character" ;; esac
  old="${!key}"
  printf -v "$key" '%s' "$value"
  if ! problem="$( (config_validate) 2>&1 )"; then
    printf -v "$key" '%s' "$old"
    die "${problem#error: }"
  fi
  config_write
  ui_ok "$key = ${value:-(empty)}"
  if setting_needs_rebuild "$key"; then
    info "  This changes the VM itself. Apply it with: ./trackstar rebuild"
  else
    info "  Applies automatically within $POLL_SECONDS seconds. No restart needed."
  fi
}

cmd_config() {
  load_config
  local sub="${1:-list}" key value default def_value
  case "$sub" in
    list)
      ui_heading "Settings (change one with: ./trackstar config set KEY VALUE)"
      config_defaults_snapshot
      for key in $TS_CONFIG_KEYS; do
        value="${!key}"
        def_value="$(snapshot_get "$key")"
        if [ "$value" = "$def_value" ]; then default=""; else default=" ${C_YELLOW}(changed; default: ${def_value:-empty})${C_RESET}"; fi
        printf '  %s%-20s%s %-24s %s%s%s%s\n' "$C_BOLD" "$key" "$C_RESET" "${value:-(empty)}" "$C_DIM" "$(setting_help "$key")" "$C_RESET" "$default"
      done ;;
    get) [ -n "${2:-}" ] || die "usage: trackstar config get KEY"; config_key_known "$2" || die "unknown setting '$2'"; printf '%s\n' "${!2}" ;;
    set) [ $# -ge 3 ] || die "usage: trackstar config set KEY VALUE"; config_set "$2" "$3" ;;
    reset)
      [ -n "${2:-}" ] || die "usage: trackstar config reset KEY"
      config_key_known "$2" || die "unknown setting '$2'"
      config_defaults_snapshot
      config_set "$2" "$(snapshot_get "$2")" ;;
    *) die "usage: trackstar config [list | get KEY | set KEY VALUE | reset KEY]" ;;
  esac
}

# The defaults, as KEY=value lines in a variable (bash 3.2 has no associative arrays).
config_defaults_snapshot() {
  local key
  SETTINGS_DEFAULTS=""
  (
    config_defaults
    for key in $TS_CONFIG_KEYS; do printf '%s=%s\n' "$key" "${!key}"; done
  ) >"$TS_STATE_DIR/.defaults" 2>/dev/null || true
  SETTINGS_DEFAULTS="$(cat "$TS_STATE_DIR/.defaults" 2>/dev/null)"
  rm -f "$TS_STATE_DIR/.defaults"
}
snapshot_get() { printf '%s\n' "$SETTINGS_DEFAULTS" | awk -F= -v k="$1" '$1==k { sub(/^[^=]*=/, ""); print; exit }'; }

# ---- Feature switches: plain names for the things people actually want -------------------------

FEATURES="warm-spare load-guard alerts auto-repos auto-size mirror rosetta auto-cleanup"

feature_help() {
  case "$1" in
    warm-spare) echo "keep one VM booted so jobs start about 14 s sooner (uses idle RAM)" ;;
    load-guard) echo "hold jobs while the Mac is low on memory or busy, so it never slows down" ;;
    alerts) echo "message a Slack/Discord/Teams webhook on problems: enable alerts <https-url>" ;;
    auto-repos) echo "org only: serve every active repo in the organisation" ;;
    auto-size) echo "size each job VM from this Mac's cores and RAM" ;;
    mirror) echo "use a Docker registry mirror for faster pulls: enable mirror <https-url>" ;;
    auto-cleanup) echo "every hour: remove leftover job VMs, trim big logs, warn when disk space is low" ;;
    rosetta) echo "run x86-64 programs and images in the VM (Apple Silicon only; needs Rosetta installed)" ;;
  esac
}

feature_is_on() {
  case "$1" in
    warm-spare) [ "$WARM_SPARE" = 1 ] ;;
    load-guard) [ "$MIN_FREE_MEMORY_MB" -gt 0 ] || [ "$MAX_HOST_LOAD" -gt 0 ] ;;
    alerts) [ -n "$NOTIFY_URL" ] ;;
    auto-repos) [ "$POLL_REPOS" = auto ] ;;
    auto-size) [ "$CPUS" = auto ] && [ "$MEMORY" = auto ] ;;
    mirror) [ -n "$REGISTRY_MIRRORS" ] ;;
    rosetta) [ "$ROSETTA" = 1 ] ;;
    auto-cleanup) [ "$AUTO_CLEANUP" = 1 ] ;;
  esac
}

cmd_features() {
  load_config
  local f state
  ui_heading "Optional features (./trackstar enable NAME, ./trackstar disable NAME)"
  for f in $FEATURES; do
    if feature_is_on "$f"; then state="${C_GREEN}${C_BOLD}on ${C_RESET}"; else state="${C_DIM}off${C_RESET}"; fi
    printf '  %s  %s%-11s%s %s\n' "$state" "$C_BOLD" "$f" "$C_RESET" "$(feature_help "$f")"
  done
}

cmd_enable() {
  load_config
  local f="${1:-}"
  case "$f" in
    warm-spare) config_set WARM_SPARE 1 ;;
    load-guard)
      config_set MIN_FREE_MEMORY_MB 2048
      config_set MAX_HOST_LOAD "$(host_cpu_count)" ;;
    alerts) [ -n "${2:-}" ] || die "usage: trackstar enable alerts <https webhook url>"; config_set NOTIFY_URL "$2" ;;
    auto-repos) [ "$SCOPE" = org ] || die "auto-repos is for organisations. Your scope is '$SCOPE'."; config_set POLL_REPOS auto ;;
    auto-size) config_set CPUS auto; config_set MEMORY auto ;;
    mirror) [ -n "${2:-}" ] || die "usage: trackstar enable mirror <https registry url>"; config_set REGISTRY_MIRRORS "$2" ;;
    rosetta)
      [ "$(host_arch)" = aarch64 ] || die "Rosetta is for Apple Silicon Macs. This Mac is Intel and already runs x86-64 programs natively."
      rosetta_installed || info "  Rosetta is not installed yet. Install it first: softwareupdate --install-rosetta --agree-to-license"
      config_set ROSETTA 1 ;;
    auto-cleanup) config_set AUTO_CLEANUP 1; config_set MIN_FREE_DISK_GB "${2:-20}" ;;
    "") cmd_features; return ;;
    *) die "unknown feature '$f'. Try: $FEATURES" ;;
  esac
}

cmd_disable() {
  load_config
  local f="${1:-}"
  case "$f" in
    warm-spare) config_set WARM_SPARE 0; spare_discard ;;
    load-guard) config_set MIN_FREE_MEMORY_MB 0; config_set MAX_HOST_LOAD 0 ;;
    alerts) config_set NOTIFY_URL "" ;;
    auto-repos) die "to stop auto-repos, list the repos: ./trackstar config set POLL_REPOS \"owner/a owner/b\"" ;;
    auto-size) config_set CPUS 4; config_set MEMORY 6GiB ;;
    mirror) config_set REGISTRY_MIRRORS "" ;;
    rosetta) config_set ROSETTA 0 ;;
    auto-cleanup) config_set AUTO_CLEANUP 0; config_set MIN_FREE_DISK_GB 0 ;;
    *) die "unknown feature '${f}'. Try: $FEATURES" ;;
  esac
}
