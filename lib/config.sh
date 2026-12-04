# shellcheck shell=bash
# Config: KEY=value lines in ~/.config/trackstar/config. Parsed, never sourced.

TS_CONFIG_KEYS="SCOPE TARGET POLL_REPOS LABELS RUNNER_GROUP_ID CPUS MEMORY DISK CONCURRENCY \
MAX_JOB_MINUTES REBUILD_DAYS POLL_SECONDS EXTRA_ALLOWED_CIDRS PRELOAD_IMAGES KEYCHAIN_SERVICE \
VM_PREFIX ALLOW_PUBLIC_REPOS"

config_defaults() {
  SCOPE="repo"                 # repo | org
  TARGET=""                    # owner/repo, or the organisation name
  POLL_REPOS=""                # org scope: repositories to watch, as owner/repo, space separated
  LABELS="trackstar"           # extra labels; self-hosted, linux and the architecture are always added
  RUNNER_GROUP_ID="1"
  CPUS="4"
  MEMORY="6GiB"
  DISK="30GiB"
  CONCURRENCY="1"
  MAX_JOB_MINUTES="120"
  REBUILD_DAYS="7"
  POLL_SECONDS="30"
  EXTRA_ALLOWED_CIDRS=""       # CIDRs jobs may reach in addition to the internet, space separated
  PRELOAD_IMAGES=""            # container images pulled into the base VM, space separated
  KEYCHAIN_SERVICE="trackstar-github-token"
  VM_PREFIX="trackstar"
  ALLOW_PUBLIC_REPOS="0"
}

config_key_known() {
  case " $TS_CONFIG_KEYS " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

# Reads a config file into the variables. Unknown keys and unsafe values are errors.
config_load() {
  local file="${1:-$TS_CONFIG_FILE}" line key value n=0
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in *=*) ;; *) die "$file:$n: expected KEY=value" ;; esac
    key="${line%%=*}"
    value="${line#*=}"
    config_key_known "$key" || die "$file:$n: unknown setting '$key'"
    value="${value#\"}"; value="${value%\"}"
    case "$value" in *\$* | *\`* | *\\*) die "$file:$n: '$key' contains a forbidden character" ;; esac
    printf -v "$key" '%s' "$value"
  done <"$file"
}

config_is_uint() { case "$1" in '' | *[!0-9]*) return 1 ;; *) return 0 ;; esac; }

config_validate() {
  case "$SCOPE" in repo | org) ;; *) die "SCOPE must be 'repo' or 'org' (got '$SCOPE')" ;; esac
  [ -n "$TARGET" ] || die "TARGET is not set. Run './trackstar setup'."
  case "$SCOPE" in
    repo) case "$TARGET" in */*/* | */ | /* | *[!A-Za-z0-9._/-]*) die "TARGET must be owner/repo (got '$TARGET')" ;; */*) ;; *) die "TARGET must be owner/repo (got '$TARGET')" ;; esac ;;
    org) case "$TARGET" in */* | *[!A-Za-z0-9._-]*) die "TARGET must be an organisation name (got '$TARGET')" ;; esac ;;
  esac
  if [ "$SCOPE" = org ]; then
    [ -n "$POLL_REPOS" ] || die "org scope needs POLL_REPOS (the repositories to watch, as owner/repo)."
    local r
    for r in $POLL_REPOS; do
      case "$r" in */*/* | */ | /* | *[!A-Za-z0-9._/-]*) die "POLL_REPOS entry '$r' must be owner/repo" ;; */*) ;; *) die "POLL_REPOS entry '$r' must be owner/repo" ;; esac
    done
  fi
  local k
  for k in RUNNER_GROUP_ID CPUS CONCURRENCY MAX_JOB_MINUTES REBUILD_DAYS POLL_SECONDS; do
    config_is_uint "${!k}" || die "$k must be a whole number (got '${!k}')"
  done
  [ "$CONCURRENCY" -ge 1 ] || die "CONCURRENCY must be at least 1"
  [ "$POLL_SECONDS" -ge 5 ] || die "POLL_SECONDS must be at least 5 (GitHub rate limits)"
  case "$LABELS" in *[!A-Za-z0-9._,-]*) die "LABELS may only contain letters, digits, '.', '_', '-' and commas" ;; esac
  case "$VM_PREFIX" in '' | *[!A-Za-z0-9-]*) die "VM_PREFIX may only contain letters, digits and '-'" ;; esac
  local cidr
  for cidr in $EXTRA_ALLOWED_CIDRS; do config_is_cidr "$cidr" || die "EXTRA_ALLOWED_CIDRS: '$cidr' is not an IPv4 CIDR"; done
}

config_is_cidr() {
  case "$1" in
    [0-9]*.[0-9]*.[0-9]*.[0-9]*/[0-9] | [0-9]*.[0-9]*.[0-9]*.[0-9]*/[0-9][0-9]) ;;
    *) return 1 ;;
  esac
  case "$1" in *[!0-9./]*) return 1 ;; esac
  return 0
}

# Full label list for the runner registration and for queue matching.
config_runner_labels() {
  printf 'self-hosted,linux,%s,%s\n' "$(runner_arch_label)" "$LABELS"
}

# The label that marks a queued job as ours: the last custom label.
config_marker_label() {
  local last="${LABELS##*,}"
  printf '%s\n' "$last"
}

config_write() {
  local file="${1:-$TS_CONFIG_FILE}" k
  mkdir -p "$(dirname "$file")"
  {
    printf '# Trackstar configuration. Edit, then run: trackstar rebuild\n'
    for k in $TS_CONFIG_KEYS; do printf '%s=%s\n' "$k" "${!k}"; done
  } >"$file"
  chmod 600 "$file"
}

# normalize_repo INPUT -> owner/repo. Accepts owner/repo, a GitHub URL (https or ssh, with or
# without .git) and, when the gh CLI is logged in, a bare repo name. Prints nothing if it cannot.
normalize_repo() {
  local in="$1" owner
  in="${in#https://github.com/}"; in="${in#http://github.com/}"; in="${in#git@github.com:}"
  in="${in%/}"; in="${in%.git}"
  case "$in" in
    */*/*) in="$(printf '%s' "$in" | cut -d/ -f1-2)" ;;
    */*) ;;
    "") return 1 ;;
    *)
      owner="$(gh api user --jq .login 2>/dev/null)" || return 1
      [ -n "$owner" ] || return 1
      in="$owner/$in"
      ;;
  esac
  printf '%s' "$in" | grep -Eq '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' || return 1
  printf '%s\n' "$in"
}
