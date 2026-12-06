#!/usr/bin/env bats
load helpers
setup() { load_libs; mkdir -p "$TS_STATE_DIR"; TARGET=acme; SCOPE=org; POLL_REPOS="acme/a"; }

# ---- auto sizing and load-awareness
@test "CPUS=auto is half the cores, between 2 and 8" {
  CPUS=auto
  host_cpu_count() { echo 12; }; [ "$(resolve_cpus)" = 6 ]
  host_cpu_count() { echo 2; };  [ "$(resolve_cpus)" = 2 ]
  host_cpu_count() { echo 64; }; [ "$(resolve_cpus)" = 8 ]
  CPUS=3; [ "$(resolve_cpus)" = 3 ]
}

@test "MEMORY=auto is a quarter of RAM, between 4 and 8 GiB" {
  MEMORY=auto
  host_mem_gib() { echo 16; };  [ "$(resolve_memory)" = 4GiB ]
  host_mem_gib() { echo 32; };  [ "$(resolve_memory)" = 8GiB ]
  host_mem_gib() { echo 128; }; [ "$(resolve_memory)" = 8GiB ]
  MEMORY=6GiB; [ "$(resolve_memory)" = 6GiB ]
}

@test "the load guard holds jobs when memory is low or the Mac is busy, and is off by default" {
  host_has_headroom
  MIN_FREE_MEMORY_MB=2000
  TRACKSTAR_FREE_MB=1000 run host_has_headroom; [ "$status" -eq 1 ]
  TRACKSTAR_FREE_MB=3000 run host_has_headroom; [ "$status" -eq 0 ]
  MIN_FREE_MEMORY_MB=0; MAX_HOST_LOAD=8
  TRACKSTAR_LOAD=20 run host_has_headroom; [ "$status" -eq 1 ]
  TRACKSTAR_LOAD=3 run host_has_headroom; [ "$status" -eq 0 ]
}

@test "the rendered VM template uses the resolved size" {
  CPUS=auto; MEMORY=auto
  host_cpu_count() { echo 12; }; host_mem_gib() { echo 32; }
  out="$(vm_render_yaml)"
  [[ "$out" == *"cpus: 6"* ]]
  [[ "$out" == *"memory: 8GiB"* ]]
}

# ---- registry mirrors
@test "registry mirrors are written for the job user's Docker daemon" {
  REGISTRY_MIRRORS="https://mirror.example.com https://m2.example.com"
  out="$(vm_render_yaml)"
  [[ "$out" == *'registry-mirrors'* ]]
  [[ "$out" == *'"https://mirror.example.com", "https://m2.example.com"'* ]]
  REGISTRY_MIRRORS=""
  out="$(vm_render_yaml)"
  [[ "$out" != *'registry-mirrors'* ]]
}

# ---- validation of the new settings
@test "new settings are validated" {
  for bad in "NOTIFY_URL=http://x.example/hook" 'WARM_SPARE=2' 'MEMORY=lots' 'CPUS=many' 'MIN_FREE_MEMORY_MB=-1' 'REGISTRY_MIRRORS=http://m' 'DISK=big'; do
    config_defaults; TARGET=acme; SCOPE=org; POLL_REPOS="acme/a"
    printf -v "${bad%%=*}" '%s' "${bad#*=}"
    run config_validate
    [ "$status" -ne 0 ] || { echo "accepted: $bad"; return 1; }
  done
  config_defaults; TARGET=acme; SCOPE=org; POLL_REPOS=auto; CPUS=auto; MEMORY=auto; WARM_SPARE=1; NOTIFY_URL=https://hooks.example.com/x
  config_validate
}

# ---- org repo discovery
@test "POLL_REPOS=auto lists active org repos, skips archived, and caches" {
  POLL_REPOS=auto
  calls=0
  gh_api() { calls=$((calls + 1)); echo "$calls" >"$BATS_TEST_TMPDIR/calls"; echo '[{"full_name":"acme/a","archived":false,"disabled":false},{"full_name":"acme/old","archived":true,"disabled":false},{"full_name":"acme/b","archived":false,"disabled":false}]'; }
  [ "$(queue_repos)" = "$(printf 'acme/a\nacme/b')" ]
  [ "$(queue_repos)" = "$(printf 'acme/a\nacme/b')" ]
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = 1 ]
}

# ---- alerts
@test "alerts go to the webhook with the URL on stdin, never in argv" {
  NOTIFY_URL="https://hooks.example.com/SECRETPATH"
  stub_cmd curl 'cat >"$BATS_TEST_TMPDIR/curl-stdin"; echo "$@" >"$BATS_TEST_TMPDIR/curl-args"'
  notify "hello"
  grep -q SECRETPATH "$BATS_TEST_TMPDIR/curl-stdin"
  ! grep -q SECRETPATH "$BATS_TEST_TMPDIR/curl-args"
  grep -q "hello" "$BATS_TEST_TMPDIR/curl-args"
}

@test "alerts are off without a URL and are sent once per day per problem" {
  NOTIFY_URL=""
  stub_cmd curl 'echo x >>"$BATS_TEST_TMPDIR/sent"'
  notify_once k "m"
  [ ! -f "$BATS_TEST_TMPDIR/sent" ]
  NOTIFY_URL="https://hooks.example.com/x"
  notify_once k "m"; notify_once k "m"
  [ "$(wc -l <"$BATS_TEST_TMPDIR/sent" | tr -d ' ')" = 1 ]
  notify_clear k
  notify_once k "m"
  [ "$(wc -l <"$BATS_TEST_TMPDIR/sent" | tr -d ' ')" = 2 ]
}

@test "token expiry is counted in whole days" {
  in5="$(date -u -v+5d '+%Y-%m-%d %H:%M:%S UTC' 2>/dev/null || date -u -d '+5 days' '+%Y-%m-%d %H:%M:%S UTC')"
  [ "$(expiry_days_left "$in5")" -ge 4 ]
  [ -z "$(expiry_days_left none)" ]
}

# ---- warm spare
@test "a warm spare is handed out once, and only if it still exists" {
  vm_exists() { [ "$1" = trackstar-job-spare-1 ]; }
  [ -z "$(spare_take 2>/dev/null || true)" ]
  echo trackstar-job-spare-1 >"$(spare_file)"
  [ "$(spare_take)" = trackstar-job-spare-1 ]
  run spare_take; [ "$status" -ne 0 ]
  echo gone >"$(spare_file)"
  run spare_take; [ "$status" -ne 0 ]
}

@test "discarding the spare deletes its VM" {
  deleted=""; vm_delete() { deleted="$1"; }
  echo trackstar-job-spare-2 >"$(spare_file)"
  spare_discard
  [ "$deleted" = trackstar-job-spare-2 ]
  [ ! -f "$(spare_file)" ]
}

# ---- friendly settings layer
@test "config set validates before saving and keeps the old value on error" {
  config_write
  run config_set WARM_SPARE 5
  [ "$status" -ne 0 ]
  [ "$WARM_SPARE" = 0 ]
  grep -q '^WARM_SPARE=0$' "$TS_CONFIG_FILE"
  config_set WARM_SPARE 1 >/dev/null
  grep -q '^WARM_SPARE=1$' "$TS_CONFIG_FILE"
}

@test "config set says when a rebuild is needed" {
  config_write
  out="$(config_set MEMORY 8GiB)"
  [[ "$out" == *"./trackstar rebuild"* ]]
  out="$(config_set POLL_SECONDS 45)"
  [[ "$out" == *"No restart needed"* ]]
}

@test "enable and disable switch features by plain name" {
  config_write; load_config() { :; }
  cmd_enable warm-spare >/dev/null; [ "$WARM_SPARE" = 1 ]; feature_is_on warm-spare
  cmd_enable load-guard >/dev/null; [ "$MIN_FREE_MEMORY_MB" -gt 0 ]; feature_is_on load-guard
  cmd_enable auto-size >/dev/null; [ "$CPUS" = auto ]
  cmd_enable alerts https://hooks.example.com/x >/dev/null; feature_is_on alerts
  cmd_enable auto-repos >/dev/null; [ "$POLL_REPOS" = auto ]
  spare_discard() { :; }
  cmd_disable warm-spare >/dev/null; [ "$WARM_SPARE" = 0 ]
  cmd_disable alerts >/dev/null; [ -z "$NOTIFY_URL" ]
  run cmd_enable nonsense; [ "$status" -ne 0 ]
  run cmd_enable alerts; [ "$status" -ne 0 ]
}

@test "every setting has a plain-language description" {
  for k in $TS_CONFIG_KEYS; do [ -n "$(setting_help "$k")" ] || { echo "no help for $k"; return 1; }; done
}

@test "the supervisor ignores an invalid config instead of dying" {
  config_write
  config_set WARM_SPARE 1 >/dev/null
  printf 'WARM_SPARE=banana\n' >>"$TS_CONFIG_FILE"
  config_reload
  [ "$WARM_SPARE" = 1 ]
  TS_LOG_FILE="$BATS_TEST_TMPDIR/l"; : >"$TS_LOG_FILE"
}

# ---- doctor capability checks
@test "doctor reports missing capabilities" {
  DOCTOR_FAILS=0
  fake_runner() { case "$1" in *buildx*) return 1 ;; *ghcr.io*) echo 401 ;; *) return 0 ;; esac; }
  run doctor_capabilities fake_runner
  [[ "$output" == *"FAIL"*"buildx"* ]]
  [[ "$output" == *"PASS"*"ghcr.io is reachable"* ]]
  [[ "$output" == *"PASS"*"git is installed"* ]]
}

# ---- jobs
@test "jobs lists only jobs with our label, newest first, reading repos in parallel" {
  SCOPE=org; TARGET=acme; POLL_REPOS="acme/a acme/b"; LABELS=trackstar
  gh_api() {
    case "$2" in
      */acme/a/actions/runs\?*|*/repos/acme/a/actions/runs\?*) echo '{"workflow_runs":[{"id":1}]}' ;;
      */repos/acme/b/actions/runs\?*) echo '{"workflow_runs":[{"id":2}]}' ;;
      */repos/acme/a/actions/runs/1/jobs) echo '{"jobs":[{"created_at":"2026-12-05T01:00:00Z","workflow_name":"ci","name":"unit","labels":["self-hosted","trackstar"],"conclusion":"success","started_at":"2026-12-05T01:00:00Z","completed_at":"2026-12-05T01:01:30Z"},{"created_at":"2026-12-05T01:00:00Z","workflow_name":"ci","name":"hosted","labels":["ubuntu-latest"],"conclusion":"success"}]}' ;;
      */repos/acme/b/actions/runs/2/jobs) echo '{"jobs":[{"created_at":"2026-12-05T02:00:00Z","workflow_name":"ci","name":"e2e","labels":["trackstar"],"status":"in_progress"}]}' ;;
    esac
  }
  load_config() { :; }
  out="$(cmd_jobs 10)"
  [[ "$out" == *"unit"* && "$out" == *"90s"* ]]
  [[ "$out" == *"e2e"* && "$out" == *"in_progress"* ]]
  [[ "$out" != *"hosted"* ]]
  [ "$(printf '%s\n' "$out" | grep -n e2e | cut -d: -f1)" -lt "$(printf '%s\n' "$out" | grep -n unit | cut -d: -f1)" ]
}

@test "the host snapshot reports load, free memory and swap" {
  host_load() { echo 7; }; host_free_memory_mb() { echo 6579; }
  sysctl() { echo "total = 9216.00M  used = 7764.50M  free = 1451.50M  (encrypted)"; }
  [ "$(host_snapshot)" = "load 7, free 6579 MB, swap used 7764 MB" ]
}

# ---- rosetta
@test "rosetta is off by default: no block in the VM template and no leftover placeholder" {
  out="$(vm_render_yaml)"
  [[ "$out" != *"rosetta:"* ]]
  [[ "$out" != *"@ROSETTA@"* ]]
}

@test "rosetta on Apple Silicon adds the Lima rosetta block with binfmt" {
  ROSETTA=1; export TRACKSTAR_ARCH=aarch64
  touch "$BATS_TEST_TMPDIR/rosetta"; TRACKSTAR_ROSETTA_PATH="$BATS_TEST_TMPDIR/rosetta"; ROSETTA_BINARY="$TRACKSTAR_ROSETTA_PATH"
  out="$(vm_render_yaml)"
  [[ "$out" == *$'rosetta:\n  enabled: true\n  binfmt: true'* ]]
  [[ "$out" != *"@ROSETTA@"* ]]
}

@test "rosetta on but not installed stops with the install command" {
  ROSETTA=1; export TRACKSTAR_ARCH=aarch64; ROSETTA_BINARY="$BATS_TEST_TMPDIR/missing"
  run vm_render_yaml
  [ "$status" -ne 0 ]
  [[ "$output" == *"softwareupdate --install-rosetta"* ]]
}

@test "rosetta is ignored with a warning on an Intel Mac" {
  ROSETTA=1; export TRACKSTAR_ARCH=x86_64
  run vm_render_yaml
  [ "$status" -eq 0 ]
  [[ "$output" == *"Intel"* ]]
  [[ "$output" != *"rosetta:"* ]]
}

@test "ROSETTA is validated and described" {
  ROSETTA=2; run config_validate; [ "$status" -ne 0 ]
  ROSETTA=0; config_validate
  [ -n "$(setting_help ROSETTA)" ]
  setting_needs_rebuild ROSETTA
}

@test "enable rosetta is refused on Intel and switched on for Apple Silicon" {
  config_write; load_config() { :; }
  export TRACKSTAR_ARCH=x86_64
  run cmd_enable rosetta; [ "$status" -ne 0 ]; [[ "$output" == *"Intel"* ]]
  export TRACKSTAR_ARCH=aarch64; ROSETTA_BINARY="$BATS_TEST_TMPDIR/missing"
  out="$(cmd_enable rosetta)"
  [[ "$out" == *"softwareupdate --install-rosetta"* && "$out" == *"./trackstar rebuild"* ]]
  cmd_enable rosetta >/dev/null; [ "$ROSETTA" = 1 ]; feature_is_on rosetta
  cmd_disable rosetta >/dev/null; [ "$ROSETTA" = 0 ]
  [[ " $FEATURES " == *" rosetta "* ]]
}

@test "doctor checks Rosetta only when it is active, and reports a failure" {
  ROSETTA=1; export TRACKSTAR_ARCH=aarch64; DOCTOR_FAILS=0
  fake_ok() { case "$1" in *amd64*) echo x86_64 ;; *ghcr.io*) echo 401 ;; *) return 0 ;; esac; }
  run doctor_capabilities fake_ok
  [[ "$output" == *"PASS"*"Rosetta is registered"* && "$output" == *"PASS"*"x86-64 container image runs"* ]]
  fake_bad() { case "$1" in *binfmt_misc*) return 1 ;; *amd64*) echo aarch64 ;; *ghcr.io*) echo 401 ;; *) return 0 ;; esac; }
  run doctor_capabilities fake_bad
  [[ "$output" == *"FAIL"*"Rosetta is registered"* && "$output" == *"FAIL"*"x86-64 container image did not run"* ]]
  ROSETTA=0
  run doctor_capabilities fake_ok
  [[ "$output" != *"Rosetta"* ]]
}

# ---- auto-cleanup (housekeeping)
@test "auto-cleanup is off by default and the switch sets both settings" {
  [ "$AUTO_CLEANUP" = 0 ]; [ "$MIN_FREE_DISK_GB" = 0 ]
  ! feature_is_on auto-cleanup
  config_write; load_config() { :; }
  cmd_enable auto-cleanup >/dev/null
  [ "$AUTO_CLEANUP" = 1 ]; [ "$MIN_FREE_DISK_GB" = 20 ]
  feature_is_on auto-cleanup
  cmd_disable auto-cleanup >/dev/null
  [ "$AUTO_CLEANUP" = 0 ]; [ "$MIN_FREE_DISK_GB" = 0 ]
}

@test "config rejects a bad AUTO_CLEANUP or MIN_FREE_DISK_GB" {
  AUTO_CLEANUP=2; run config_validate; [ "$status" -ne 0 ]
  AUTO_CLEANUP=0; MIN_FREE_DISK_GB=lots; run config_validate; [ "$status" -ne 0 ]
}

@test "housekeeping removes leftover job VMs but keeps the warm spare" {
  mkdir -p "$TS_STATE_DIR"; echo trackstar-job-spare-1 >"$(spare_file)"
  vm_list_jobs() { printf '%s\n' trackstar-job-1 trackstar-job-spare-1 trackstar-job-2; }
  vm_delete() { echo "$1" >>"$BATS_TEST_TMPDIR/deleted"; }
  housekeeping_vms >/dev/null
  [ "$(sort "$BATS_TEST_TMPDIR/deleted" | tr '\n' ' ')" = "trackstar-job-1 trackstar-job-2 " ]
}

@test "housekeeping does nothing to VMs while a spare is being built" {
  mkdir -p "$TS_STATE_DIR"; echo 1 >"$(spare_building_file)"
  vm_list_jobs() { echo trackstar-job-1; }
  vm_delete() { echo "$1" >"$BATS_TEST_TMPDIR/deleted"; }
  housekeeping_vms
  [ ! -e "$BATS_TEST_TMPDIR/deleted" ]
}

@test "housekeeping_run leaves VMs alone while a job runs, and everything alone when off" {
  vm_list_jobs() { echo trackstar-job-1; }
  vm_delete() { echo "$1" >"$BATS_TEST_TMPDIR/deleted"; }
  AUTO_CLEANUP=0; housekeeping_run 0; [ ! -e "$BATS_TEST_TMPDIR/deleted" ]
  AUTO_CLEANUP=1; housekeeping_run 1 >/dev/null; [ ! -e "$BATS_TEST_TMPDIR/deleted" ]
  housekeeping_run 0 >/dev/null; [ -e "$BATS_TEST_TMPDIR/deleted" ]
}

@test "housekeeping trims an oversized log to its tail and leaves other files alone" {
  mkdir -p "$TS_LOG_DIR"; LOG_KEEP_BYTES=1000
  head -c 5000 /dev/zero | tr '\0' a >"$TS_LOG_DIR/runner.log.1"; echo END >>"$TS_LOG_DIR/runner.log.1"
  echo keep >"$TS_LOG_DIR/notes.txt"; head -c 5000 /dev/zero >"$TS_LOG_DIR/data.bin"
  housekeeping_logs >/dev/null
  [ "$(wc -c <"$TS_LOG_DIR/runner.log.1" | tr -d ' ')" -le 1000 ]
  tail -n1 "$TS_LOG_DIR/runner.log.1" | grep -q END
  [ "$(wc -c <"$TS_LOG_DIR/data.bin" | tr -d ' ')" = 5000 ]
}

@test "the low-disk warning fires under the level, once, and clears when space returns" {
  mkdir -p "$TS_STATE_DIR"; MIN_FREE_DISK_GB=20; NOTIFY_URL="https://example.invalid/hook"
  notify() { echo "$1" >>"$BATS_TEST_TMPDIR/alerts"; }
  TRACKSTAR_FREE_DISK_GB=5 housekeeping_disk_watch >/dev/null
  TRACKSTAR_FREE_DISK_GB=5 housekeeping_disk_watch >/dev/null
  [ "$(wc -l <"$BATS_TEST_TMPDIR/alerts" | tr -d ' ')" = 1 ]
  TRACKSTAR_FREE_DISK_GB=50 housekeeping_disk_watch
  TRACKSTAR_FREE_DISK_GB=5 housekeeping_disk_watch >/dev/null
  [ "$(wc -l <"$BATS_TEST_TMPDIR/alerts" | tr -d ' ')" = 2 ]
  MIN_FREE_DISK_GB=0; TRACKSTAR_FREE_DISK_GB=1 housekeeping_disk_watch; [ "$(wc -l <"$BATS_TEST_TMPDIR/alerts" | tr -d ' ')" = 2 ]
}
