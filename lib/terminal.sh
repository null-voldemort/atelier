# Terminal discovery and safe, standalone emulator theme exports.

terminal_config_path() {
  local path ghostty_xdg ghostty_mac ghostty_windows
  case $1 in
    kitty) printf '%s' "$KITTY" ;;
    wezterm)
      if [ "$PLATFORM" = windows ] && [ -n "${USERPROFILE:-}" ]; then printf '%s/.wezterm.lua' "$(shell_path "$USERPROFILE")"
      else printf '%s/.wezterm.lua' "$HOME"; fi ;;
    alacritty)
      if [ "$PLATFORM" = windows ] && [ -n "${APPDATA:-}" ]; then printf '%s/alacritty/alacritty.toml' "$(shell_path "$APPDATA")"
      else printf '%s/alacritty/alacritty.toml' "$TERMINAL_CONFIG_HOME"; fi ;;
    ghostty)
      ghostty_xdg="$TERMINAL_CONFIG_HOME/ghostty"
      for path in "$ghostty_xdg/config.ghostty" "$ghostty_xdg/config"; do
        [ ! -f "$path" ] || { printf '%s' "$path"; return; }
      done
      if [ "$PLATFORM" = macos ]; then
        ghostty_mac="$HOME/Library/Application Support/com.mitchellh.ghostty"
        for path in "$ghostty_mac/config.ghostty" "$ghostty_mac/config"; do
          [ ! -f "$path" ] || { printf '%s' "$path"; return; }
        done
        if [ -z "${XDG_CONFIG_HOME:-}" ]; then printf '%s/config.ghostty' "$ghostty_mac"
        else printf '%s/config.ghostty' "$ghostty_xdg"; fi
      elif [ "$PLATFORM" = windows ] && [ -n "${LOCALAPPDATA:-}" ] && [ -z "${XDG_CONFIG_HOME:-}" ]; then
        ghostty_windows="$(shell_path "$LOCALAPPDATA")/ghostty"
        printf '%s/config.ghostty' "$ghostty_windows"
      else
        printf '%s/config.ghostty' "$ghostty_xdg"
      fi ;;
    foot) printf '%s/foot/foot.ini' "$TERMINAL_CONFIG_HOME" ;;
    contour) printf '%s' "$CONTOUR" ;;
    windows-terminal)
      if [ -n "${LOCALAPPDATA:-}" ]; then
        local appdata
        appdata=$(shell_path "$LOCALAPPDATA")
        if [ -f "$appdata/Microsoft/Windows Terminal/settings.json" ]; then
          printf '%s' "$appdata/Microsoft/Windows Terminal/settings.json"
        else
          printf '%s' "$appdata/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json"
        fi
      else printf 'unknown'; fi ;;
    *) printf 'unknown' ;;
  esac
}

terminal_adapter_supported() {
  case $1 in kitty|wezterm|alacritty|foot|contour|windows-terminal|ghostty) return 0 ;; *) return 1 ;; esac
}

terminal_detect() {
  local detected=$TERMNAME path
  [ -n "$detected" ] || detected=unknown
  printf 'Platform:  %s\nShell:     %s\nTerminal:  %s\n' "$PLATFORM" "$SH" "$detected"
  if terminal_adapter_supported "$detected"; then
    path=$(terminal_config_path "$detected")
    printf 'Adapter:   available\nConfig:    %s\n' "$path"
    [ -f "$path" ] && printf 'Status:    configuration found\n' || printf 'Status:    configuration not found (export-only mode)\n'
  else
    printf 'Adapter:   OSC/ANSI live theme support where the emulator permits it\n'
    printf 'Status:    no dedicated configuration adapter\n'
  fi
}

terminal_list() {
  printf '%-19s %-23s %s\n' 'ADAPTER' 'CONFIGURATION' 'EXPORT FORMAT'
  printf '%-19s %-23s %s\n' kitty 'kitty.conf' 'Kitty color directives'
  printf '%-19s %-23s %s\n' wezterm '.wezterm.lua' 'WezTerm Lua configuration'
  printf '%-19s %-23s %s\n' alacritty 'alacritty.toml' 'Alacritty TOML colors'
  printf '%-19s %-23s %s\n' foot 'foot.ini' 'Foot INI color section'
  printf '%-19s %-23s %s\n' contour 'contour.yml' 'Contour YAML color schemes'
  printf '%-19s %-23s %s\n' windows-terminal 'settings.json' 'Windows Terminal scheme object'
  printf '%-19s %-23s %s\n' ghostty 'config.ghostty' 'Ghostty key/value configuration'
}

terminal_export() {
  local id=${1:-} adapter=${2:-} destination=${3:-} preset name bg fg cursor palette
  local parent temp i=0
  local -a colors=() key=()
  preset=$(preset_file "$id") || { die "unknown preset: $id"; return 1; }
  validate "$preset" >/dev/null || { die "preset '$id' is invalid"; return 1; }
  terminal_adapter_supported "$adapter" || { die "unsupported terminal adapter: $adapter"; return 1; }
  [ -n "$destination" ] || { die 'usage: atelier terminal export <preset> <adapter> <file>'; return 1; }
  [ ! -e "$destination" ] || { die "destination already exists: $destination"; return 1; }
  parent=$(dirname "$destination")
  [ -d "$parent" ] || { die "destination directory does not exist: $parent"; return 1; }
  name="Atelier $id"; bg=$(read_key "$preset" background); fg=$(read_key "$preset" foreground)
  cursor=$(read_key "$preset" cursor_color); read -ra colors <<< "$(read_key "$preset" palette)"
  temp=$(mktemp "$parent/.atelier-theme.XXXXXX") || return 1

  case $adapter in
    kitty)
      {
        printf '# Atelier theme: %s\nforeground %s\nbackground %s\ncursor %s\n' "$name" "$fg" "$bg" "$cursor"
        printf 'selection_foreground %s\nselection_background %s\n' "$bg" "${colors[8]}"
        for i in {0..7}; do printf 'color%d %s\n' "$i" "${colors[$i]}"; done
        for i in {8..15}; do printf 'color%d %s\n' "$i" "${colors[$i]}"; done
      } > "$temp" ;;
    wezterm)
      {
        printf 'local config = {}\nconfig.color_schemes = config.color_schemes or {}\n'
        printf 'config.color_schemes["Atelier %s"] = {\n  foreground = "%s",\n  background = "%s",\n  cursor_bg = "%s",\n  ansi = {\n' "$id" "$fg" "$bg" "$cursor"
        for i in {0..7}; do printf '    "%s"%s\n' "${colors[$i]}" "$([[ $i -lt 7 ]] && printf ',' )"; done
        printf '  },\n  brights = {\n'
        for i in {8..15}; do printf '    "%s"%s\n' "${colors[$i]}" "$([[ $i -lt 15 ]] && printf ',' )"; done
        printf '  },\n}\nconfig.color_scheme = "Atelier %s"\nreturn config\n' "$id"
      } > "$temp" ;;
    alacritty)
      {
        printf '[colors.primary]\nbackground = "%s"\nforeground = "%s"\n' "$bg" "$fg"
        printf '\n[colors.cursor]\ntext = "%s"\ncursor = "%s"\n' "$bg" "$cursor"
        printf '\n[colors.normal]\n'
        for i in {0..7}; do key=(black red green yellow blue magenta cyan white); printf '%s = "%s"\n' "${key[$i]}" "${colors[$i]}"; done
        printf '\n[colors.bright]\n'
        for i in {8..15}; do key=(black red green yellow blue magenta cyan white); printf '%s = "%s"\n' "${key[$((i-8))]}" "${colors[$i]}"; done
      } > "$temp" ;;
    foot)
      {
        printf '[colors]\nbackground=%s\nforeground=%s\ncursor=%s %s\n' "${bg#\#}" "${fg#\#}" "${cursor#\#}" "${bg#\#}"
        key=(regular0 regular1 regular2 regular3 regular4 regular5 regular6 regular7)
        for i in {0..7}; do printf '%s=%s\n' "${key[$i]}" "${colors[$i]#\#}"; done
        key=(bright0 bright1 bright2 bright3 bright4 bright5 bright6 bright7)
        for i in {8..15}; do printf '%s=%s\n' "${key[$((i-8))]}" "${colors[$i]#\#}"; done
      } > "$temp" ;;
    ghostty)
      {
        printf '# Atelier theme: %s\nbackground = %s\nforeground = %s\ncursor-color = %s\n' "$name" "$bg" "$fg" "$cursor"
        for i in {0..15}; do printf 'palette = %s=%s\n' "$i" "${colors[$i]}"; done
      } > "$temp" ;;
    contour)
      {
        # Contour requires the base scheme to be named `default`; custom schemes
        # follow it and inherit any values they do not explicitly define.
        printf '# Standalone color_schemes fragment. When merging, add only atelier-%s.\n' "$id"
        printf 'color_schemes:\n  default:\n    default:\n      background: "%s"\n      foreground: "%s"\n    cursor:\n      default: "%s"\n      text: "%s"\n' "$bg" "$fg" "$cursor" "$bg"
        key=(black red green yellow blue magenta cyan white)
        printf '    normal:\n'
        for i in {0..7}; do printf '      %s: "%s"\n' "${key[$i]}" "${colors[$i]}"; done
        printf '    bright:\n'
        for i in {8..15}; do printf '      %s: "%s"\n' "${key[$((i-8))]}" "${colors[$i]}"; done
        printf '  atelier-%s:\n    default:\n      background: "%s"\n      foreground: "%s"\n    cursor:\n      default: "%s"\n      text: "%s"\n' "$id" "$bg" "$fg" "$cursor" "$bg"
        printf '    normal:\n'
        for i in {0..7}; do printf '      %s: "%s"\n' "${key[$i]}" "${colors[$i]}"; done
        printf '    bright:\n'
        for i in {8..15}; do printf '      %s: "%s"\n' "${key[$((i-8))]}" "${colors[$i]}"; done
      } > "$temp" ;;
    windows-terminal)
      {
        printf '{\n  "name": "%s",\n  "foreground": "%s",\n  "background": "%s",\n  "cursorColor": "%s",\n' "$name" "$fg" "$bg" "$cursor"
        key=(black red green yellow blue purple cyan white)
        for i in {0..7}; do printf '  "%s": "%s",\n' "${key[$i]}" "${colors[$i]}"; done
        key=(brightBlack brightRed brightGreen brightYellow brightBlue brightPurple brightCyan brightWhite)
        for i in {8..15}; do
          if (( i == 15 )); then printf '  "%s": "%s"\n' "${key[$((i-8))]}" "${colors[$i]}"
          else printf '  "%s": "%s",\n' "${key[$((i-8))]}" "${colors[$i]}"; fi
        done
        printf '}\n'
      } > "$temp" ;;
  esac

  if atomic_publish_new "$temp" "$destination"; then
    printf 'Exported %s theme for %s: %s\n' "$id" "$adapter" "$destination"
  else
    rm -f "$temp"; die "could not create destination (it may already exist): $destination"; return 1
  fi
  rm -f "$temp"
}

terminal_command() {
  local action=${1:-}; shift || true
  case $action in
    detect) terminal_detect ;;
    list|adapters) terminal_list ;;
    export) terminal_export "${1:-}" "${2:-}" "${3:-}" ;;
    *) die 'usage: atelier terminal detect|list|export <preset> <adapter> <file>' ;;
  esac
}
