# shellcheck shell=bash
# The supervisor loop (`trackstar run`): polls the queue, runs one clone per job, deletes it after.

LOG_ROTATE_BYTES="${TRACKSTAR_LOG_ROTATE_BYTES:-5242880}"
MAX_BACKOFF_SECONDS=300

# Copy-truncate: launchd keeps the file open, so the file cannot be moved.
rotate_log() {
  local size
  [ -f "$TS_LOG_FILE" ] || return 0
  size="$(stat -c %s "$TS_LOG_FILE" 2>/dev/null || stat -f %z "$TS_LOG_FILE" 2>/dev/null || echo 0)"
  [ "$size" -lt "$LOG_ROTATE_BYTES" ] && return 0
  cp "$TS_LOG_FILE" "$TS_LOG_FILE.1" && : >"$TS_LOG_FILE"
}

# Warm spare (WARM_SPARE=1): one clone booted ahead of time, so a job starts without the ~14 s boot.
spare_file() { printf '%s\n' "$TS_STATE_DIR/spare"; }
spare_building_file() { printf '%s\n' "$TS_STATE_DIR/spare.building"; }

# Prints the name of a ready spare and forgets it, or fails.
spare_take() {
  local file name
  file="$(spare_file)"
  [ -f "$file" ] || return 1
  name="$(cat "$file")"
  rm -f "$file"
  vm_exists "$name" || return 1
  printf '%s\n' "$name"
}

spare_discard() {
  local file name
  file="$(spare_file)"
  [ -f "$file" ] || return 0
  name="$(cat "$file")"
  rm -f "$file"
  vm_delete "$name"
}

# Starts a spare in the background unless one exists or is being built, and the Mac has room.
spare_prepare() {
  local building pid name
  [ "$WARM_SPARE" = 1 ] || return 0
  [ ! -f "$(spare_file)" ] || return 0
  building="$(spare_building_file)"
  if [ -f "$building" ]; then
    pid="$(cat "$building")"
    kill -0 "$pid" 2>/dev/null && return 0
  fi
  host_has_headroom || return 0
  (
    name="$(vm_job_prefix)spare-$(date +%s)-$RANDOM"
    printf '%s\n' "$BASHPID" >"$building"
    if vm_clone "$name"; then printf '%s\n' "$name" >"$(spare_file)"; else vm_delete "$name"; fi
    rm -f "$building"
  ) &
}

# run_one_job: a subshell, so its EXIT trap deletes the clone however the job ends.
run_one_job() (
  local vm jit watchdog
  vm="$(vm_job_prefix)$(date +%s)-$RANDOM"
  trap 'vm_delete "$vm"' EXIT
  jit="$(jit_mint "$vm")" || { log "could not mint a runner config (HTTP $GH_LAST_STATUS)"; exit 1; }
  [ -n "$jit" ] && [ "$jit" != null ] || { log "GitHub returned no runner config"; exit 1; }
  if spare="$(spare_take)"; then
    vm="$spare"
    log "using the warm spare $vm"
  elif ! vm_clone "$vm"; then
    log "could not start a clone of the base VM"
    notify_once clone-failed "A job could not start: cloning the base VM failed. Run 'trackstar doctor' on the Mac."
    exit 1
  fi
  log "job VM $vm started ($(host_snapshot))"
  # The watchdog stops the VM if the job runs past MAX_JOB_MINUTES.
  (
    sleep $((MAX_JOB_MINUTES * 60))
    log "job VM $vm hit $MAX_JOB_MINUTES minutes; stopping"
    vm_stop "$vm"
  ) &
  watchdog=$!
  printf '%s\n' "$jit" | vm_run "$vm" || log "runner in $vm exited with an error"
  pkill -P "$watchdog" 2>/dev/null || true
  kill "$watchdog" 2>/dev/null || true
  vm_stop "$vm"
  log "job VM $vm finished ($(host_snapshot))"
)

# Space separated list of the PIDs from $1 that are still alive.
alive_pids() {
  local pid alive=""
  for pid in $1; do kill -0 "$pid" 2>/dev/null && alive="$alive $pid"; done
  printf '%s\n' "${alive# }"
}

count_words() { printf '%s\n' "$1" | wc -w | tr -d ' '; }

backoff_seconds() { # backoff_seconds FAILURES
  local n="$1" s="$POLL_SECONDS"
  while [ "$n" -gt 0 ] && [ "$s" -lt "$MAX_BACKOFF_SECONDS" ]; do s=$((s * 2)); n=$((n - 1)); done
  [ "$s" -gt "$MAX_BACKOFF_SECONDS" ] && s="$MAX_BACKOFF_SECONDS"
  printf '%s\n' "$s"
}

# Once an hour: warn (in the log and via NOTIFY_URL) when the token has under a week left.
token_expiry_watch() {
  local result days
  result="$(token_check || true)"
  case "$result" in
    OK*)
      days="$(expiry_days_left "${result#OK }")"
      if [ -n "$days" ] && [ "$days" -le 7 ]; then
        log "the GitHub token expires in $days day(s): run 'trackstar token rotate'"
        notify_once token-expiry "The GitHub token expires in $days day(s). Run 'trackstar token rotate' on the Mac."
      else
        notify_clear token-expiry
      fi ;;
  esac
}

# Re-reads the config file so `trackstar config set` takes effect without a restart.
# A file that does not validate is ignored (and logged once), so a typo cannot stop the service.
config_reload() {
  if ( config_defaults; config_load; config_validate ) >/dev/null 2>&1; then
    config_defaults
    config_load
    RELOAD_WARNED=0
  elif [ "${RELOAD_WARNED:-0}" = 0 ]; then
    log "config file is invalid; keeping the previous settings (run './trackstar doctor')"
    RELOAD_WARNED=1
  fi
}

supervisor_run() {
  local pids="" running queued failures=0 rc last_watch=0 last_housekeeping=0 now
  ensure_dirs
  vm_sweep_orphans
  rm -f "$(spare_file)" "$(spare_building_file)"
  log "trackstar $TS_VERSION started ($SCOPE $TARGET, labels $(config_runner_labels), concurrency $CONCURRENCY)"
  while :; do
    rotate_log
    config_reload
    pids="$(alive_pids "$pids")"
    running="$(count_words "$pids")"
    if [ "$running" -eq 0 ] && vm_base_is_stale; then
      log "base VM missing or older than $REBUILD_DAYS days; rebuilding"
      spare_discard
      vm_create_base || { log "base rebuild failed"; notify_once base-rebuild "The base VM rebuild failed. Run 'trackstar rebuild' on the Mac."; }
    fi
    if [ -e "$TS_PAUSE_FILE" ]; then
      sleep "$POLL_SECONDS"
      continue
    fi
    now="$(date +%s)"
    if [ $((now - last_watch)) -ge 3600 ]; then last_watch="$now"; token_expiry_watch; fi
    if [ $((now - last_housekeeping)) -ge "$HOUSEKEEPING_EVERY_SECONDS" ]; then last_housekeeping="$now"; housekeeping_run "$running"; fi
    rc=0
    queued="$(queued_job_count)" || rc=$?
    if [ "$rc" -ne 0 ]; then
      failures=$((failures + 1))
      if [ "$rc" -eq 2 ]; then
        log "GitHub rejected the token. It has probably expired or been revoked: run 'trackstar token rotate'."
        notify_once token-rejected "GitHub rejected the token (expired or revoked). Run 'trackstar token rotate' on the Mac."
      else
        log "could not read the job queue (HTTP $GH_LAST_STATUS); retrying"
        [ "$failures" -lt 3 ] || notify_once queue-failing "Trackstar cannot read the GitHub job queue (HTTP $GH_LAST_STATUS) after $failures tries."
      fi
      sleep "$(backoff_seconds "$failures")"
      continue
    fi
    if [ "$failures" -ne 0 ]; then
      log "job queue readable again"
      notify_clear queue-failing
      notify_clear token-rejected
    fi
    failures=0
    while [ "$running" -lt "$CONCURRENCY" ] && [ "$queued" -gt "$running" ]; do
      if ! host_has_headroom; then
        log "Mac is busy (free memory or load over the limit); holding $queued queued job(s)"
        break
      fi
      run_one_job &
      pids="$pids $!"
      pids="${pids# }"
      running=$((running + 1))
      sleep 2
    done
    [ "$queued" -gt 0 ] || spare_prepare
    sleep "$POLL_SECONDS"
  done
}
