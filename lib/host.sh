# shellcheck shell=bash
# Facts about the Mac itself: how big a VM should be, and whether there is room to start a job.

host_cpu_count() { sysctl -n hw.logicalcpu 2>/dev/null || nproc 2>/dev/null || echo 4; }

# Installed RAM in GiB.
host_mem_gib() {
  local bytes
  bytes="$(sysctl -n hw.memsize 2>/dev/null || echo 17179869184)"
  printf '%s\n' $((bytes / 1073741824))
}

# CPUS=auto: half the host's cores, at least 2 and at most 8.
resolve_cpus() {
  local n
  [ "$CPUS" = auto ] || { printf '%s\n' "$CPUS"; return; }
  n=$(($(host_cpu_count) / 2))
  [ "$n" -ge 2 ] || n=2
  [ "$n" -le 8 ] || n=8
  printf '%s\n' "$n"
}

# MEMORY=auto: a quarter of the host's RAM, at least 4 GiB and at most 8 GiB.
resolve_memory() {
  local n
  [ "$MEMORY" = auto ] || { printf '%s\n' "$MEMORY"; return; }
  n=$(($(host_mem_gib) / 4))
  [ "$n" -ge 4 ] || n=4
  [ "$n" -le 8 ] || n=8
  printf '%sGiB\n' "$n"
}

# Memory the Mac could give a new VM without swapping: free + inactive + speculative pages, in MB.
host_free_memory_mb() {
  vm_stat 2>/dev/null | awk '
    /page size of/ { size = $8 }
    /^Pages free/ { f = $3 } /^Pages inactive/ { i = $3 } /^Pages speculative/ { s = $3 }
    END { if (size == 0) size = 4096; printf "%d\n", (f + i + s) * size / 1048576 }'
}

# One-minute load average, whole number.
host_load() { sysctl -n vm.loadavg 2>/dev/null | awk '{ printf "%d\n", $2 }'; }

# 0 when the Mac has room to start another job (settings at 0 are off).
host_has_headroom() {
  local free load
  if [ "$MIN_FREE_MEMORY_MB" -gt 0 ]; then
    free="${TRACKSTAR_FREE_MB:-$(host_free_memory_mb)}"
    [ "$free" -ge "$MIN_FREE_MEMORY_MB" ] || return 1
  fi
  if [ "$MAX_HOST_LOAD" -gt 0 ]; then
    load="${TRACKSTAR_LOAD:-$(host_load)}"
    [ "$load" -le "$MAX_HOST_LOAD" ] || return 1
  fi
  return 0
}

# Swap in use, in MB. High swap while jobs run means the Mac is short of RAM and the VM is being paged.
host_swap_used_mb() { sysctl -n vm.swapusage 2>/dev/null | awk '{ for (i = 1; i <= NF; i++) if ($i == "used") { v = $(i + 2); sub(/M.*/, "", v); printf "%d\n", v; exit } }'; }

# One line describing how busy the Mac is, for the log: "load 7, free 6579 MB, swap used 7764 MB".
host_snapshot() { printf 'load %s, free %s MB, swap used %s MB\n' "$(host_load)" "$(host_free_memory_mb)" "$(host_swap_used_mb)"; }
