# shellcheck shell=bash
# The launchd agent that keeps the supervisor running.

service_domain() { printf 'gui/%s\n' "$(id -u)"; }

# xml_escape: the few characters that matter inside a plist string.
xml_escape() {
  local s="$1"
  s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"
  printf '%s\n' "$s"
}

# macOS blocks background services from reading ~/Documents, ~/Desktop and ~/Downloads
# ("Operation not permitted"), so the service runs from a private copy of the program.
TS_APP_DIR="${TRACKSTAR_APP_DIR:-$TS_STATE_DIR/app}"

service_sync_app() {
  rm -rf "$TS_APP_DIR"
  mkdir -p "$TS_APP_DIR"
  cp -R "$TS_ROOT/trackstar" "$TS_ROOT/lib" "$TS_ROOT/templates" "$TS_APP_DIR/"
  chmod +x "$TS_APP_DIR/trackstar"
}

service_render_plist() {
  local lima_bin path_value root
  lima_bin="$TS_LIMA_DIR/bin"
  path_value="$lima_bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  root="$TS_APP_DIR"
  cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$TS_SERVICE_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$(xml_escape "$root")/trackstar</string>
    <string>run</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>$(xml_escape "$path_value")</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <!-- Below normal priority: the Mac's own work comes first. -->
  <key>ProcessType</key>
  <string>Background</string>
  <key>Nice</key>
  <integer>10</integer>
  <key>StandardOutPath</key>
  <string>$(xml_escape "$TS_LOG_FILE")</string>
  <key>StandardErrorPath</key>
  <string>$(xml_escape "$TS_LOG_FILE")</string>
</dict>
</plist>
PLIST
}

service_loaded() { launchctl print "$(service_domain)/$TS_SERVICE_LABEL" >/dev/null 2>&1; }

service_install() {
  mkdir -p "$(dirname "$TS_PLIST_PATH")" "$TS_LOG_DIR"
  service_sync_app
  service_render_plist >"$TS_PLIST_PATH"
  plutil -lint "$TS_PLIST_PATH" >/dev/null || die "generated an invalid plist: $TS_PLIST_PATH"
  service_loaded && launchctl bootout "$(service_domain)/$TS_SERVICE_LABEL" 2>/dev/null || true
  launchctl bootstrap "$(service_domain)" "$TS_PLIST_PATH"
}

service_stop() { service_loaded && launchctl bootout "$(service_domain)/$TS_SERVICE_LABEL" 2>/dev/null || true; }

service_remove() {
  service_stop
  rm -f "$TS_PLIST_PATH"
}
