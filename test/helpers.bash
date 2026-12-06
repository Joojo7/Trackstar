# Shared setup for the bats tests: loads the libraries against a throwaway home.

ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

load_libs() {
  export TRACKSTAR_CONFIG_DIR="$BATS_TEST_TMPDIR/config"
  export TRACKSTAR_STATE_DIR="$BATS_TEST_TMPDIR/state"
  export TRACKSTAR_LOG_DIR="$BATS_TEST_TMPDIR/logs"
  export TS_ROOT="$ROOT"
  local lib
  for lib in common ui host notify config github guard safety vm install-lima service supervisor housekeeping doctor commands settings; do
    # shellcheck source=/dev/null
    . "$ROOT/lib/$lib.sh"
  done
  ui_init
  config_defaults
}

# Puts a fake executable named $1 in front of PATH; its body is $2.
stub_cmd() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/bash\n%s\n' "$2" >"$BATS_TEST_TMPDIR/bin/$1"
  chmod +x "$BATS_TEST_TMPDIR/bin/$1"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  hash -r
}
