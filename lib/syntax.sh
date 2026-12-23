# syntax=multi: editor-style colours for typed commands and common tool output
SYN="command keyword string option variable comment error path"

# syn <role>: your colour, else one taken from the preset's palette
syn() {
  local v slot p
  v=$(get "syn_$1")
  if [ -z "$v" ]; then
    case $1 in command) slot=4 ;; keyword) slot=5 ;; string) slot=2 ;; option) slot=6 ;;
      variable) slot=3 ;; comment) slot=8 ;; error) slot=1 ;; path) slot=12 ;; esac
    read -ra p <<< "$(get palette)"; v=${p[slot]:-$(get foreground)}
  fi
  echo "$v"
}

rgb() { printf '38;2;%d;%d;%d' "0x${1:1:2}" "0x${1:3:2}" "0x${1:5:2}"; }

# Plugin that colours what you type. Fish has it built in.
highlighter() {
  local f
  case $SH in
    zsh) for f in /usr/share/zsh-syntax-highlighting /usr/share/zsh/plugins/zsh-syntax-highlighting "$HOME/.local/share/zsh-syntax-highlighting"; do
           [ -f "$f/zsh-syntax-highlighting.zsh" ] && { echo "$f/zsh-syntax-highlighting.zsh"; return; }; done; return 1 ;;
    bash) f="$HOME/.local/share/blesh/ble.sh"; [ -f "$f" ] && echo "$f" ;;
  esac
}

highlight_help() {
  echo "Command output is set up. To also colour what you TYPE, install:"
  case $SH in
    zsh) echo "  sudo apt install zsh-syntax-highlighting   (or your distro's package)" ;;
    bash) echo "  git clone --recursive --depth 1 https://github.com/akinomyoga/ble.sh.git"
          echo "  make -C ble.sh install PREFIX=~/.local     (needs make and gawk)" ;;
  esac
  echo "Then run: atelier set syntax multi"
}

write_syntax() {
  local cmd key str opt var com err pth f
  if [ "$(get syntax)" != multi ]; then
    # fish highlights by itself, so "default" has to flatten it
    [ $SH = fish ] && for f in command keyword quote param option comment operator redirection end; do echo "set -g fish_color_$f normal"; done
    return
  fi
  cmd=$(syn command); key=$(syn keyword); str=$(syn string); opt=$(syn option)
  var=$(syn variable); com=$(syn comment); err=$(syn error); pth=$(syn path)
  local ls="di=1;$(rgb $pth):ln=$(rgb $opt):ex=1;$(rgb $str):*.tar=$(rgb $err):*.gz=$(rgb $err):*.zip=$(rgb $err):*.jpg=$(rgb $key):*.png=$(rgb $key):*.md=$(rgb $var)"
  local gr="ms=1;$(rgb $err):fn=$(rgb $key):ln=$(rgb $str):se=$(rgb $com)"
  local gcc="error=1;$(rgb $err):warning=1;$(rgb $var):note=1;$(rgb $opt)"
  if [ $SH = fish ]; then
    printf 'set -gx LS_COLORS "%s"\nset -gx GREP_COLORS "%s"\nset -gx GCC_COLORS "%s"\n' "$ls" "$gr" "$gcc"
    for f in command:$cmd keyword:$key quote:$str param:$pth option:$opt comment:$com error:$err operator:$var redirection:$opt end:$key; do
      echo "set -g fish_color_${f%%:*} ${f#*:#}"; done
    return
  fi
  printf "export LS_COLORS='%s' GREP_COLORS='%s' GCC_COLORS='%s'\n" "$ls" "$gr" "$gcc"
  # Not every ls/diff (BSD, macOS, BusyBox) accepts --color, so ask first.
  echo "ls --color=auto -d . >/dev/null 2>&1 && alias ls='ls --color=auto'"
  echo "alias grep='grep --color=auto'"
  echo "diff --color=auto /dev/null /dev/null >/dev/null 2>&1 && alias diff='diff --color=auto'"
  # man pages
  printf "export LESS_TERMCAP_md=\$'\\\\e[1;%sm' LESS_TERMCAP_us=\$'\\\\e[4;%sm'\n" "$(rgb $cmd)" "$(rgb $str)"
  printf "export LESS_TERMCAP_me=\$'\\\\e[0m' LESS_TERMCAP_ue=\$'\\\\e[0m' GROFF_NO_SGR=1\n"
  f=$(highlighter) || return 0
  if [ $SH = zsh ]; then
    echo "(( \${+ZSH_HIGHLIGHT_VERSION} )) || source '$f'"
    for f in command:$cmd builtin:$cmd alias:$cmd function:$cmd precommand:$cmd reserved-word:$key \
             single-quoted-argument:$str double-quoted-argument:$str single-hyphen-option:$opt double-hyphen-option:$opt \
             dollar-double-quoted-argument:$var assign:$var comment:$com unknown-token:$err path:$pth; do
      echo "ZSH_HIGHLIGHT_STYLES[${f%%:*}]='fg=${f#*:}'"; done
  else
    echo "[[ \$- != *i* || \${BLE_VERSION-} ]] || source '$f'"
    echo 'if [[ ${BLE_VERSION-} ]]; then'
    for f in command_builtin:$cmd command_alias:$cmd command_function:$cmd command_file:$cmd command_keyword:$key \
             syntax_quoted:$str argument_option:$opt syntax_varname:$var syntax_comment:$com syntax_error:$err filename_directory:$pth; do
      echo "  ble-face -s ${f%%:*} 'fg=${f#*:}'"; done
    echo 'fi'
  fi
}
