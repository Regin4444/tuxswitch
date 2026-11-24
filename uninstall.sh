#!/bin/sh
# Uninstaller for TuxSwitch.
#
#   ./uninstall.sh              remove the program and the engine service,
#                               keep your config and presets
#   ./uninstall.sh --purge      remove the config, settings and presets too
#   ./uninstall.sh --prefix DIR if you installed somewhere non-default
#   ./uninstall.sh --config-dir D  ditto for the config
#
# Where things went is read back from the installed launcher, so normally
# neither option is needed.
#
# After an `install.sh --here`, this removes the service, launchers and menu
# entry but never the folder you are running from — delete that yourself.

set -eu

# Reopen in a terminal when launched from a file manager — see install.sh.
SELF="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/$(basename -- "$0")"
if [ -z "${AUTOSWITCH_IN_TERMINAL:-}" ] && [ ! -t 1 ] \
   && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
  AUTOSWITCH_IN_TERMINAL=1
  export AUTOSWITCH_IN_TERMINAL
  for term in ${TERMINAL:-} konsole gnome-terminal ptyxis xfce4-terminal \
              mate-terminal tilix alacritty kitty foot x-terminal-emulator xterm; do
    command -v "$term" >/dev/null 2>&1 || continue
    case "$term" in
      gnome-terminal|ptyxis|tilix) exec "$term" -- /bin/sh "$SELF" "$@" ;;
      kitty|foot)                  exec "$term" /bin/sh "$SELF" "$@" ;;
      *)                           exec "$term" -e /bin/sh "$SELF" "$@" ;;
    esac
  done
fi
if [ -n "${AUTOSWITCH_IN_TERMINAL:-}" ]; then
  trap 'printf "\nPress Enter to close this window… "; read -r _ 2>/dev/null </dev/tty || true' EXIT
fi

APP_NAME="tuxswitch"
LEGACY_NAME="input-remapper-autoswitch"   # the name before TuxSwitch
XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}

BIN_DIR="$HOME/.local/bin"
PURGE=0

# Work out where it actually went by reading the wrapper the installer wrote —
# it holds both paths, so this is right whether the install was in place, into
# the XDG directories, or somewhere custom.
PREFIX=""
CONFIG_DIR=""
for w in "$BIN_DIR/$APP_NAME" "$BIN_DIR/$LEGACY_NAME"; do
  [ -r "$w" ] || continue
  PREFIX=$(sed -n 's|^exec "\(.*\)/auto-switch.sh".*|\1|p' "$w" | head -1)
  CONFIG_DIR=$(sed -n 's|.*--config "\(.*\)/config.txt".*|\1|p' "$w" | head -1)
  break
done
# Fall back to this folder, matching install.sh's default.
SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
[ -n "$PREFIX" ] || PREFIX="$SELF_DIR"
[ -n "$CONFIG_DIR" ] || CONFIG_DIR="$SELF_DIR"

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2 ;;
    --prefix=*) PREFIX="${1#*=}"; shift ;;
    --config-dir) CONFIG_DIR="$2"; shift 2 ;;
    --config-dir=*) CONFIG_DIR="${1#*=}"; shift ;;
    --purge) PURGE=1; shift ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

ok() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

if have systemctl && systemctl --user show-environment >/dev/null 2>&1; then
  for name in "$APP_NAME" "$LEGACY_NAME"; do
    systemctl --user disable --now "$name.service" >/dev/null 2>&1 || true
    rm -f "$XDG_CONFIG_HOME/systemd/user/$name.service"
  done
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  ok "service stopped and removed"
fi

# The engine: a system service, so this part needs root.
ENGINE_UNIT="/etc/systemd/system/$APP_NAME-engine.service"
ENGINE_LIB="/usr/local/lib/$APP_NAME"
if [ -e "$ENGINE_UNIT" ] || [ -d "$ENGINE_LIB" ] || [ -d "/etc/$APP_NAME" ] \
   || [ -e "/etc/systemd/system/$LEGACY_NAME-engine.service" ] || [ -d "/etc/$LEGACY_NAME" ]; then
  ROOT_PREFIX=""
  if [ "$(id -u)" -ne 0 ]; then
    for c in sudo doas run0 pkexec; do have "$c" && { ROOT_PREFIX="$c"; break; }; done
  fi
  if ${ROOT_PREFIX:+$ROOT_PREFIX }sh -c '
      for name in "$1" "$4"; do
        systemctl disable --now "$name-engine.service" >/dev/null 2>&1 || true
        rm -f "/etc/systemd/system/$name-engine.service"
        rm -rf "/usr/local/lib/$name" "/etc/$name"
      done
      systemctl daemon-reload' sh "$APP_NAME" "$ENGINE_UNIT" "$ENGINE_LIB" "$LEGACY_NAME"; then
    ok "engine service stopped and removed"
  else
    printf '  \033[33m!\033[0m could not remove the engine service — as root, run:\n'
    printf '      systemctl disable --now %s-engine; rm -rf %s %s /etc/%s\n' \
      "$APP_NAME" "$ENGINE_UNIT" "$ENGINE_LIB" "$APP_NAME"
  fi
  if have systemctl && [ "$(systemctl is-enabled input-remapper.service 2>/dev/null)" = masked ]; then
    printf '  \033[33m!\033[0m input-remapper.service is still masked (the installer did that);\n'
    printf '      to use Input Remapper again: sudo systemctl unmask --now input-remapper\n'
  fi
fi

# Catch a non-systemd install that's still running.
[ -x "$PREFIX/auto-switch.sh" ] && "$PREFIX/auto-switch.sh" stop >/dev/null 2>&1 || true

for name in "$APP_NAME" "$LEGACY_NAME"; do
  rm -f "$BIN_DIR/$name" "$BIN_DIR/$name-gui"
  rm -f "$XDG_DATA_HOME/applications/$name.desktop"
  rm -f "$XDG_DATA_HOME/icons/hicolor/scalable/apps/$name.svg"
  rm -f "$XDG_CONFIG_HOME/autostart/$name.desktop"
  rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/$name"
done

# Never delete the directory this script is running from. With an in-place
# install that is the user's own folder, holding the source and quite possibly
# their config; removing it would be a nasty surprise.
if [ "$PREFIX" = "$SELF_DIR" ]; then
  ok "launchers, menu entry and service removed"
  printf '  \033[33m!\033[0m installed in place — %s was left alone; delete it yourself\n' "$PREFIX"
elif [ -d "$PREFIX" ] && [ "$PURGE" -eq 1 ]; then
  rm -rf "$PREFIX"
  ok "program files, launchers and menu entry removed"
elif [ -d "$PREFIX" ]; then
  # Only the program: config.txt, settings.conf and presets/ live in this same
  # folder, and wiping it whole is how a config was once lost.
  for f in auto-switch.sh autoswitch-gui.py remap-engine.py install.sh uninstall.sh \
           config.example.txt README.md LICENSE; do
    rm -f "$PREFIX/$f"
  done
  rm -rf "$PREFIX/icons" "$PREFIX/__pycache__"
  rmdir "$PREFIX" 2>/dev/null || true
  ok "program files, launchers and menu entry removed"
else
  ok "launchers, menu entry and service removed"
fi

if [ "$PURGE" -eq 1 ]; then
  if [ "$CONFIG_DIR" = "$SELF_DIR" ]; then
    rm -f "$CONFIG_DIR/config.txt" "$CONFIG_DIR/config.txt.bak" \
          "$CONFIG_DIR/settings.conf"
    rm -rf "$CONFIG_DIR/presets" "$CONFIG_DIR/layouts"
    ok "config.txt, settings.conf, presets and layouts removed from $CONFIG_DIR"
  else
    rm -rf "$CONFIG_DIR"
    ok "config removed ($CONFIG_DIR)"
  fi
else
  printf '  \033[33m!\033[0m config and presets kept in %s (use --purge to remove)\n' "$CONFIG_DIR"
fi

printf '\nDone. Input Remapper'"'"'s own presets (~/.config/input-remapper-2) were not touched.\n\n'
