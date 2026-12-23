# Presets are plain key/value data. Files are never sourced or evaluated.

KEYS="background foreground cursor_color palette cursor_shape opacity font font_size
prompt_layout prompt_name prompt_symbol name_color dir_color git_color symbol_color output_color
syntax syn_command syn_keyword syn_string syn_option syn_variable syn_comment syn_error syn_path"
OPTIONAL_EMPTY="description font prompt_layout prompt_name prompt_symbol output_color tags collection
syn_command syn_keyword syn_string syn_option syn_variable syn_comment syn_error syn_path"
ANSI="red green yellow blue purple cyan white"

key_known() { local candidate; for candidate in $KEYS tags collection; do [ "$candidate" = "$1" ] && return 0; done; return 1; }
key_overridable() { key_known "$1" && [[ $1 != tags && $1 != collection ]]; }
key_optional_empty() { local candidate; for candidate in $OPTIONAL_EMPTY; do [ "$candidate" = "$1" ] && return 0; done; return 1; }

preset_file() {
  local id=${1:-}
  [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || return 1
  if [ -f "$USER_PRESETS/$id.preset" ] && [ ! -L "$USER_PRESETS/$id.preset" ]; then printf '%s\n' "$USER_PRESETS/$id.preset"
  elif [ -f "$ROOT/presets/$id.preset" ] && [ ! -L "$ROOT/presets/$id.preset" ]; then printf '%s\n' "$ROOT/presets/$id.preset"
  else return 1; fi
}

preset_ids() {
  local path file id
  for path in "$ROOT/presets" "$USER_PRESETS"; do
    [ -d "$path" ] || continue
    for file in "$path"/*.preset; do
      [ -f "$file" ] && [ ! -L "$file" ] || continue
      id=${file##*/}; id=${id%.preset}
      [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] && printf '%s\n' "$id"
    done
  done | sort -u
}

active() {
  local active_id
  [ -f "$CONF/active" ] && [ ! -L "$CONF/active" ] || return 1
  IFS= read -r active_id < "$CONF/active" || return 1
  [[ $active_id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || return 1
  printf '%s' "$active_id"
}

write_active() {
  local id=$1 target="$CONF/active" temporary
  [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || { die 'invalid active preset ID'; return 1; }
  [ ! -L "$target" ] || { die 'active selection must not be a symbolic link'; return 1; }
  [ ! -e "$target" ] || [ -f "$target" ] || { die 'active selection must be a regular file'; return 1; }
  temporary=$(mktemp "$CONF/.active.XXXXXX") || return 1
  printf '%s\n' "$id" > "$temporary" || { rm -f "$temporary"; return 1; }
  if [ -e "$target" ]; then
    # Same-filesystem rename replaces a regular file atomically on supported platforms.
    mv -f "$temporary" "$target" || { rm -f "$temporary"; return 1; }
  else
    atomic_publish_new "$temporary" "$target" || { rm -f "$temporary"; return 1; }
  fi
}

read_key() {
  local file=$1 key=$2
  awk -v key="$key" 'index($0, key "=") == 1 { value = substr($0, length(key) + 2) } END { sub(/\r$/, "", value); if (value != "") printf "%s", value; else if (value == "") printf "" }' "$file" 2>/dev/null
}

get() {
  local id override file
  id=$(active); [ -n "$id" ] || return 0
  override="$OVERRIDES/$id.conf"
  if [ -f "$override" ] && grep -Fq -- "$1=" "$override"; then
    read_key "$override" "$1"
  else
    file=$(preset_file "$id") || return 1
    read_key "$file" "$1"
  fi
}

is_hex() { [[ ${1:-} =~ ^#[0-9a-fA-F]{6}$ ]]; }

valid() {
  local key=${1:-} value=${2-} color count=0 token remainder
  [[ $value != *[[:cntrl:]]* ]] || return 1
  if [[ -z $value ]]; then
    key_optional_empty "$key" && return 0
    return 1
  fi
  case $key in
    background|foreground|cursor_color|output_color|syn_command|syn_keyword|syn_string|syn_option|syn_variable|syn_comment|syn_error|syn_path)
      is_hex "$value" ;;
    name_color|dir_color|git_color|symbol_color)
      is_hex "$value" || [[ " $ANSI " == *" $value "* ]] ;;
    palette)
      for color in $value; do is_hex "$color" || return 1; count=$((count + 1)); done
      (( count == 16 )) ;;
    syntax) [[ $value == default || $value == multi ]] ;;
    cursor_shape) [[ $value =~ ^(block|underline|bar)(-steady)?$ ]] ;;
    opacity) [[ $value =~ ^[0-9]{1,3}$ ]] && (( value >= 50 && value <= 100 )) ;;
    font) [[ $value =~ ^[[:alnum:][:space:]_.+-]{1,80}$ ]] ;;
    font_size) [[ $value =~ ^[0-9]{1,2}$ ]] && (( value >= 6 && value <= 48 )) ;;
    prompt_layout|prompt_symbol|prompt_name)
      [[ $value != *[\'\"\`\$\\]* ]] || return 1
      remainder=$value
      for token in '{name}' '{dir}' '{git}' '{time}' '{sym}' '{nl}' '{user}' '{host}' '{status}'; do
        remainder=${remainder//"$token"/}
      done
      [[ $remainder != *'{'* && $remainder != *'}'* ]] ;;
    tags)
      local -a tag_values=()
      local -A tag_seen=()
      IFS=',' read -ra tag_values <<< "$value"
      (( ${#tag_values[@]} >= 1 && ${#tag_values[@]} <= 8 )) || return 1
      for token in "${tag_values[@]}"; do
        [[ $token =~ ^[a-z0-9][a-z0-9-]{0,23}$ ]] || return 1
        [[ -z ${tag_seen[$token]+x} ]] || return 1
        tag_seen[$token]=1
      done
      ;;
    collection) [[ $value =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] ;;
    *) return 1 ;;
  esac
}

# Relative luminance for contrast checks; values are computed by awk.
contrast_ratio() {
  local ar=$((16#${1:1:2})) ag=$((16#${1:3:2})) ab=$((16#${1:5:2}))
  local br=$((16#${2:1:2})) bg=$((16#${2:3:2})) bb=$((16#${2:5:2}))
  awk -v ar="$ar" -v ag="$ag" -v ab="$ab" -v br="$br" -v bg="$bg" -v bb="$bb" '
    function channel(v) { v=v/255; return (v <= 0.04045) ? v/12.92 : ((v+0.055)/1.055)^2.4 }
    function lum(r,g,b) { return 0.2126*channel(r) + 0.7152*channel(g) + 0.0722*channel(b) }
    BEGIN { x=lum(ar,ag,ab); y=lum(br,bg,bb); if (x<y) lo=x; else lo=y; if (x>y) hi=x; else hi=y; printf "%.2f", (hi+0.05)/(lo+0.05) }'
}

contrast_color() {
  local value=$1
  case $value in
    red) printf '%s' "${3}" ;;
    green) printf '%s' "${4}" ;;
    yellow) printf '%s' "${5}" ;;
    blue) printf '%s' "${6}" ;;
    purple) printf '%s' "${7}" ;;
    cyan) printf '%s' "${8}" ;;
    white) printf '%s' "${9}" ;;
    *) printf '%s' "$value" ;;
  esac
}

validate() {
  local file=${1:-} line key value line_number=0 bad=0
  local -A seen=() values=()
  [ -f "$file" ] && [ ! -L "$file" ] || { die "no such regular preset file: $file"; return 1; }

  while IFS= read -r line || [ -n "$line" ]; do
    line_number=$((line_number + 1)); line=${line%$'\r'}
    [[ -z $line || $line == \#* ]] && continue
    if [[ $line != *=* ]]; then
      printf '%s:%d: expected key=value\n' "$file" "$line_number" >&2; bad=1; continue
    fi
    key=${line%%=*}; value=${line#*=}
    if [[ ! $key =~ ^[a-z_]+$ ]]; then
      printf '%s:%d: invalid key name: %s\n' "$file" "$line_number" "$key" >&2; bad=1; continue
    fi
    if [[ -n ${seen[$key]+x} ]]; then
      printf '%s:%d: duplicate key: %s\n' "$file" "$line_number" "$key" >&2; bad=1; continue
    fi
    seen[$key]=1; values[$key]=$value
    case $key in
      name|description)
        if [[ $value == *[[:cntrl:]]* ]] || (( ${#value} > 120 )); then
          printf '%s:%d: invalid %s text\n' "$file" "$line_number" "$key" >&2; bad=1
        elif [[ $key == name && -z $value ]]; then
          printf '%s:%d: name cannot be empty\n' "$file" "$line_number" >&2; bad=1
        fi ;;
      *)
        if ! key_known "$key"; then
          printf '%s:%d: unknown key: %s\n' "$file" "$line_number" "$key" >&2; bad=1
        elif ! valid "$key" "$value"; then
          printf '%s:%d: invalid value for %s\n' "$file" "$line_number" "$key" >&2; bad=1
        fi ;;
    esac
  done < "$file"

  for key in name background foreground palette; do
    if [[ -z ${seen[$key]+x} ]]; then
      printf '%s: missing required key: %s\n' "$file" "$key" >&2; bad=1
    fi
  done

  if (( ! bad )); then
    local bg=${values[background]} fg=${values[foreground]} ratio
    ratio=$(contrast_ratio "$bg" "$fg")
    if awk -v ratio="$ratio" 'BEGIN { exit !(ratio < 4.5) }'; then
      printf '%s: foreground/background contrast is %s:1 (minimum 4.5:1)\n' "$file" "$ratio" >&2; bad=1
    fi
    local -a palette_values=()
    read -ra palette_values <<< "${values[palette]}"
    for key in name_color dir_color git_color symbol_color output_color; do
      value=${values[$key]:-}
      [ -n "$value" ] || continue
      [[ $value == \#* ]] || value=$(contrast_color "$value" "${palette_values[@]}")
      ratio=$(contrast_ratio "$bg" "$value")
      if awk -v ratio="$ratio" 'BEGIN { exit !(ratio < 3.0) }'; then
        printf '%s: %s contrast is %s:1 (minimum 3.0:1)\n' "$file" "$key" "$ratio" >&2; bad=1
      fi
    done
  fi
  return "$bad"
}

validate_override_file() {
  local file=$1 line key value line_number=0
  local -A seen=()
  [ -f "$file" ] && [ ! -L "$file" ] || { die "override is not a regular file: $file"; return 1; }
  while IFS= read -r line || [ -n "$line" ]; do
    line_number=$((line_number + 1)); line=${line%$'\r'}
    [[ -z $line || $line == \#* ]] && continue
    [[ $line == *=* ]] || { die "$file:$line_number: expected key=value"; return 1; }
    key=${line%%=*}; value=${line#*=}
    key_overridable "$key" || { die "$file:$line_number: unknown or protected override key: $key"; return 1; }
    [[ -z ${seen[$key]+x} ]] || { die "$file:$line_number: duplicate override key: $key"; return 1; }
    valid "$key" "$value" || { die "$file:$line_number: invalid override value for $key"; return 1; }
    seen[$key]=1
  done < "$file"
}

effective_preset_validate() {
  local id=${1:-} override_file=${2:-} base temporary
  base=$(preset_file "$id") || { die "unknown preset: $id"; return 1; }
  validate "$base" || return 1
  [ -n "$override_file" ] || override_file="$OVERRIDES/$id.conf"
  [ -e "$override_file" ] || [ -L "$override_file" ] || return 0
  validate_override_file "$override_file" || return 1
  temporary=$(mktemp "$STATE/.effective-preset.XXXXXX") || return 1
  if [ -s "$override_file" ]; then
    awk -F= 'NR==FNR { if (index($0, "=") > 0) overridden[$1]=1; next } !($1 in overridden)' \
      "$override_file" "$base" > "$temporary" && cat "$override_file" >> "$temporary"
  else
    cp "$base" "$temporary"
  fi
  local status=$?
  if (( ! status )); then validate "$temporary"; status=$?; fi
  rm -f "$temporary"
  return "$status"
}

set_value() {
  local id override key=${1:-} value=${2-} temporary
  id=$(active)
  [ -n "$id" ] || { die "choose a preset first: atelier use <id>"; return 1; }
  key_overridable "$key" || { die "unknown or non-overridable setting: $key"; return 1; }
  valid "$key" "$value" || { die "invalid value for $key"; return 1; }
  override="$OVERRIDES/$id.conf"
  [ ! -L "$override" ] || { die "override is a symbolic link: $override"; return 1; }
  temporary=$(mktemp "$OVERRIDES/.${id}.override.XXXXXX") || return 1
  if [ -f "$override" ]; then
    validate_override_file "$override" || { rm -f "$temporary"; return 1; }
    awk -v key="$key" 'index($0, key "=") != 1' "$override" > "$temporary" || { rm -f "$temporary"; return 1; }
  fi
  printf '%s=%s\n' "$key" "$value" >> "$temporary" || { rm -f "$temporary"; return 1; }
  if ! effective_preset_validate "$id" "$temporary"; then
    rm -f "$temporary"
    die "change rejected: the effective theme would fail validation"
    return 1
  fi
  mv -f "$temporary" "$override" || { rm -f "$temporary"; return 1; }
  render
}

unset_value() {
  local id key=${1:-} file temporary
  id=$(active); [ -n "$id" ] || return 0
  file="$OVERRIDES/$id.conf"
  [ -f "$file" ] || return 0
  temporary="$file.tmp.$$"
  awk -v key="$key" 'index($0, key "=") != 1' "$file" > "$temporary" && mv "$temporary" "$file"
  [ -s "$file" ] || rm -f "$file"
}

reset() {
  local id; id=$(active)
  [ -n "$id" ] || { die "no active preset"; return 1; }
  if [ -n "${1:-}" ]; then
    key_overridable "$1" || { die "unknown or non-overridable setting: $1"; return 1; }
    unset_value "$1"
  else
    rm -f "$OVERRIDES/$id.conf"
  fi
  render
}

# resolve_choice <id|number>: prints the preset ID. A real ID wins over a number.
resolve_choice() {
  local choice=${1:-} ids=()
  if ! preset_file "$choice" >/dev/null && [[ $choice =~ ^[0-9]{1,4}$ ]]; then
    mapfile -t ids < <(preset_ids)
    if (( 10#$choice < 1 || 10#$choice > ${#ids[@]} )); then
      die "no preset number $choice (choose 1-${#ids[@]})"; return 1
    fi
    choice=${ids[10#$choice-1]}
  fi
  printf '%s\n' "$choice"
}

# pick_preset: shows numbered presets in columns and prints the chosen ID
pick_preset() {
  local ids=() i row rows cols=3 width choice current mark
  current=$(active)
  mapfile -t ids < <(preset_ids)
  width=$(tput cols 2>/dev/null) || width=80
  (( width < 78 )) && cols=$(( width / 26 > 0 ? width / 26 : 1 ))
  rows=$(( (${#ids[@]} + cols - 1) / cols ))
  for (( row=0; row<rows; row++ )); do
    for (( i=row; i<${#ids[@]}; i+=rows )); do mark=' '; [ "${ids[i]}" = "$current" ] && mark='*'
      printf '%3d)%s%-20s ' $((i+1)) "$mark" "${ids[i]}"; done
    printf '\n'
  done >&2
  read -r -p 'Number (Enter to cancel): ' choice || return 1
  [ -n "$choice" ] || return 0
  resolve_choice "$choice"
}

use_choice() {
  local id=${1:-}
  if [ -z "$id" ] && [ -t 0 ]; then
    id=$(pick_preset) || return 1
    [ -n "$id" ] || return 0
  else id=$(resolve_choice "$id") || return 1; fi
  use "$id"
}

use() {
  local id=${1:-} file
  file=$(preset_file "$id") || { die "no preset '$id' (see: atelier list)"; return 1; }
  effective_preset_validate "$id" || return 1
  write_active "$id" && render
}

save_as() {
  local id=${1:-} key target temporary
  [ -n "$(active)" ] || { die "choose a preset first"; return 1; }
  [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || { die "use 1-48 lowercase letters, numbers and hyphens; start with a letter or number"; return 1; }
  ! preset_file "$id" >/dev/null || { die "'$id' already exists"; return 1; }
  target="$USER_PRESETS/$id.preset"; temporary="$target.tmp.$$"
  {
    printf 'name=%s\n' "$id"
    printf 'description=Saved from the active Atelier configuration\n'
    for key in $KEYS; do printf '%s=%s\n' "$key" "$(get "$key")"; done
  } > "$temporary" || { rm -f "$temporary"; return 1; }
  validate "$temporary" || { rm -f "$temporary"; return 1; }
  mv "$temporary" "$target" || return 1
  printf 'Saved %s\n' "$target"
}
