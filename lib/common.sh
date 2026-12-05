# shellcheck shell=bash
# Shared helpers: logging, prompts, paths. Written for bash 3.2 (macOS default).

TS_VERSION="0.2.1"

TS_CONFIG_DIR="${TRACKSTAR_CONFIG_DIR:-$HOME/.config/trackstar}"
TS_CONFIG_FILE="$TS_CONFIG_DIR/config"
TS_STATE_DIR="${TRACKSTAR_STATE_DIR:-$HOME/.local/share/trackstar}"
TS_LOG_DIR="${TRACKSTAR_LOG_DIR:-$HOME/Library/Logs/trackstar}"
TS_LOG_FILE="$TS_LOG_DIR/runner.log"
TS_PAUSE_FILE="$TS_STATE_DIR/paused"
TS_SERVICE_LABEL="com.trackstar.runner"
TS_PLIST_PATH="$HOME/Library/LaunchAgents/$TS_SERVICE_LABEL.plist"

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
info() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "'$1' is required but not installed. ${2:-}"
}

# confirm "question" -> 0 on yes. TRACKSTAR_ASSUME_YES=1 answers yes.
confirm() {
  [ "${TRACKSTAR_ASSUME_YES:-0}" = 1 ] && return 0
  local reply
  printf '%s [y/N] ' "$1" >&2
  read -r reply || return 1
  case "$reply" in y | Y | yes | YES) return 0 ;; *) return 1 ;; esac
}

# ask "prompt" "default" -> echoes the answer. Non-interactive runs take the default.
ask() {
  local reply
  if [ "${TRACKSTAR_ASSUME_YES:-0}" = 1 ] || [ ! -t 0 ]; then
    printf '%s\n' "$2"
    return 0
  fi
  if [ -n "$2" ]; then printf '%s [%s]: ' "$1" "$2" >&2; else printf '%s: ' "$1" >&2; fi
  read -r reply || reply=""
  printf '%s\n' "${reply:-$2}"
}

require_macos() {
  [ "$(uname -s)" = Darwin ] || die "Trackstar currently supports macOS hosts only (Linux is on the roadmap)."
}

ensure_dirs() {
  mkdir -p "$TS_CONFIG_DIR" "$TS_STATE_DIR" "$TS_LOG_DIR"
  chmod 700 "$TS_CONFIG_DIR" "$TS_STATE_DIR"
}

# Days since a path was last modified.
age_days() {
  local mtime now
  mtime="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null)" || return 1
  now="$(date +%s)"
  printf '%s\n' $(((now - mtime) / 86400))
}

# Host processor: x86_64 or aarch64 (what Lima calls it), and x64 or arm64 (what GitHub calls it).
host_arch() {
  case "${TRACKSTAR_ARCH:-$(uname -m)}" in
    x86_64 | amd64) printf 'x86_64\n' ;;
    arm64 | aarch64) printf 'aarch64\n' ;;
    *) die "unsupported processor: $(uname -m)" ;;
  esac
}

runner_arch_label() {
  case "$(host_arch)" in x86_64) printf 'x64\n' ;; aarch64) printf 'arm64\n' ;; esac
}
