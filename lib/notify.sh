# shellcheck shell=bash
# Optional alerts to a chat webhook (NOTIFY_URL). Slack, Discord and Teams all accept {"text": ...}.
# The URL is a secret: it goes to curl on stdin, never in argv or the log.

notify() { # notify MESSAGE
  [ -n "$NOTIFY_URL" ] || return 0
  local body
  body="$(jq -cn --arg t "Trackstar ($TARGET): $1" '{text: $t, content: $t}')"
  printf 'url = "%s"\n' "$NOTIFY_URL" | curl -sS -m 10 -K - -H 'Content-Type: application/json' -d "$body" >/dev/null 2>&1 || true
}

# notify_once KEY MESSAGE: at most one alert per KEY every 24 hours, so a stuck problem does not spam.
notify_once() {
  local dir="$TS_STATE_DIR/notified" file now last
  [ -n "$NOTIFY_URL" ] || return 0
  mkdir -p "$dir"
  file="$dir/$1"
  now="$(date +%s)"
  last="$(cat "$file" 2>/dev/null || echo 0)"
  [ $((now - last)) -ge 86400 ] || return 0
  printf '%s\n' "$now" >"$file"
  notify "$2"
}

# notify_clear KEY: the problem is over; the next occurrence may alert again.
notify_clear() { rm -f "$TS_STATE_DIR/notified/$1"; }

# Whole days until a token expiry such as "2027-01-03 15:10:00 UTC". Prints nothing for "none".
expiry_days_left() {
  local text="$1" expires now
  case "$text" in '' | none) return 0 ;; esac
  expires="$(date -j -u -f '%Y-%m-%d %H:%M:%S UTC' "$text" +%s 2>/dev/null || date -u -d "${text% UTC}" +%s 2>/dev/null)" || return 0
  now="$(date +%s)"
  printf '%s\n' $(((expires - now) / 86400))
}
