# shellcheck shell=bash
# GitHub API access. The token goes to curl on stdin (a curl config), never in argv.

GH_API="${TRACKSTAR_API_URL:-https://api.github.com}"
GH_API_VERSION="2022-11-28"
GH_LAST_STATUS=""

token_get() {
  if [ -n "${TRACKSTAR_TOKEN_CMD:-}" ]; then # test hook, and the seam for non-macOS secret stores
    "$TRACKSTAR_TOKEN_CMD"
  else
    security find-generic-password -s "$KEYCHAIN_SERVICE" -w 2>/dev/null
  fi
}

token_exists() { token_get >/dev/null 2>&1; }

# Stores a token read on stdin. `security -i` takes commands on stdin, so the
# token never appears in a process list.
token_store() {
  local token
  IFS= read -r token || true
  case "$token" in '' | *[!A-Za-z0-9_]*) die "that does not look like a GitHub token (letters, digits and '_' only)" ;; esac
  printf 'add-generic-password -U -s %s -a trackstar -w %s\n' "$KEYCHAIN_SERVICE" "$token" | security -i >/dev/null 2>&1 \
    || die "could not write the token to the login keychain"
}

token_delete() { security delete-generic-password -s "$KEYCHAIN_SERVICE" >/dev/null 2>&1 || true; }

# curl with the token supplied as a stdin curl config. Extra arguments are not secret.
curl_auth() {
  printf 'header = "Authorization: Bearer %s"\n' "$GH_TOKEN_VALUE" | curl -sS -K - "$@"
}

# gh_api METHOD PATH [JSON_BODY]
# Prints the body. Sets GH_LAST_STATUS. Retries rate limits and 5xx with backoff.
# Returns 0 on 2xx, 2 when the token is rejected or missing (401), 1 otherwise.
gh_api() {
  local method="$1" path="$2" body="${3:-}" attempt=0 delay="${TRACKSTAR_RETRY_DELAY:-2}" out status
  GH_TOKEN_VALUE="$(token_get)" || { GH_LAST_STATUS="000"; return 2; }
  out="$(mktemp)"
  while :; do
    attempt=$((attempt + 1))
    status="$(curl_auth -o "$out" -w '%{http_code}' -X "$method" \
      -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: $GH_API_VERSION" \
      ${body:+-d "$body"} "$GH_API$path" 2>/dev/null)" || status="000"
    GH_LAST_STATUS="$status"
    case "$status" in
      2??) cat "$out"; rm -f "$out"; GH_TOKEN_VALUE=""; return 0 ;;
      401) rm -f "$out"; GH_TOKEN_VALUE=""; return 2 ;;
      403 | 429 | 5?? | 000)
        if [ "$attempt" -lt 4 ]; then sleep "$delay"; delay=$((delay * 2)); continue; fi ;;
    esac
    cat "$out" >&2 2>/dev/null || true
    rm -f "$out"
    GH_TOKEN_VALUE=""
    return 1
  done
}

# Where a JIT runner config is minted, by scope.
jit_endpoint() {
  case "$SCOPE" in
    repo) printf '/repos/%s/actions/runners/generate-jitconfig\n' "$TARGET" ;;
    org) printf '/orgs/%s/actions/runners/generate-jitconfig\n' "$TARGET" ;;
  esac
}

AUTO_REPOS_MAX=40
AUTO_REPOS_TTL=600

# Every active repository of the organisation, as owner/repo lines. Cached for ten minutes.
org_repos_auto() {
  local cache="$TS_STATE_DIR/org-repos" now mtime out
  now="$(date +%s)"
  mtime="$(stat -c %Y "$cache" 2>/dev/null || stat -f %m "$cache" 2>/dev/null || echo 0)"
  if [ -s "$cache" ] && [ $((now - mtime)) -lt "$AUTO_REPOS_TTL" ]; then cat "$cache"; return 0; fi
  out="$(gh_api GET "/orgs/$TARGET/repos?type=all&per_page=100")" || { [ -s "$cache" ] && cat "$cache"; return 0; }
  printf '%s' "$out" | jq -r '.[] | select(.archived | not) | select(.disabled | not) | .full_name' | head -n "$AUTO_REPOS_MAX" >"$cache"
  cat "$cache"
}

# Repositories whose queue is watched, one per line.
queue_repos() {
  case "$SCOPE" in
    repo) printf '%s\n' "$TARGET" ;;
    org)
      if [ "$POLL_REPOS" = auto ]; then org_repos_auto; else printf '%s\n' "$POLL_REPOS" | tr ' ' '\n'; fi ;;
  esac
}

jit_body() {
  local name="$1" labels
  labels="$(config_runner_labels | jq -R 'split(",") | map(select(length > 0))')"
  jq -cn --arg name "$name" --argjson group "$RUNNER_GROUP_ID" --argjson labels "$labels" \
    '{name: $name, runner_group_id: $group, labels: $labels, work_folder: "_work"}'
}

# Prints the encoded JIT config for one single-job runner.
jit_mint() {
  local response
  response="$(gh_api POST "$(jit_endpoint)" "$(jit_body "$1")")" || return $?
  printf '%s' "$response" | jq -r '.encoded_jit_config'
}

# Number of queued jobs that ask for our marker label.
queued_job_count() {
  local repo run_id marker total=0 n runs jobs
  marker="$(config_marker_label)"
  while IFS= read -r repo; do
    [ -n "$repo" ] || continue
    runs="$(gh_api GET "/repos/$repo/actions/runs?status=queued&per_page=20")" || return $?
    for run_id in $(printf '%s' "$runs" | jq -r '.workflow_runs[].id'); do
      jobs="$(gh_api GET "/repos/$repo/actions/runs/$run_id/jobs")" || return $?
      n="$(printf '%s' "$jobs" | jq --arg m "$marker" '[.jobs[] | select(.status == "queued") | select(.labels | index($m))] | length')"
      total=$((total + n))
    done
  done <<<"$(queue_repos)"
  printf '%s\n' "$total"
}

# repo_is_public owner/repo -> 0 public, 1 private, 2 unknown
repo_is_public() {
  local response priv
  response="$(gh_api GET "/repos/$1")" || return 2
  priv="$(printf '%s' "$response" | jq -r '.private')"
  case "$priv" in true) return 1 ;; false) return 0 ;; *) return 2 ;; esac
}

# Token validity and expiry. Prints "OK <expiry|none>", "REJECTED", "MISSING" or "UNREACHABLE".
token_check() {
  local headers expiry
  GH_TOKEN_VALUE="$(token_get)" || { printf 'MISSING\n'; return 1; }
  headers="$(curl_auth -D - -o /dev/null -H "X-GitHub-Api-Version: $GH_API_VERSION" "$GH_API/rate_limit" 2>/dev/null)" \
    || { GH_TOKEN_VALUE=""; printf 'UNREACHABLE\n'; return 1; }
  GH_TOKEN_VALUE=""
  case "$(printf '%s' "$headers" | head -1)" in
    *" 200"*) ;;
    *) printf 'REJECTED\n'; return 1 ;;
  esac
  expiry="$(printf '%s' "$headers" | tr -d '\r' | awk -F': ' 'tolower($1)=="github-authentication-token-expiration"{print $2}')"
  printf 'OK %s\n' "${expiry:-none}"
}
