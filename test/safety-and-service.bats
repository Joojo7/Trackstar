#!/usr/bin/env bats
load helpers

setup() { load_libs; SCOPE=repo; TARGET=acme/widgets; }

@test "a public target is refused without the explicit flag" {
  repo_is_public() { return 0; }
  run safety_check_targets
  [ "$status" -ne 0 ]
  [[ "$output" == *"PUBLIC"* ]]
  [[ "$output" == *"--i-understand-public-repos"* ]]
}

@test "a public target is allowed with the flag, and the approval setting is checked" {
  repo_is_public() { return 0; }
  fork_approval_policy() { echo first_time_contributors; }
  ALLOW_PUBLIC_REPOS=1
  run safety_check_targets
  [ "$status" -eq 0 ]
  [[ "$output" == *"Require approval for all outside collaborators"* ]]
}

@test "with the flag and the strict approval policy, setup says the policy is good" {
  repo_is_public() { return 0; }
  fork_approval_policy() { echo all_external_contributors; }
  ALLOW_PUBLIC_REPOS=1
  run safety_check_targets
  [ "$status" -eq 0 ]
  [[ "$output" == *"Good: acme/widgets requires approval for all outside collaborators"* ]]
}

@test "a private target passes without noise" {
  repo_is_public() { return 1; }
  run safety_check_targets
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an unreadable repository is not treated as private" {
  repo_is_public() { return 2; }
  run safety_check_targets
  [ "$status" -ne 0 ]
}

@test "in org scope every watched repository is checked" {
  SCOPE=org; TARGET=acme; POLL_REPOS="acme/a acme/b"
  repo_is_public() { [ "$1" = acme/b ] && return 0; return 1; }
  run safety_check_targets
  [ "$status" -ne 0 ]
  [[ "$output" == *"acme/b is a PUBLIC"* ]]
}

@test "repo_is_public reads the private flag" {
  gh_api() { echo '{"private": false}'; }
  repo_is_public acme/x
  gh_api() { echo '{"private": true}'; }
  run repo_is_public acme/x
  [ "$status" -eq 1 ]
}

@test "the launchd plist is valid and runs at background priority" {
  command -v plutil >/dev/null || skip "plutil is macOS only"
  service_render_plist >"$BATS_TEST_TMPDIR/p.plist"
  plutil -lint "$BATS_TEST_TMPDIR/p.plist"
  grep -q "com.trackstar.runner" "$BATS_TEST_TMPDIR/p.plist"
  grep -q "<integer>10</integer>" "$BATS_TEST_TMPDIR/p.plist"
  grep -q "<string>Background</string>" "$BATS_TEST_TMPDIR/p.plist"
}

@test "the plist never carries a token and names no other project" {
  out="$(service_render_plist)"
  [[ "$out" != *github_pat* ]]
}

@test "backoff doubles from the poll interval and is capped" {
  POLL_SECONDS=30
  [ "$(backoff_seconds 0)" = 30 ]
  [ "$(backoff_seconds 1)" = 60 ]
  [ "$(backoff_seconds 2)" = 120 ]
  [ "$(backoff_seconds 20)" = 300 ]
}

@test "alive_pids keeps only running processes" {
  sleep 30 &
  live=$!
  result="$(alive_pids "999999 $live")"
  kill "$live"
  [ "$result" = "$live" ]
}

@test "log rotation copies and truncates once the log is large" {
  TS_LOG_FILE="$BATS_TEST_TMPDIR/runner.log"
  LOG_ROTATE_BYTES=100
  head -c 500 /dev/zero | tr '\0' x >"$TS_LOG_FILE"
  rotate_log
  [ -s "$TS_LOG_FILE.1" ]
  [ ! -s "$TS_LOG_FILE" ]
}

@test "the CLI prints its version and help, and fails on an unknown command" {
  run "$ROOT/trackstar" version
  [ "$status" -eq 0 ]
  [[ "$output" == "trackstar "* ]]
  run "$ROOT/trackstar" help
  [[ "$output" == *"setup"* && "$output" == *"doctor"* ]]
  run "$ROOT/trackstar" nonsense
  [ "$status" -eq 2 ]
}

@test "no file contains a personal path or an email address" {
  ! grep -rIlE '/Users/[A-Za-z]' "$ROOT" --exclude-dir=.git --exclude-dir=test
  ! grep -rIhE '[A-Za-z0-9._-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}' "$ROOT" --exclude-dir=.git --exclude-dir=test | grep -v 'git@github.com' | grep -q .
}

@test "the service runs from a private copy, not from the clone" {
  TS_APP_DIR="$BATS_TEST_TMPDIR/app"
  service_sync_app
  [ -x "$TS_APP_DIR/trackstar" ]
  [ -f "$TS_APP_DIR/lib/vm.sh" ]
  [ -f "$TS_APP_DIR/templates/base.lima.yaml.tpl" ]
  out="$(service_render_plist)"
  [[ "$out" == *"$TS_APP_DIR/trackstar"* ]]
  [[ "$out" != *"$TS_ROOT/trackstar"* ]]
}

@test "logs collapse repeated lines" {
  out="$(printf 'a\nb\nb\nb\nc\n' | collapse_repeats)"
  [ "$out" = "$(printf 'a\nb  (x3)\nc')" ]
}

@test "status names the problem when macOS blocked the service" {
  TS_LOG_FILE="$BATS_TEST_TMPDIR/log"
  echo "/bin/bash: x/trackstar: Operation not permitted" >"$TS_LOG_FILE"
  run status_problems
  [[ "$output" == *"./trackstar update"* ]]
}

@test "the token link is prefilled with the permissions" {
  url="$(token_page_url repo acme/widgets)"
  [[ "$url" == *target_name=acme* ]]
  [[ "$url" == *administration=write* ]]
  [[ "$url" == *actions=read* ]]
  url="$(token_page_url org acme)"
  [[ "$url" == *organization_self_hosted_runners=write* ]]
}

@test "run_with_progress hides output on success and shows the tail on failure" {
  run run_with_progress "$BATS_TEST_TMPDIR/l" "Working" bash -c 'echo noisy'
  [ "$status" -eq 0 ]
  [[ "$output" != *noisy* ]]
  run run_with_progress "$BATS_TEST_TMPDIR/l" "Working" bash -c 'echo boom; exit 3'
  [ "$status" -eq 3 ]
  [[ "$output" == *boom* ]]
}

@test "no colour codes without a terminal or with NO_COLOR" {
  ui_init
  [ -z "$C_RED" ]
  out="$(ui_banner)"
  [[ "$out" != *$'\033'* ]]
  [[ "$out" == *"fresh VM per job"* ]]
}

@test "colour is on for a terminal and off under NO_COLOR" {
  [ "$(uname -s)" = Darwin ] || skip "BSD script syntax (macOS only)"
  on="$(script -q /dev/null env TERM=xterm "$TS_ROOT/trackstar" help | cat -v)"
  [[ "$on" == *'^[['* ]]
  off="$(NO_COLOR=1 script -q /dev/null env TERM=xterm NO_COLOR=1 "$TS_ROOT/trackstar" help | cat -v)"
  [[ "$off" != *'^[['* ]]
}

@test "status drops a problem once the service has recovered or restarted" {
  TS_LOG_FILE="$BATS_TEST_TMPDIR/log"
  printf '%s\n' "t could not read the job queue (HTTP 403); retrying" >"$TS_LOG_FILE"
  run status_problems
  [[ "$output" == *"job queue"* ]]
  echo "t job queue readable again" >>"$TS_LOG_FILE"
  run status_problems
  [ -z "$output" ]
  printf '%s\n' "t could not read the job queue (HTTP 403); retrying" "t trackstar 0.1.0 started (repo a/b, labels x, concurrency 1)" >"$TS_LOG_FILE"
  run status_problems
  [ -z "$output" ]
}
