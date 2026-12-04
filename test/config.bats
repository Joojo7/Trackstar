#!/usr/bin/env bats
load helpers

setup() { load_libs; }

@test "defaults are repo scope, one job at a time, 120 minute watchdog" {
  [ "$SCOPE" = repo ]
  [ "$CONCURRENCY" = 1 ]
  [ "$MAX_JOB_MINUTES" = 120 ]
  [ "$REBUILD_DAYS" = 7 ]
  [ "$EXTRA_ALLOWED_CIDRS" = "" ]
}

@test "config_load reads KEY=value lines, comments and blank lines" {
  printf '# comment\n\nSCOPE=repo\nTARGET=acme/widgets\nCPUS=2\nLABELS="fast,trackstar"\n' >"$BATS_TEST_TMPDIR/c"
  config_load "$BATS_TEST_TMPDIR/c"
  [ "$TARGET" = acme/widgets ]
  [ "$CPUS" = 2 ]
  [ "$LABELS" = fast,trackstar ]
}

@test "config_load rejects an unknown key" {
  printf 'NOPE=1\n' >"$BATS_TEST_TMPDIR/c"
  run config_load "$BATS_TEST_TMPDIR/c"
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown setting 'NOPE'"* ]]
}

@test "config_load never executes a value" {
  printf 'TARGET=$(touch %s/pwned)\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/c"
  run config_load "$BATS_TEST_TMPDIR/c"
  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
}

@test "config_load rejects a line without =" {
  printf 'SCOPE\n' >"$BATS_TEST_TMPDIR/c"
  run config_load "$BATS_TEST_TMPDIR/c"
  [ "$status" -ne 0 ]
}

@test "config_validate needs a target" {
  run config_validate
  [ "$status" -ne 0 ]
  [[ "$output" == *"TARGET is not set"* ]]
}

@test "config_validate accepts owner/repo for repo scope and rejects a bare name" {
  TARGET=acme/widgets
  run config_validate
  [ "$status" -eq 0 ]
  TARGET=widgets
  run config_validate
  [ "$status" -ne 0 ]
}

@test "config_validate: org scope needs a name and POLL_REPOS" {
  SCOPE=org
  TARGET=acme
  run config_validate
  [ "$status" -ne 0 ]
  POLL_REPOS="acme/one acme/two"
  run config_validate
  [ "$status" -eq 0 ]
  TARGET=acme/one
  run config_validate
  [ "$status" -ne 0 ]
}

@test "config_validate rejects a bad scope, bad numbers and a too-fast poll" {
  TARGET=acme/widgets
  SCOPE=team
  run config_validate
  [ "$status" -ne 0 ]
  SCOPE=repo
  CPUS=lots
  run config_validate
  [ "$status" -ne 0 ]
  CPUS=4
  POLL_SECONDS=1
  run config_validate
  [ "$status" -ne 0 ]
}

@test "config_validate checks extra allowed CIDRs" {
  TARGET=acme/widgets
  EXTRA_ALLOWED_CIDRS="10.1.2.0/24 192.168.1.50/32"
  run config_validate
  [ "$status" -eq 0 ]
  EXTRA_ALLOWED_CIDRS="10.1.2.0/24 evil"
  run config_validate
  [ "$status" -ne 0 ]
}

@test "labels: self-hosted, linux and the architecture are always added" {
  TRACKSTAR_ARCH=x86_64
  LABELS="trackstar"
  [ "$(config_runner_labels)" = "self-hosted,linux,x64,trackstar" ]
  TRACKSTAR_ARCH=arm64
  [ "$(config_runner_labels)" = "self-hosted,linux,arm64,trackstar" ]
}

@test "the marker label is the last custom label" {
  LABELS="fast,trackstar"
  [ "$(config_marker_label)" = trackstar ]
}

@test "config_write then config_load round-trips and is private" {
  TARGET=acme/widgets
  CPUS=8
  config_write "$BATS_TEST_TMPDIR/out"
  config_defaults
  config_load "$BATS_TEST_TMPDIR/out"
  [ "$TARGET" = acme/widgets ]
  [ "$CPUS" = 8 ]
  [ "$(stat -c %a "$BATS_TEST_TMPDIR/out" 2>/dev/null || stat -f %Lp "$BATS_TEST_TMPDIR/out")" = 600 ]
}

@test "normalize_repo accepts owner/repo and GitHub URLs" {
  [ "$(normalize_repo acme/widgets)" = acme/widgets ]
  [ "$(normalize_repo https://github.com/acme/widgets)" = acme/widgets ]
  [ "$(normalize_repo https://github.com/acme/widgets.git)" = acme/widgets ]
  [ "$(normalize_repo git@github.com:acme/widgets.git)" = acme/widgets ]
  [ "$(normalize_repo https://github.com/acme/widgets/actions/runs/1)" = acme/widgets ]
}

@test "normalize_repo rejects a bare name when gh cannot supply the owner" {
  gh() { return 1; }
  run normalize_repo widgets
  [ "$status" -ne 0 ]
}

@test "normalize_repo completes a bare name from the gh login" {
  gh() { echo acme; }
  [ "$(normalize_repo widgets)" = acme/widgets ]
}
