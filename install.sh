#!/usr/bin/env bash
# Usage: bash install.sh [--prefix PATH] [--system] [--uninstall]
set -e

resolve_source() {
  local source=${BASH_SOURCE[0]} dir link
  while [ -h "$source" ]; do
    dir=$(cd -P "$(dirname "$source")" >/dev/null 2>&1 && pwd)
    link=$(readlink "$source")
    case $link in /*) source=$link ;; *) source=$dir/$link ;; esac
  done
  cd -P "$(dirname "$source")" >/dev/null 2>&1 && pwd
}

SRC=$(resolve_source)
PLATFORM=$(uname -s 2>/dev/null || printf unknown)
PREFIX="$HOME/.local"
SUDO=""
UNINSTALL=0

usage() {
  printf 'Usage: bash install.sh [--prefix PATH] [--system] [--uninstall]\n'
}

while [ "$#" -gt 0 ]; do
  case $1 in
    --prefix)
      [ "$#" -ge 2 ] || { usage >&2; exit 2; }
      PREFIX=$2; shift 2 ;;
    --system)
      case $PLATFORM in MINGW*|MSYS*|CYGWIN*) echo 'System-wide installation is not supported in this Windows shell.' >&2; exit 1 ;; esac
      PREFIX=/usr/local
      [ "$(id -u)" = 0 ] || SUDO=sudo
      shift ;;
    --uninstall) UNINSTALL=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

if [[ $PLATFORM == MINGW* || $PLATFORM == MSYS* || $PLATFORM == CYGWIN* ]]; then
  if command -v cygpath >/dev/null 2>&1; then
    PREFIX=$(cygpath -u "$PREFIX" 2>/dev/null || printf '%s' "$PREFIX")
  fi
fi

if [ -z "$PREFIX" ] || [ "$PREFIX" = / ]; then
  echo 'The installation prefix must be a non-empty directory other than /.' >&2
  exit 2
fi
case $PREFIX in
  /*) ;;
  *) PREFIX="$PWD/$PREFIX" ;;
esac

APP="$PREFIX/share/atelier"
BIN="$PREFIX/bin/atelier"

run_privileged() {
  if [ -n "$SUDO" ]; then "$SUDO" "$@"; else "$@"; fi
}

shell_quote() {
  local value=$1
  value=${value//\'/\'\\\'\'}
  printf "'%s'" "$value"
}

remove_path_entry() {
  local file=$1 temporary
  [ -f "$file" ] || return 0
  temporary="$file.atelier.$$.tmp"
  awk '! /# atelier-path$/' "$file" > "$temporary" && cat "$temporary" > "$file"
  local status=$?
  [ -e "$temporary" ] && rm -f "$temporary"
  return "$status"
}

if [ "$UNINSTALL" -eq 1 ]; then
  run_privileged rm -rf "$APP" "$BIN"
  for rc in "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.bash_login" "${ZDOTDIR:-$HOME}/.zshrc" "${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish"; do
    remove_path_entry "$rc"
  done
  echo 'Atelier was removed. Your presets and configuration remain untouched.'
  exit 0
fi

if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo 'Bash 4 or newer is required.' >&2
  exit 1
fi

[ -d "$SRC/bin" ] && [ -d "$SRC/lib" ] && [ -d "$SRC/presets" ] || {
  echo 'The source directory is incomplete.' >&2; exit 1;
}

run_privileged mkdir -p "$APP" "$PREFIX/bin"
run_privileged rm -rf "$APP/bin" "$APP/lib" "$APP/presets"
run_privileged cp -R "$SRC/bin" "$SRC/lib" "$SRC/presets" "$APP/"
run_privileged chmod +x "$APP/bin/atelier"

# Build the launcher in a user-writable temporary directory. This also
# supports system installs where PREFIX/bin is not writable without sudo.
launcher_tmp=$(mktemp "${TMPDIR:-/tmp}/atelier-launcher.XXXXXX") || {
  echo 'Unable to create a temporary launcher file.' >&2
  exit 1
}
cleanup_launcher() {
  [ -n "${launcher_tmp:-}" ] && rm -f -- "$launcher_tmp"
}
trap cleanup_launcher EXIT
trap 'exit 1' HUP INT TERM
printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$APP/bin/atelier" > "$launcher_tmp"
run_privileged install -m 755 "$launcher_tmp" "$BIN"
rm -f -- "$launcher_tmp"
launcher_tmp=''
trap - EXIT HUP INT TERM

case $(basename "${SHELL:-bash}") in
  fish)
    rc="${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish"
    line="set -gx PATH $(shell_quote "$PREFIX/bin") \$PATH # atelier-path" ;;
  zsh)
    rc="${ZDOTDIR:-$HOME}/.zshrc"
    line="export PATH=$(shell_quote "$PREFIX/bin"):\$PATH # atelier-path" ;;
  *)
    if [[ $PLATFORM == Darwin* ]]; then
      if [ -f "$HOME/.bash_profile" ] || [ ! -f "$HOME/.bash_login" ]; then rc="$HOME/.bash_profile"
      else rc="$HOME/.bash_login"; fi
    else rc="$HOME/.bashrc"; fi
    line="export PATH=$(shell_quote "$PREFIX/bin"):\$PATH # atelier-path" ;;
esac

if [[ ":${PATH:-}:" != *":$PREFIX/bin:"* ]]; then
  mkdir -p "$(dirname "$rc")"
  grep -Fqx -- "$line" "$rc" 2>/dev/null || printf '\n%s\n' "$line" >> "$rc"
  printf 'Added %s to PATH in %s. Open a new terminal.\n' "$PREFIX/bin" "$rc"
fi

printf 'Installed Atelier. Run: atelier\n'
