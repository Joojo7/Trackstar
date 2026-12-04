#!/usr/bin/env bats
load helpers

setup() {
  load_libs
  SCOPE=repo; TARGET=acme/widgets
  CALLS="$BATS_TEST_TMPDIR/calls"; : >"$CALLS"
  jit_mint() { echo "ENCODED-JIT"; }
  vm_clone() { echo "clone $1" >>"$CALLS"; }
  vm_stop() { echo "stop $1" >>"$CALLS"; }
  vm_delete() { echo "delete $1" >>"$CALLS"; }
  vm_run() { echo "run $1" >>"$CALLS"; cat >"$BATS_TEST_TMPDIR/jit-stdin"; }
}

@test "a job clones, runs with the JIT config on stdin, stops and deletes the clone" {
  run run_one_job
  [ "$status" -eq 0 ]
  [ "$(awk '{print $1}' "$CALLS" | paste -sd, -)" = "clone,run,stop,delete" ]
  [ "$(cat "$BATS_TEST_TMPDIR/jit-stdin")" = ENCODED-JIT ]
}

@test "the clone is deleted even when the runner fails" {
  vm_run() { echo "run $1" >>"$CALLS"; return 1; }
  run run_one_job
  grep -q '^delete ' "$CALLS"
}

@test "no clone is started when GitHub gives no runner config" {
  jit_mint() { return 1; }
  run run_one_job
  [ "$status" -ne 0 ]
  ! grep -q '^clone ' "$CALLS"
}

@test "a null runner config is not run" {
  jit_mint() { echo null; }
  run run_one_job
  [ "$status" -ne 0 ]
  ! grep -q '^clone ' "$CALLS"
}

@test "the clone is named with the job prefix so orphans can be swept" {
  run run_one_job
  grep -q '^clone trackstar-job-' "$CALLS"
}

@test "the watchdog stops the VM when the job outlives the limit" {
  MAX_JOB_MINUTES=0
  vm_run() { sleep 2; }
  run run_one_job
  [ "$(grep -c '^stop ' "$CALLS")" -ge 1 ]
}

@test "orphaned job VMs are swept at startup" {
  vm_list_jobs() { printf 'trackstar-job-1\ntrackstar-job-2\n'; }
  run vm_sweep_orphans
  [ "$(grep -c '^delete ' "$CALLS")" = 2 ]
  [[ "$output" == *"removed 2 orphaned"* ]]
}

@test "the base is never swept as an orphan" {
  vm_list_jobs() { limactl_run() { printf 'trackstar-base\ntrackstar-job-9\n'; }; limactl_run | grep "^$(vm_job_prefix)"; }
  run vm_list_jobs
  [ "$output" = trackstar-job-9 ]
}

@test "cleanup removes stopped job VMs, keeps running ones and the base" {
  limactl_run() { printf 'trackstar-job-1 Stopped\ntrackstar-job-2 Running\ntrackstar-base Stopped\nother Stopped\n'; }
  service_loaded() { return 0; }
  load_config() { :; }
  deleted=""
  vm_stop() { :; }
  vm_delete() { deleted="$deleted $1"; }
  cmd_cleanup >/dev/null
  [ "$deleted" = " trackstar-job-1" ]
  deleted=""
  cmd_cleanup --all >/dev/null
  [ "$deleted" = " trackstar-job-1 trackstar-job-2" ]
}
