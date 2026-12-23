umask 077

# Runtime paths, platform detection and shared helpers.

platform_name() {
  local system
  system=$(uname -s 2>/dev/null || printf unknown)
  case $system in
    Linux*) printf linux ;;
    Darwin*) printf macos ;;
    MINGW*|MSYS*|CYGWIN*) printf windows ;;
    *) printf unknown ;;
  esac
}

PLATFORM=$(platform_name)

shell_path() {
  local value=$1
  if [ "$PLATFORM" = windows ] && command -v cygpath >/dev/null 2>&1; then
    cygpath -u "$value" 2>/dev/null || printf '%s' "$value"
  else
    printf '%s' "$value"
  fi
}

config_root() {
  local base append=1
  if [ -n "${ATELIER_CONFIG_HOME:-}" ]; then
    base=$ATELIER_CONFIG_HOME
    append=0
  else
    case $PLATFORM in
      windows)
        if [ -n "${XDG_CONFIG_HOME:-}" ]; then base=$XDG_CONFIG_HOME
        elif [ -n "${APPDATA:-}" ]; then base=$APPDATA
        else base="$HOME/.config"; fi ;;
      macos)
        if [ -n "${XDG_CONFIG_HOME:-}" ]; then base=$XDG_CONFIG_HOME
        else base="$HOME/Library/Application Support"; fi ;;
      *)
        if [ -n "${XDG_CONFIG_HOME:-}" ]; then base=$XDG_CONFIG_HOME
        else base="$HOME/.config"; fi ;;
    esac
  fi
  if [ "$PLATFORM" = windows ] && command -v cygpath >/dev/null 2>&1; then
    case $base in *\\*|[A-Za-z]:*) base=$(cygpath -u "$base" 2>/dev/null || printf '%s' "$base") ;; esac
  fi
  case $base in /) ;; *) base=${base%/} ;; esac
  if (( append )); then printf '%s/atelier' "$base"; else printf '%s' "$base"; fi
}

CONF=$(config_root)

terminal_config_home() {
  local base=${XDG_CONFIG_HOME:-}
  if [ -z "$base" ]; then
    if [ "$PLATFORM" = windows ] && [ -n "${APPDATA:-}" ]; then base=$APPDATA
    else base="$HOME/.config"; fi
  fi
  if [ "$PLATFORM" = windows ] && command -v cygpath >/dev/null 2>&1; then
    case $base in *\\*|[A-Za-z]:*) base=$(cygpath -u "$base" 2>/dev/null || printf '%s' "$base") ;; esac
  fi
  case $base in /) ;; *) base=${base%/} ;; esac
  printf '%s' "$base"
}

TERMINAL_CONFIG_HOME=$(terminal_config_home)
STATE="$CONF/state"
USER_PRESETS="$CONF/presets"
OVERRIDES="$CONF/overrides"
PROFILES="$CONF/profiles"
HISTORY="$CONF/history"
PLUGINS="$CONF/plugins"
PLUGIN_ENABLED="$STATE/plugins.enabled"
SNAPSHOTS="$CONF/snapshots"
if [ "$PLATFORM" = windows ] && [ -n "${LOCALAPPDATA:-}" ]; then
  CONTOUR_DEFAULT="$(shell_path "$LOCALAPPDATA")/contour/contour.yml"
else
  CONTOUR_DEFAULT="$TERMINAL_CONFIG_HOME/contour/contour.yml"
fi
CONTOUR="${ATELIER_CONTOUR_CONFIG:-$CONTOUR_DEFAULT}"
KITTY_DIR="${KITTY_CONFIG_DIRECTORY:-$TERMINAL_CONFIG_HOME/kitty}"
if [ "$PLATFORM" = windows ] && command -v cygpath >/dev/null 2>&1; then
  case $KITTY_DIR in *\\*|[A-Za-z]:*) KITTY_DIR=$(cygpath -u "$KITTY_DIR" 2>/dev/null || printf '%s' "$KITTY_DIR") ;; esac
fi
KITTY="${ATELIER_KITTY_CONFIG:-$KITTY_DIR/kitty.conf}"

mkdir -p "$STATE" "$USER_PRESETS" "$OVERRIDES" "$PROFILES" "$HISTORY" "$PLUGINS" "$SNAPSHOTS" || {
  printf 'atelier: cannot create configuration directory: %s\n' "$CONF" >&2
  return 1
}

die() { printf 'atelier: %s\n' "$*" >&2; return 1; }

shell_name() {
  local candidate
  candidate=${ATELIER_SHELL:-}
  if [ -n "$candidate" ]; then
    candidate=${candidate##*/}
    case $candidate in bash|zsh|fish) printf '%s' "$candidate"; return ;; esac
  fi
  candidate=$(ps -p "$PPID" -o comm= 2>/dev/null | tr -d '[:space:]')
  candidate=${candidate##*/}
  case $candidate in
    bash|zsh|fish) printf '%s' "$candidate"; return ;;
  esac
  candidate=${SHELL:-bash}; candidate=${candidate##*/}
  case $candidate in bash|zsh|fish) printf '%s' "$candidate" ;; *) printf bash ;; esac
}

SH=$(shell_name)
case $SH in
  zsh) RC="${ZDOTDIR:-$HOME}/.zshrc" ;;
  fish) RC="${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish" ;;
  *)
    if [ "$PLATFORM" = macos ]; then
      if [ -f "$HOME/.bash_profile" ] || [ ! -f "$HOME/.bash_login" ]; then RC="$HOME/.bash_profile"
      else RC="$HOME/.bash_login"; fi
    else RC="$HOME/.bashrc"; fi ;;
esac

terminal_name() {
  local p=${PPID:-1} command_name depth=0
  case ${TERM_PROGRAM:-} in
    iTerm.app) printf iTerm2; return ;;
    Apple_Terminal) printf Terminal; return ;;
    vscode) printf VSCode; return ;;
    WindowsTerminal|WindowsTerminal.exe) printf windows-terminal; return ;;
    WezTerm|WezTerm.app|wezterm) printf wezterm; return ;;
    Alacritty|alacritty) printf alacritty; return ;;
    kitty) printf kitty; return ;;
    ghostty|Ghostty) printf ghostty; return ;;
  esac
  case ${TERM:-} in xterm-ghostty) printf ghostty; return ;; esac
  [ -n "${WT_SESSION:-}" ] && { printf windows-terminal; return; }
  while [ "${p:-1}" -gt 1 ] 2>/dev/null && [ "$depth" -lt 12 ]; do
    command_name=$(ps -p "$p" -o comm= 2>/dev/null | tr -d '[:space:]')
    command_name=${command_name##*/}
    case $command_name in
      contour|kitty|xfce4-terminal|gnome-terminal|konsole|alacritty|wezterm|foot|ghostty|Terminal)
        printf '%s' "$command_name"; return ;;
      WindowsTerminal.exe) printf windows-terminal; return ;;
    esac
    p=$(ps -p "$p" -o ppid= 2>/dev/null | tr -d '[:space:]')
    [ -n "$p" ] || break
    depth=$((depth + 1))
  done
  printf unknown
}

TERMNAME=${ATELIER_TERMINAL:-$(terminal_name)}

# Quote one path/value for a shell source line.
shell_quote() {
  local value=$1
  value=${value//\'/\'\\\'\'}
  printf "'%s'" "$value"
}

# Publish a prepared file without replacing an existing destination.
atomic_publish_new() {
  local source=$1 destination=$2
  if (set -C; : > "$destination") 2>/dev/null; then
    if mv -f "$source" "$destination"; then return 0; fi
    rm -f "$destination"
  fi
  return 1
}

add_line() {
  local line=$1
  mkdir -p "$(dirname "$RC")" || return 1
  grep -Fqx -- "$line" "$RC" 2>/dev/null || printf '\n%s\n' "$line" >> "$RC"
}

# Remove lines matching an awk expression, without relying on GNU sed -i.
filter_file() {
  local file=$1 expression=$2 temporary
  [ -f "$file" ] || return 0
  temporary="$file.atelier.$$.tmp"
  # Write back into the existing file so symlinks and permissions survive.
  awk "$expression" "$file" > "$temporary" && cat "$temporary" > "$file"
  local status=$?
  [ -e "$temporary" ] && rm -f "$temporary"
  return "$status"
}

# The installer's "# atelier-path" line is left for the uninstaller to remove.
remove_managed_lines() {
  local file=$1
  filter_file "$file" '! /# atelier$/'
}
