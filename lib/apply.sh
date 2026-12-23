# Turns the effective settings into terminal codes, prompt, opacity and font
osc() { [ -z "$2" ] || printf '\033]%s;%s\033\\' "$1" "$2"; }

set_opacity() { # empty removes it
  [ "$PLATFORM" = linux ] && command -v xprop >/dev/null 2>&1 && [ -n "${DISPLAY:-}" ] || return 0
  local id; id=$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null | awk '{print $NF}')
  [[ $id =~ ^0x[0-9a-fA-F]+$ ]] || return 0
  if [ -n "${1:-}" ]; then
    xprop -id "$id" -f _NET_WM_WINDOW_OPACITY 32c -set _NET_WM_WINDOW_OPACITY "$(( 0xffffffff * $1 / 100 ))" 2>/dev/null
  else
    xprop -id "$id" -remove _NET_WM_WINDOW_OPACITY 2>/dev/null
  fi
}

reset_codes() { printf '\033]104\033\\\033]110\033\\\033]111\033\\\033]112\033\\\033[0 q'; }

clean_rc() { remove_managed_lines "$RC"; }

# Every startup file any supported shell may have been configured through.
clean_all_rc() {
  local file status=0
  for file in "$RC" "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.bash_login" \
    "${ZDOTDIR:-$HOME}/.zshrc" "${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish"; do
    remove_managed_lines "$file" || status=1
  done
  return "$status"
}

# Startup script: replays the colours and, on X11, the window transparency.
write_apply() {
  local opacity
  opacity=$(get opacity)
  {
    printf '#!/bin/sh\ncat %s 2>/dev/null\n' "$(shell_quote "$STATE/look.esc")"
    if [ "$PLATFORM" = linux ] && [ -n "$opacity" ]; then
      cat <<T
if [ -n "\${DISPLAY:-}" ] && command -v xprop >/dev/null 2>&1; then
  id=\${WINDOWID:-\$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null | awk '{print \$NF}')}
  [ -n "\$id" ] && xprop -id "\$id" -f _NET_WM_WINDOW_OPACITY 32c -set _NET_WM_WINDOW_OPACITY $(( 0xffffffff * opacity / 100 )) >/dev/null 2>&1
fi
true
T
    fi
  } > "$CONF/apply"
  chmod +x "$CONF/apply"
}

render() {
  local c i=0 shape n=0 id
  id=$(active)
  [ -z "$id" ] || effective_preset_validate "$id" || return 1
  {
    reset_codes
    osc 11 "$(get background)"; osc 10 "$(get foreground)"; osc 12 "$(get cursor_color)"
    for c in $(get palette); do printf '\033]4;%d;%s\033\\' $i "$c"; i=$((i+1)); done
    shape=$(get cursor_shape)
    case ${shape%-steady} in block) n=1 ;; underline) n=3 ;; bar) n=5 ;; esac
    (( n )) && { [[ $shape == *-steady ]] && n=$((n+1)); printf '\033[%d q' $n; }
  } > "$STATE/look.esc"
  write_apply
  clean_rc
  add_line "test -t 1 && $(shell_quote "$CONF/apply") # atelier"
  write_prompt
  [ -t 1 ] && { cat "$STATE/look.esc"; set_opacity "$(get opacity)"; }
  set_font "$(get font)" "$(get font_size)"
}

restore() {
  clean_all_rc
  # Only remove Atelier's own appearance state; keep plugin activation.
  rm -f "$STATE/look.esc" "$STATE/active" "$CONF"/prompt.* "$CONF/starship.toml" "$CONF/active" "$CONF/apply"
  [ -f "$CONF/contour.bak" ] && cat "$CONF/contour.bak" > "$CONTOUR" && rm -f "$CONF/contour.bak"
  if [ -f "$CONF/kitty-font.state" ]; then
    local -a kitty_state=()
    mapfile -t kitty_state < "$CONF/kitty-font.state"
    if [ "${kitty_state[1]:-}" = added ]; then
      [ -f "$KITTY" ] && filter_file "$KITTY" '! /^include atelier\.conf$/'
    fi
    if [ "${kitty_state[2]:-}" = config-created ] && [ -f "$KITTY" ] && ! grep -q '[^[:space:]]' "$KITTY"; then
      rm -f "$KITTY"
    fi
    if [ "${kitty_state[0]:-}" = existing ] && [ -f "$CONF/kitty-font.bak" ]; then
      mv "$CONF/kitty-font.bak" "$(dirname "$KITTY")/atelier.conf"
    elif [ "${kitty_state[0]:-}" = created ]; then
      rm -f "$(dirname "$KITTY")/atelier.conf"
    fi
  fi
  rm -f "$CONF/kitty-font.state" "$CONF/kitty-font.bak"
  if [ -f "$CONF/xfce-font.bak" ] && command -v xfconf-query >/dev/null 2>&1; then
    local old_use old_font
    local -a xfce_values=()
    mapfile -t xfce_values < "$CONF/xfce-font.bak"
    old_use=${xfce_values[0]:-__missing__}; old_font=${xfce_values[1]:-__missing__}
    if [ "$old_use" = __missing__ ]; then xfconf-query -c xfce4-terminal -p /font-use-system -r 2>/dev/null || true
    else xfconf-query -c xfce4-terminal -p /font-use-system -n -t bool -s "$old_use" 2>/dev/null || true; fi
    if [ "$old_font" = __missing__ ]; then xfconf-query -c xfce4-terminal -p /font-name -r 2>/dev/null || true
    else xfconf-query -c xfce4-terminal -p /font-name -n -t string -s "$old_font" 2>/dev/null || true; fi
  fi
  rm -f "$CONF/xfce-font.bak"
  [ -t 1 ] && { reset_codes; set_opacity ""; }
  echo "Restored. Your presets and customisations are kept. Open a new tab."
}
