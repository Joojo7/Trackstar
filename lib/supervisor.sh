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

# run_one_job: a subshell, so its EXIT trap deletes the clone however the job ends.
run_one_job() (
  local vm jit watchdog
  vm="$(vm_job_prefix)$(date +%s)-$RANDOM"
  trap 'vm_delete "$vm"' EXIT
  jit="$(jit_mint "$vm")" || { log "could not mint a runner config (HTTP $GH_LAST_STATUS)"; exit 1; }
  [ -n "$jit" ] && [ "$jit" != null ] || { log "GitHub returned no runner config"; exit 1; }
  vm_clone "$vm" || { log "could not start a clone of the base VM"; exit 1; }
  log "job VM $vm started"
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
  log "job VM $vm finished"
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

supervisor_run() {
  local pids="" running queued failures=0 rc
  ensure_dirs
  vm_sweep_orphans
  log "trackstar $TS_VERSION started ($SCOPE $TARGET, labels $(config_runner_labels), concurrency $CONCURRENCY)"
  while :; do
    rotate_log
    pids="$(alive_pids "$pids")"
    running="$(count_words "$pids")"
    if [ "$running" -eq 0 ] && vm_base_is_stale; then
      log "base VM missing or older than $REBUILD_DAYS days; rebuilding"
      vm_create_base || log "base rebuild failed"
    fi
    if [ -e "$TS_PAUSE_FILE" ]; then
      sleep "$POLL_SECONDS"
      continue
    fi
    rc=0
    queued="$(queued_job_count)" || rc=$?
    if [ "$rc" -ne 0 ]; then
      failures=$((failures + 1))
      if [ "$rc" -eq 2 ]; then
        log "GitHub rejected the token. It has probably expired or been revoked: run 'trackstar token rotate'."
      else
        log "could not read the job queue (HTTP $GH_LAST_STATUS); retrying"
      fi
      sleep "$(backoff_seconds "$failures")"
      continue
    fi
    [ "$failures" -eq 0 ] || log "job queue readable again"
    failures=0
    while [ "$running" -lt "$CONCURRENCY" ] && [ "$queued" -gt "$running" ]; do
      run_one_job &
      pids="$pids $!"
      pids="${pids# }"
      running=$((running + 1))
      sleep 2
    done
    sleep "$POLL_SECONDS"
  done
}
