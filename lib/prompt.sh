# esc <colour>: sets c to the code this shell needs (colour name or #RRGGBB)
esc() {
  local names=(red green yellow blue purple cyan white) i n=7
  for i in "${!names[@]}"; do [ "${names[i]}" = "$1" ] && n=$((i+1)); done
  case $SH in
    bash) if [[ $1 == \#* ]]; then printf -v c '\\[\\e[38;2;%d;%d;%dm\\]' "0x${1:1:2}" "0x${1:3:2}" "0x${1:5:2}"
          else c='\[\e[3'$n'm\]'; fi ;;
    zsh) if [[ $1 == \#* ]]; then c="%F{$1}"; else c="%F{${1/purple/magenta}}"; fi ;;
    fish) c="(set_color ${1/purple/magenta} | string collect -a)"; [[ $1 == \#* ]] && c="(set_color ${1#\#} | string collect -a)" ;;
  esac
}

# Writes the prompt and output colour for the current shell to prompt.<shell>
write_prompt() {
  local f="$CONF/prompt.$SH" t name sym cn cd cg cs c r dir git time nl rgb out sp=""
  t=$(get prompt_layout); name=$(get prompt_name); sym=$(get prompt_symbol)
  cn=$(get name_color); cd=$(get dir_color); cg=$(get git_color); cs=$(get symbol_color)
  : "${sym:=>}" "${cn:=green}" "${cd:=blue}" "${cg:=yellow}" "${cs:=$cn}"
  [ -n "$name" ] && sp=' '
  : > "$f"
  if [ -n "$t" ] && grep -q 'starship init' "$RC" 2>/dev/null; then
    starship_config
  elif [ -n "$t" ]; then
    t+=' '
    case $SH in
      bash) r='\[\e[0m\]' dir='$(__d)' git='$(__ab)' time='\A' nl='\n' user='\u' host='\h' status='${__atelier_status}' ;;
      zsh) r='%f' dir='$(__d)' git='$(__ab)' time='%T' nl=$'\n' user='%n' host='%m' status='%?' ;;
      fish) r='"(set_color normal | string collect -a)"' dir='"$d"' git='"$g"' time='"$t"' nl='\n' user='"$USER"' host='"(prompt_hostname)"' status='"$s"' ;;
    esac
    q() { esc "$1"; [ $SH = fish ] && c="\"$c\""; }
    [ -n "$name" ] && { q "$cn"; name="$c$name$r"; }
    q "$cd"; dir="$c$dir$r"; q "$cg"; git="$c$git$r"; q "$cs"; sym="$c$sym$r"
    t=${t//'{name}'/"$name"}; t=${t//'{sym}'/"$sym"}; t=${t//'{dir}'/"$dir"}
    t=${t//'{git}'/"$git"}; t=${t//'{time}'/"$time"}; t=${t//'{nl}'/"$nl"}
    t=${t//'{user}'/"$user"}; t=${t//'{host}'/"$host"}; t=${t//'{status}'/"$status"}
    case $SH in
      bash) { echo '__atelier_save_status() { __atelier_status=$?; return $__atelier_status; }'
              echo '[[ $PROMPT_COMMAND == *__atelier_save_status* ]] || PROMPT_COMMAND="__atelier_save_status${PROMPT_COMMAND:+;$PROMPT_COMMAND}"'
              echo '__d() { [ "$PWD" = "$HOME" ] || printf "%s" "'"$sp"'${PWD#"$HOME"/}"; }'
              echo '__ab() { local b; b=$(git branch --show-current 2>/dev/null); [ -n "$b" ] && printf " (%s)" "$b"; }'
              printf "PS1='%s'\n" "$t"; } > "$f" ;;
      zsh) { echo '__d() { [[ $PWD == $HOME ]] || print -rn -- "'"$sp"'${PWD#$HOME/}" }'
             echo '__ab() { local b=$(git branch --show-current 2>/dev/null); [[ -n $b ]] && print -n " ($b)" }'
             echo 'setopt prompt_subst'; printf "PROMPT='%s'\n" "$t"; } > "$f" ;;
      fish) { echo 'function fish_prompt'
              echo '  set -l s $status'
              echo '  set -l d ""; set -l t (date +%H:%M); set -l g ""'
              echo "  test \"\$PWD\" != \"\$HOME\"; and set d \"$sp\"(prompt_pwd | string replace -r '^~/' '')"
              echo '  set -l b (git branch --show-current 2>/dev/null); test -n "$b"; and set g " ($b)"'
              printf '  printf "%%b" "%s"\nend\n' "$t"; } > "$f" ;;
    esac
  fi
  out=$(get output_color)
  [ "$(get syntax)" != multi ] && [ -n "$out" ] && output_colour "$out" >> "$f"
  write_syntax >> "$f"
  add_line "source $(shell_quote "$CONF/prompt.$SH") # atelier"
}

starship_config() {
  [ -n "$name" ] && name="[$name](bold $cn)"
  t=${t//'{name}'/"$name"}; t=${t//'{sym}'/'$character'}; t=${t//'{dir}'/'$directory'}
  t=${t//'{git}'/'$git_branch'}; t=${t//'{time}'/'$time'}; t=${t//'{nl}'/'$line_break'}
  t=${t//'{user}'/'$username'}; t=${t//'{host}'/'$hostname'}; t=${t//'{status}'/'$status'}
  cat > "$CONF/starship.toml" <<T
format = '$t'
[directory]
style = 'bold $cd'
substitutions = { '~/' = '', '~' = '' }
format = '($sp[\$path](\$style))'
[git_branch]
style = 'bold $cg'
format = ' [\\(\$branch\\)](\$style)'
[time]
disabled = false
time_format = '%R'
format = '[\$time](dimmed)'
[username]
show_always = true
style_user = 'bold $cn'
format = '[$user]($style)'
[hostname]
ssh_only = false
style = 'bold $cd'
format = '[$hostname]($style)'
[status]
disabled = false
style = 'bold red'
format = '[$status]($style)'
[character]
success_symbol = '[$sym](bold $cs)'
error_symbol = '[$sym](bold red)'
T
  if [ "$SH" = fish ]; then
    add_line "set -gx STARSHIP_CONFIG $(shell_quote "$CONF/starship.toml") # atelier"
  else
    add_line "export STARSHIP_CONFIG=$(shell_quote "$CONF/starship.toml") # atelier"
  fi
}

# Colours only what commands print
output_colour() {
  local rgb
  printf -v rgb '38;2;%d;%d;%d' "0x${1:1:2}" "0x${1:3:2}" "0x${1:5:2}"
  case $SH in
    bash) cat <<T
__atelier_reset() { local s=\$?; printf '\\e[39m'; return \$s; }
[[ \$PROMPT_COMMAND == *__atelier_reset* ]] || PROMPT_COMMAND="__atelier_reset\${PROMPT_COMMAND:+;\$PROMPT_COMMAND}"
PS0='\\e[${rgb}m'
T
      ;;
    zsh) cat <<T
autoload -Uz add-zsh-hook
__atelier_on() { print -n '\\e[${rgb}m' }
__atelier_off() { print -n '\\e[39m' }
add-zsh-hook preexec __atelier_on
add-zsh-hook precmd __atelier_off
T
      ;;
    fish) cat <<T
function __atelier_on --on-event fish_preexec; set_color ${1#\#}; end
function __atelier_off --on-event fish_postexec; set_color normal; end
T
      ;;
  esac
}

prompt_sample() {
  local layout name symbol
  layout=$(get prompt_layout); name=$(get prompt_name); symbol=$(get prompt_symbol)
  [ -n "$symbol" ] || symbol='❯'
  layout=${layout//'{name}'/"$name"}
  local dir_prefix=''
  [ -n "$name" ] && dir_prefix=' '
  layout=${layout//'{dir}'/"${dir_prefix}~/projects/atelier"}
  layout=${layout//'{git}'/' (main)'}
  layout=${layout//'{time}'/'12:45'}
  layout=${layout//'{sym}'/"$symbol"}
  layout=${layout//'{nl}'/$'\n'}
  layout=${layout//'{user}'/'user'}
  layout=${layout//'{host}'/'workstation'}
  layout=${layout//'{status}'/'0'}
  printf '%s\n' "$layout"
}

prompt_tokens() {
  cat <<'TOKENS'
{name}    Preset or custom prompt name
{dir}     Current directory, shortened to the home directory
{git}     Current Git branch when inside a repository
{time}    Current time
{sym}     Prompt symbol
{nl}      New line
{user}    Current user name
{host}    Short host name
{status}  Exit status of the previous command
TOKENS
}

prompt_command() {
  local action=${1:-}
  case $action in
    preview) prompt_sample ;;
    tokens) prompt_tokens ;;
    studio)
      [ -t 0 ] || { die 'prompt studio needs an interactive terminal'; return 1; }
      prompt_studio ;;
    *) die 'usage: atelier prompt <preview|tokens|studio>'; return 1 ;;
  esac
}
