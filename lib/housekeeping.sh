# shellcheck shell=bash
# Housekeeping (feature auto-cleanup): keeps the Mac from filling up. Runs about once an hour from the
# supervisor and never touches a VM that a job could be using.

HOUSEKEEPING_EVERY_SECONDS="${TRACKSTAR_HOUSEKEEPING_EVERY:-3600}"
LOG_KEEP_BYTES="${TRACKSTAR_LOG_KEEP_BYTES:-5242880}"

# Free space, in whole GiB, on the disk that holds the VMs.
host_free_disk_gb() {
  if [ -n "${TRACKSTAR_FREE_DISK_GB:-}" ]; then printf '%s\n' "$TRACKSTAR_FREE_DISK_GB"; return; fi
  df -k "$HOME" 2>/dev/null | awk 'NR == 2 { printf "%d\n", $4 / 1048576 }'
}

# Removes job VMs that no running job owns. Only called while no job is running; the warm spare is kept.
housekeeping_vms() {
  local vm spare="" n=0
  [ ! -f "$(spare_file)" ] || spare="$(cat "$(spare_file)")"
  [ ! -f "$(spare_building_file)" ] || return 0
  for vm in $(vm_list_jobs); do
    [ "$vm" = "$spare" ] && continue
    vm_delete "$vm"
    n=$((n + 1))
  done
  [ "$n" -eq 0 ] || log "housekeeping: removed $n leftover job VM(s)"
}

# Cuts every log file in the log folder down to its last LOG_KEEP_BYTES, so none can grow without limit.
housekeeping_logs() {
  local f size tmp
  for f in "$TS_LOG_DIR"/*; do
    [ -f "$f" ] || continue
    size="$(stat -f %z "$f" 2>/dev/null || stat -c %s "$f" 2>/dev/null || echo 0)"
    [ "$size" -gt "$LOG_KEEP_BYTES" ] || continue
    case "$f" in
      *.log | *.log.1) ;;
      *) continue ;;
    esac
    tmp="$f.trim.$$"
    tail -c "$LOG_KEEP_BYTES" "$f" >"$tmp" && cat "$tmp" >"$f"
    rm -f "$tmp"
    log "housekeeping: trimmed $(basename "$f") from $((size / 1048576)) MB"
  done
}

# Warns (log + alert) when free disk space is under MIN_FREE_DISK_GB. 0 turns the warning off.
housekeeping_disk_watch() {
  local free
  [ "$MIN_FREE_DISK_GB" -gt 0 ] || return 0
  free="$(host_free_disk_gb)"
  if [ -n "$free" ] && [ "$free" -lt "$MIN_FREE_DISK_GB" ]; then
    log "low disk space: ${free} GiB free (warning level ${MIN_FREE_DISK_GB} GiB)"
    notify_once low-disk "This Mac has only ${free} GiB of disk left. Run 'trackstar cleanup' or free some space."
  else
    notify_clear low-disk
  fi
}

# housekeeping_run RUNNING_JOBS: the hourly pass. Cleaning needs AUTO_CLEANUP=1 and an idle runner.
housekeeping_run() {
  housekeeping_disk_watch
  [ "$AUTO_CLEANUP" = 1 ] || return 0
  housekeeping_logs
  [ "${1:-0}" -eq 0 ] || return 0
  housekeeping_vms
}
