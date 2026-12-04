# shellcheck shell=bash
# Terminal look: colour and the banner. Colour only appears on a real terminal, and never
# when NO_COLOR is set, so logs, pipes and CI stay plain.

ui_init() {
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
    C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
    C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
    C_BLUE=$'\033[34m'; C_CYAN=$'\033[36m'; C_ORANGE=$'\033[38;5;208m'
  else
    C_RESET=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""; C_CYAN=""; C_ORANGE=""
  fi
}

ui_banner() {
  printf '%s' "$C_ORANGE$C_BOLD"
  cat <<'ART'
  _____ ____      _    ____ _  ______ _____  _    ____
 |_   _|  _ \    / \  / ___| |/ / ___|_   _|/ \  |  _ \
   | | | |_) |  / _ \| |   | ' /\___ \ | | / _ \ | |_) |
   | | |  _ <  / ___ \ |___| . \ ___) || |/ ___ \|  _ <
   |_| |_| \_\/_/   \_\____|_|\_\____/ |_/_/   \_\_| \_\
ART
  printf '%s' "$C_RESET"
  printf '%s  ~~~~~~~~~~~~~~~~~~~~~~~~~  fresh VM per job  ~~~~~~~~~~~~~~~~~~~~~~~~~%s\n' "$C_DIM" "$C_RESET"
  printf '%s  secure, disposable, self-hosted GitHub Actions runners  v%s%s\n\n' "$C_CYAN" "$TS_VERSION" "$C_RESET"
}

ui_heading() { printf '%s%s%s\n' "$C_BOLD$C_BLUE" "$1" "$C_RESET"; }
ui_ok() { printf '%s✔%s %s\n' "$C_GREEN" "$C_RESET" "$1"; }
ui_step() { printf '%s➜%s %s\n' "$C_ORANGE" "$C_RESET" "$1"; }
