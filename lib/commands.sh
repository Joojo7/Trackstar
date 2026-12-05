# shellcheck shell=bash
# The user-facing commands. Each one is `cmd_<name>`.

TOKEN_PAGE="https://github.com/settings/personal-access-tokens/new"

# Link to the token form with the name, expiry and permissions already filled in.
token_page_url() { # token_page_url SCOPE TARGET
  local owner="${2%%/*}" perms="actions=read&administration=write"
  [ "$1" = org ] && perms="organization_self_hosted_runners=write&actions=read"
  printf '%s?name=trackstar&description=Trackstar+runner&target_name=%s&expires_in=30&%s\n' "$TOKEN_PAGE" "$owner" "$perms"
}

print_token_permissions() { # print_token_permissions SCOPE TARGET
  local url
  url="$(token_page_url "$1" "$2")"
  info ""
  info "Create a fine-grained token (the form opens pre-filled; check the permissions below):"
  info "  $url"
  [ -t 0 ] && command -v open >/dev/null 2>&1 && open "$url" >/dev/null 2>&1 || true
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
  ui_banner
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
      target="$(ask "Repository (owner/name or its GitHub URL)" "$TARGET")"
      target="$(normalize_repo "$target" 2>/dev/null || printf '%s' "$target")"
      while [ -t 0 ] && ! printf '%s' "$target" | grep -Eq '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'; do
        printf "Need owner/name, like octocat/hello (you typed '%s').\n" "$target" >&2
        target="$(ask "Repository (owner/name or its GitHub URL)" "")"
        target="$(normalize_repo "$target" 2>/dev/null || printf '%s' "$target")"
      done
    fi
  fi
  [ "$SCOPE" = repo ] && target="$(normalize_repo "$target" 2>/dev/null || printf '%s' "$target")"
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
  case "$result" in OK*) ui_ok "Token accepted (expires: ${result#OK })." ;; *) die "GitHub did not accept the token ($result)." ;; esac

  safety_check_targets || die "setup stopped by the public-repository check."

  config_write
  ui_ok "Config written to $TS_CONFIG_FILE"
  if [ "$no_base" = 0 ]; then
    if vm_exists "$(vm_base_name)" && ! vm_base_is_stale; then
      ui_ok "Base VM already built; keeping it ('./trackstar rebuild' to redo it)."
    else
      ui_step "Building the base VM. About 4 minutes the first time; progress is in $TS_LOG_DIR/base-build.log"
      vm_create_base || die "the base VM build failed"
    fi
  fi
  if [ "$no_service" = 0 ]; then
    service_install
    ui_ok "Service started."
  fi
  print_ready_message
}

print_ready_message() {
  local labels
  labels="$(printf '%s' "$LABELS" | tr ',' ' ' | sed 's/ /, /g')"
  info ""
  info "Checking the setup..."
  if doctor_run --quick; then
    info ""
    ui_ok "${C_BOLD}Ready.${C_RESET} Put this in a workflow and push:"
    info "    ${C_ORANGE}runs-on: [self-hosted, $labels]${C_RESET}"
    info "Watch it with './trackstar status'. Full break-out test: './trackstar doctor'."
  else
    info ""
    info "Something above failed. Fix it, then run './trackstar doctor'."
  fi
}

cmd_update() {
  load_config
  if [ -d "$TS_ROOT/.git" ]; then
    git -C "$TS_ROOT" pull --ff-only || die "git pull failed. Resolve it in $TS_ROOT, then run 'trackstar update' again."
  else
    info "Not a git checkout; refreshing the service copy only."
  fi
  if service_loaded; then service_install; info "Service restarted on the updated code."; else info "Service is not installed; run './trackstar setup'."; fi
}

load_config() {
  config_defaults
  config_load
  config_validate
}

cmd_status() {
  load_config
  ui_heading "Trackstar $TS_VERSION"
  info "  target:      $SCOPE $TARGET"
  info "  labels:      $(config_runner_labels)"
  if service_loaded; then info "  service:     ${C_GREEN}running${C_RESET} ($TS_SERVICE_LABEL)"; else info "  service:     ${C_RED}NOT loaded${C_RESET}"; fi
  [ -e "$TS_PAUSE_FILE" ] && info "  paused:      yes (no new jobs will start)"
  if vm_exists "$(vm_base_name)"; then info "  base VM:     $(vm_base_age_days || echo '?') day(s) old (rebuilt every $REBUILD_DAYS)"; else info "  base VM:     missing"; fi
  info "  running now: $(vm_list_jobs | grep -c . || true) job VM(s)"
  local result
  result="$(token_check || true)"
  case "$result" in
    OK*) info "  token:       valid (expires: ${result#OK })" ;;
    *) info "  token:       $result" ;;
  esac
  status_problems
  info "  recent jobs:"
  if [ -f "$TS_LOG_FILE" ]; then grep -E 'job VM .* (started|finished)' "$TS_LOG_FILE" | tail -6 | sed 's/^/    /'; fi
}

# Prints "line (xN)" for runs of identical consecutive lines.
collapse_repeats() {
  awk 'function flush() { if (n > 1) print last "  (x" n ")"; else if (n == 1) print last }
       $0 == last { n++; next } { flush(); last = $0; n = 1 } END { flush() }'
}

# A problem is shown only while it is the latest word on the subject: a later "started" or
# "readable again" line means it has cleared.
status_problems() {
  local line perm=0 token=0 queue=0 base=0
  [ -f "$TS_LOG_FILE" ] || return 0
  while IFS= read -r line; do
    case "$line" in
      *"Operation not permitted"*) perm=1 ;;
      *"rejected the token"*) token=1 ;;
      *"could not read the job queue"*) queue=1 ;;
      *"base rebuild failed"*) base=1 ;;
      *"readable again"*) queue=0; token=0 ;;
      *" started ("*) perm=0; queue=0; token=0 ;;
      *"base VM missing or older"*) base=0 ;;
    esac
  done <<<"$(tail -n 200 "$TS_LOG_FILE")"
  [ "$perm" -eq 0 ] || info "  ${C_RED}${C_BOLD}PROBLEM:${C_RESET}     macOS blocked the service from reading the program. Run './trackstar update'."
  [ "$token" -eq 0 ] || info "  ${C_RED}${C_BOLD}PROBLEM:${C_RESET}     GitHub rejected the token. Run './trackstar token rotate'."
  [ "$queue" -eq 0 ] || info "  ${C_RED}${C_BOLD}PROBLEM:${C_RESET}     cannot read the job queue. Run './trackstar doctor'."
  [ "$base" -eq 0 ] || info "  ${C_RED}${C_BOLD}PROBLEM:${C_RESET}     the base VM rebuild failed. Run './trackstar rebuild'."
}

cmd_logs() {
  [ -f "$TS_LOG_FILE" ] || die "no log yet: $TS_LOG_FILE"
  if [ "${1:-}" = --follow ] || [ "${1:-}" = -f ]; then tail -n 50 -f "$TS_LOG_FILE"; else tail -n "${1:-200}" "$TS_LOG_FILE" | collapse_repeats; fi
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

# cleanup [--all]: removes leftover job VMs. While the service is running, VMs that are still
# running are real jobs and are kept unless --all is given. The base VM is never touched.
cmd_cleanup() {
  load_config
  local all=0 removed=0 kept=0 name status
  [ "${1:-}" = --all ] && all=1
  while read -r name status; do
    case "$name" in "$(vm_job_prefix)"*) ;; *) continue ;; esac
    if [ "$status" = Running ] && [ "$all" = 0 ] && service_loaded; then
      kept=$((kept + 1))
      continue
    fi
    vm_stop "$name"
    vm_delete "$name"
    removed=$((removed + 1))
  done <<<"$(limactl_run list --format '{{.Name}} {{.Status}}' 2>/dev/null)"
  ui_ok "Removed $removed leftover job VM(s)."
  [ "$kept" -eq 0 ] || info "Kept $kept running job VM(s) (a job is probably using them). Use './trackstar cleanup --all' to remove those too."
}

JOBS_PARALLEL=6

# Tab-separated rows (when, repo, workflow, job, result, duration) for the jobs in one run that carry our label.
jobs_rows_for_run() { # jobs_rows_for_run REPO RUN_ID MARKER
  local jobs
  jobs="$(gh_api GET "/repos/$1/actions/runs/$2/jobs")" || return 0
  printf '%s' "$jobs" | jq -r --arg repo "$1" --arg m "$3" '
    .jobs[] | select(.labels | index($m)) |
    [(.created_at // ""), $repo, .workflow_name, .name, (.conclusion // .status),
     (if .completed_at and .started_at then (((.completed_at | fromdateiso8601) - (.started_at | fromdateiso8601)) | tostring + "s") else "-" end)] | @tsv'
}

# One repository: its latest runs, their jobs fetched a few at a time. Rows go to $3.
jobs_rows_for_repo() { # jobs_rows_for_repo REPO LIMIT OUTFILE
  local repo="$1" limit="$2" out="$3" runs run_id n=0 dir
  runs="$(gh_api GET "/repos/$repo/actions/runs?per_page=$limit")" || { warn "could not read $repo (HTTP $GH_LAST_STATUS)"; return 0; }
  dir="$(mktemp -d)"
  for run_id in $(printf '%s' "$runs" | jq -r '.workflow_runs[].id'); do
    jobs_rows_for_run "$repo" "$run_id" "$(config_marker_label)" >"$dir/$run_id" &
    n=$((n + 1))
    if [ $((n % JOBS_PARALLEL)) -eq 0 ]; then wait; fi
  done
  wait
  cat "$dir"/* >"$out" 2>/dev/null || : >"$out"
  rm -rf "$dir"
}

# jobs [N]: the last N jobs that ran (or are waiting) on this runner, from GitHub.
# Repositories and runs are read in parallel, so it takes a few seconds, not a minute.
cmd_jobs() {
  load_config
  local limit="${1:-10}" repo marker dir rows
  config_is_uint "$limit" || die "usage: trackstar jobs [how-many]"
  [ "$limit" -le 30 ] || limit=30
  marker="$(config_marker_label)"
  dir="$(mktemp -d)"
  while IFS= read -r repo; do
    [ -n "$repo" ] || continue
    jobs_rows_for_repo "$repo" "$limit" "$dir/$(printf '%s' "$repo" | tr '/' '_')" &
  done <<<"$(queue_repos)"
  wait
  rows="$(cat "$dir"/* 2>/dev/null | sort -r | head -n "$limit")"
  rm -rf "$dir"
  ui_heading "Recent jobs on this runner (label '$marker')"
  [ -n "$rows" ] || { info "  none yet"; return 0; }
  printf '%s\n' "$rows" | while IFS="$(printf '\t')" read -r when repo workflow name result duration; do
    case "$result" in
      success) result="${C_GREEN}success${C_RESET}" ;;
      failure | cancelled | timed_out) result="${C_RED}${result}${C_RESET}" ;;
    esac
    printf '  %s  %-24s %-18s %-18s %s  %s\n' "${when%Z}" "$repo" "$workflow" "$name" "$result" "$duration"
  done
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
  ui_banner
  cat <<HELP
Usage: trackstar <command>

  setup        Ask a few questions, store the token in the keychain, build the VM, start the service
               options: --scope repo|org  --target NAME  --poll-repos "o/r o/r"  --labels LABEL
                        --yes  --token-stdin  --no-service  --no-base  $PUBLIC_FLAG
  update       git pull, then restart the service on the new code
  status       Service state, base age, token expiry, recent jobs
  logs         Show the log (-f to follow)
  doctor       Check everything, including a break-out test in a throwaway VM (--quick skips it)
  rebuild      Rebuild the base VM (also happens automatically every REBUILD_DAYS)
  jobs         Recent jobs that ran on this runner (result and how long)
  config       Show or change settings: config set KEY VALUE (applies live, no restart)
  features     Optional extras, on or off: enable / disable NAME
  cleanup      Remove leftover job VMs (--all also removes running ones)
  pause        Stop starting new jobs     resume   Start them again
  token rotate Replace the stored token
  uninstall    Remove everything Trackstar created
  version      Print the version
HELP
}
