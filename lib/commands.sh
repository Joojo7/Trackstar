# shellcheck shell=bash
# The user-facing commands. Each one is `cmd_<name>`.

TOKEN_PAGE="https://github.com/settings/personal-access-tokens/new"

print_token_permissions() { # print_token_permissions SCOPE TARGET
  info ""
  info "Create a fine-grained personal access token at:"
  info "  $TOKEN_PAGE"
  info ""
  if [ "$1" = org ]; then
    info "  Resource owner:  the organisation '$2'"
    info "  Organisation permissions:  Self-hosted runners: Read and write"
    info "  Repository permissions (on the repositories you watch):  Actions: Read-only"
  else
    info "  Resource owner:  the owner of '$2'; select only that repository"
    info "  Repository permissions:  Administration: Read and write  (registers runners)"
    info "                           Actions: Read-only             (reads the job queue)"
  fi
  info ""
  info "Pick the shortest expiry you are comfortable with. Trackstar warns you before it ends."
  info ""
}

read_token_hidden() { # prints the token, never echoes it
  local token
  [ -t 0 ] || { IFS= read -r token || true; printf '%s\n' "$token"; return; }
  printf 'Paste the token (input is hidden): ' >&2
  IFS= read -rs token || true
  printf '\n' >&2
  printf '%s\n' "$token"
}

cmd_setup() {
  local scope="" target="" repos="" labels="" token_stdin=0 no_service=0 no_base=0 arg
  while [ $# -gt 0 ]; do
    arg="$1"
    case "$arg" in
      --scope) scope="$2"; shift ;;
      --target) target="$2"; shift ;;
      --poll-repos) repos="$2"; shift ;;
      --labels) labels="$2"; shift ;;
      --yes) TRACKSTAR_ASSUME_YES=1 ;;
      --token-stdin) token_stdin=1 ;;
      --no-service) no_service=1 ;;
      --no-base) no_base=1 ;;
      "$PUBLIC_FLAG") ALLOW_PUBLIC_REPOS=1 ;;
      *) die "unknown option for setup: $arg" ;;
    esac
    shift
  done
  require_macos
  need_cmd curl; need_cmd jq "Install it with: brew install jq"
  ensure_dirs
  config_load
  [ -n "$scope" ] || scope="$(ask "Scope: 'repo' for one repository, 'org' for an organisation" "$SCOPE")"
  SCOPE="$scope"
  if [ -z "$target" ]; then
    if [ "$SCOPE" = org ]; then
      target="$(ask "Organisation name" "$TARGET")"
    else
      target="$(ask "Repository as owner/name, for example octocat/hello" "$TARGET")"
      while [ -t 0 ] && ! printf '%s' "$target" | grep -Eq '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'; do
        printf "That needs the owner too: owner/name (you typed '%s').\n" "$target" >&2
        target="$(ask "Repository as owner/name" "")"
      done
    fi
  fi
  TARGET="$target"
  if [ "$SCOPE" = org ]; then
    [ -n "$repos" ] || repos="$(ask "Repositories to watch, owner/name, space separated" "$POLL_REPOS")"
    POLL_REPOS="$repos"
  fi
  [ -n "$labels" ] || labels="$(ask "Label your workflows will use in runs-on" "$LABELS")"
  LABELS="$labels"
  config_validate

  if ! limactl_path >/dev/null 2>&1; then
    confirm "Lima (the VM tool) is not installed. Install it now from the signed release?" || die "Lima is required."
    lima_install
  fi

  if [ "$token_stdin" = 1 ]; then
    token_store
  elif token_exists && confirm "A token is already stored. Keep it?"; then
    :
  else
    print_token_permissions "$SCOPE" "$TARGET"
    read_token_hidden | token_store
  fi
  local result
  result="$(token_check || true)"
  case "$result" in OK*) info "Token accepted (expires: ${result#OK })." ;; *) die "GitHub did not accept the token ($result)." ;; esac

  safety_check_targets || die "setup stopped by the public-repository check."

  config_write
  info "Config written to $TS_CONFIG_FILE"
  if [ "$no_base" = 0 ]; then
    info "Building the base VM (several minutes the first time)..."
    vm_create_base || die "the base VM build failed"
  fi
  if [ "$no_service" = 0 ]; then
    service_install
    info "Service started. Use it with:  runs-on: [self-hosted, $(printf '%s' "$LABELS" | tr ',' ' ' | sed 's/ /, /g')]"
  fi
  info "Done. Run './trackstar doctor' to check everything, or './trackstar status' at any time."
}

load_config() {
  config_defaults
  config_load
  config_validate
}

cmd_status() {
  load_config
  info "Trackstar $TS_VERSION"
  info "  target:      $SCOPE $TARGET"
  info "  labels:      $(config_runner_labels)"
  if service_loaded; then info "  service:     running ($TS_SERVICE_LABEL)"; else info "  service:     NOT loaded"; fi
  [ -e "$TS_PAUSE_FILE" ] && info "  paused:      yes (no new jobs will start)"
  if vm_exists "$(vm_base_name)"; then info "  base VM:     $(vm_base_age_days || echo '?') day(s) old (rebuilt every $REBUILD_DAYS)"; else info "  base VM:     missing"; fi
  info "  running now: $(vm_list_jobs | grep -c . || true) job VM(s)"
  local result
  result="$(token_check || true)"
  case "$result" in
    OK*) info "  token:       valid (expires: ${result#OK })" ;;
    *) info "  token:       $result" ;;
  esac
  info "  recent jobs:"
  if [ -f "$TS_LOG_FILE" ]; then grep -E 'job VM .* (started|finished)' "$TS_LOG_FILE" | tail -6 | sed 's/^/    /'; fi
}

cmd_logs() {
  [ -f "$TS_LOG_FILE" ] || die "no log yet: $TS_LOG_FILE"
  if [ "${1:-}" = --follow ] || [ "${1:-}" = -f ]; then tail -n 50 -f "$TS_LOG_FILE"; else tail -n "${1:-50}" "$TS_LOG_FILE"; fi
}

cmd_doctor() { load_config; doctor_run "${1:-}"; }

cmd_rebuild() {
  load_config
  local was_loaded=0
  service_loaded && was_loaded=1
  service_stop
  vm_sweep_orphans
  vm_create_base || die "the base VM build failed"
  [ "$was_loaded" = 1 ] && service_install
  info "Base VM rebuilt."
}

cmd_pause() { ensure_dirs; touch "$TS_PAUSE_FILE"; info "Paused: running jobs finish, no new ones start."; }
cmd_resume() { rm -f "$TS_PAUSE_FILE"; info "Resumed."; }

cmd_token() {
  [ "${1:-}" = rotate ] || die "usage: trackstar token rotate"
  load_config
  print_token_permissions "$SCOPE" "$TARGET"
  read_token_hidden | token_store
  local result
  result="$(token_check || true)"
  case "$result" in OK*) info "New token accepted (expires: ${result#OK })." ;; *) die "GitHub did not accept the token ($result)." ;; esac
}

cmd_uninstall() {
  config_defaults
  config_load
  confirm "Remove the service, every Trackstar VM, the keychain token, the config and state?" || die "cancelled"
  service_remove
  if limactl_path >/dev/null 2>&1; then
    vm_sweep_orphans
    vm_exists "$(vm_base_name)" && { vm_stop "$(vm_base_name)"; vm_delete "$(vm_base_name)"; }
  fi
  token_delete
  rm -rf "$TS_CONFIG_DIR" "$TS_STATE_DIR"
  info "Removed. The Trackstar folder itself is untouched; delete it by hand if you want."
}

cmd_run() { load_config; supervisor_run; }

cmd_help() {
  cat <<HELP
Trackstar $TS_VERSION: a secure, disposable, self-hosted GitHub Actions runner for a spare Mac.

Usage: trackstar <command>

  setup        Ask a few questions, store the token in the keychain, build the VM, start the service
               options: --scope repo|org  --target NAME  --poll-repos "o/r o/r"  --labels LABEL
                        --yes  --token-stdin  --no-service  --no-base  $PUBLIC_FLAG
  status       Service state, base age, token expiry, recent jobs
  logs         Show the log (-f to follow)
  doctor       Check everything, including a break-out test in a throwaway VM (--quick skips it)
  rebuild      Rebuild the base VM (also happens automatically every REBUILD_DAYS)
  pause        Stop starting new jobs     resume   Start them again
  token rotate Replace the stored token
  uninstall    Remove everything Trackstar created
  version      Print the version
HELP
}
