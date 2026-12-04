#!/usr/bin/env bats
load helpers

setup() { load_libs; SCOPE=repo; TARGET=acme/widgets; }

@test "repo scope mints a JIT config at the repository endpoint" {
  [ "$(jit_endpoint)" = "/repos/acme/widgets/actions/runners/generate-jitconfig" ]
}

@test "org scope mints a JIT config at the organisation endpoint" {
  SCOPE=org; TARGET=acme
  [ "$(jit_endpoint)" = "/orgs/acme/actions/runners/generate-jitconfig" ]
}

@test "repo scope watches the one repository; org scope watches POLL_REPOS" {
  [ "$(queue_repos)" = acme/widgets ]
  SCOPE=org; TARGET=acme; POLL_REPOS="acme/a acme/b"
  [ "$(queue_repos | paste -sd, -)" = "acme/a,acme/b" ]
}

@test "jit_body carries the name, group and full label list" {
  TRACKSTAR_ARCH=x86_64
  run jit_body job-1
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r .name)" = job-1 ]
  [ "$(printf '%s' "$output" | jq -r '.labels | join(",")')" = "self-hosted,linux,x64,trackstar" ]
  [ "$(printf '%s' "$output" | jq -r .runner_group_id)" = 1 ]
}

@test "the token reaches curl on stdin, never in argv" {
  export TRACKSTAR_TOKEN_CMD="$BATS_TEST_TMPDIR/tok"
  printf '#!/bin/bash\necho github_pat_SECRET123\n' >"$TRACKSTAR_TOKEN_CMD"; chmod +x "$TRACKSTAR_TOKEN_CMD"
  stub_cmd curl 'printf "%s\n" "$@" >"'"$BATS_TEST_TMPDIR"'/argv"; cat >"'"$BATS_TEST_TMPDIR"'/stdin"; for a in "$@"; do [ "$prev" = -o ] && echo "{}" >"$a"; prev="$a"; done; printf 200'
  run gh_api GET /rate_limit
  [ "$status" -eq 0 ]
  ! grep -q SECRET123 "$BATS_TEST_TMPDIR/argv"
  grep -q SECRET123 "$BATS_TEST_TMPDIR/stdin"
}

@test "a 401 returns status 2 so callers can say the token expired" {
  export TRACKSTAR_TOKEN_CMD="$BATS_TEST_TMPDIR/tok"
  printf '#!/bin/bash\necho tok\n' >"$TRACKSTAR_TOKEN_CMD"; chmod +x "$TRACKSTAR_TOKEN_CMD"
  stub_cmd curl 'cat >/dev/null; printf 401'
  run gh_api GET /user
  [ "$status" -eq 2 ]
}

@test "rate limits and server errors are retried, then give up" {
  export TRACKSTAR_TOKEN_CMD="$BATS_TEST_TMPDIR/tok" TRACKSTAR_RETRY_DELAY=0
  printf '#!/bin/bash\necho tok\n' >"$TRACKSTAR_TOKEN_CMD"; chmod +x "$TRACKSTAR_TOKEN_CMD"
  stub_cmd curl 'cat >/dev/null; echo x >>"'"$BATS_TEST_TMPDIR"'/calls"; printf 503'
  run gh_api GET /user
  [ "$status" -eq 1 ]
  [ "$(wc -l <"$BATS_TEST_TMPDIR/calls" | tr -d ' ')" = 4 ]
}

@test "token_store refuses input that is not a token" {
  KEYCHAIN_SERVICE=x
  run bash -c ". '$ROOT/lib/common.sh'; . '$ROOT/lib/github.sh'; KEYCHAIN_SERVICE=x; echo 'bad token; rm -rf /' | token_store"
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not look like a GitHub token"* ]]
}

@test "queued_job_count counts only queued jobs that carry our label" {
  gh_api() {
    case "$2" in
      *"status=queued"*) echo '{"workflow_runs":[{"id":1},{"id":2}]}' ;;
      */runs/1/jobs) echo '{"jobs":[{"status":"queued","labels":["self-hosted","trackstar"]},{"status":"queued","labels":["ubuntu-latest"]}]}' ;;
      */runs/2/jobs) echo '{"jobs":[{"status":"in_progress","labels":["trackstar"]},{"status":"queued","labels":["trackstar"]}]}' ;;
    esac
  }
  [ "$(queued_job_count)" = 2 ]
}
