# Preset authoring, inspection and lifecycle management.

preset_source_kind() {
  local file=${1:-}
  case $file in
    "$USER_PRESETS"/*) printf 'Personal' ;;
    "$ROOT/presets"/*) printf 'Built-in' ;;
    *) printf 'External' ;;
  esac
}

text_value_valid() {
  local key=$1 value=${2-}
  [[ $value != *[[:cntrl:]]* ]] || return 1
  (( ${#value} <= 120 )) || return 1
  [ "$key" != name ] || [ -n "$value" ]
}

write_preset_field() {
  local file=$1 key=$2 value=${3-} temporary
  temporary="$file.atelier.$$.tmp"
  awk -v key="$key" 'index($0, key "=") != 1' "$file" > "$temporary" || {
    rm -f "$temporary"; return 1;
  }
  printf '%s=%s\n' "$key" "$value" >> "$temporary" || {
    rm -f "$temporary"; return 1;
  }
  mv "$temporary" "$file"
}

preset_target_available() {
  local id=$1
  ! preset_file "$id" >/dev/null 2>&1
}

preset_info() {
  local id=${1:-} file key value palette
  file=$(preset_file "$id") || { die "no preset '$id' (see: atelier list)"; return 1; }
  validate "$file" || return 1
  printf '\n%s\n' "$(read_key "$file" name)"
  printf '%s\n' "$(read_key "$file" description)"
  printf 'ID:       %s\n' "$id"
  printf 'Source:   %s\n' "$(preset_source_kind "$file")"
  printf 'Collection: %s\n' "$(read_key "$file" collection | sed 's/^$/uncategorized/')"
  printf 'Tags:      %s\n' "$(read_key "$file" tags | sed 's/^$/none/')"
  [ "$id" = "$(active)" ] && printf 'Status:   Active\n' || printf 'Status:   Available\n'
  printf 'File:     %s\n\n' "$file"
  for key in background foreground cursor_color cursor_shape opacity font font_size prompt_layout prompt_symbol syntax; do
    value=$(read_key "$file" "$key")
    [ -n "$value" ] && printf '%-15s %s\n' "$key" "$value"
  done
  palette=$(read_key "$file" palette)
  printf '\nPalette:  16 colours\n'
  [ -n "$palette" ] && printf '          %s\n' "$palette"
}

preview_preset() {
  local id=${1:-} file bg fg palette color label index=0
  file=$(preset_file "$id") || { die "no preset '$id' (see: atelier list)"; return 1; }
  validate "$file" || return 1
  bg=$(read_key "$file" background); fg=$(read_key "$file" foreground)
  palette=$(read_key "$file" palette)
  printf '\n%s  ·  %s\n' "$(read_key "$file" name)" "$id"
  printf '%s\n\n' "$(read_key "$file" description)"
  if [ -z "${NO_COLOR:-}" ] && [ -t 1 ]; then
    local br=$((16#${bg:1:2})) bgreen=$((16#${bg:3:2})) bblue=$((16#${bg:5:2}))
    local fr=$((16#${fg:1:2})) fgreen=$((16#${fg:3:2})) fblue=$((16#${fg:5:2}))
    printf '\033[48;2;%d;%d;%dm\033[38;2;%d;%d;%dm  Atelier preview  %s  \033[0m\n' \
      "$br" "$bgreen" "$bblue" "$fr" "$fgreen" "$fblue" "$(read_key "$file" name)"
    printf '\033[0m\n'
    for color in $palette; do
      local r=$((16#${color:1:2})) g=$((16#${color:3:2})) b=$((16#${color:5:2}))
      printf '\033[48;2;%d;%d;%dm  %02d  \033[0m' "$r" "$g" "$b" "$index"
      index=$((index + 1))
      (( index % 8 == 0 )) && printf '\n'
    done
    printf '\n'
  else
    printf 'Background %s    Foreground %s\n' "$bg" "$fg"
    for color in $palette; do
      printf '%02d:%s  ' "$index" "$color"
      index=$((index + 1))
      (( index % 4 == 0 )) && printf '\n'
    done
  fi
  printf '\nPrompt: %s\nFont:   %s %s\nCursor: %s\nOpacity: %s%%\n\n' \
    "$(read_key "$file" prompt_layout)" "$(read_key "$file" font)" \
    "$(read_key "$file" font_size)" "$(read_key "$file" cursor_shape)" "$(read_key "$file" opacity)"
}

create_prompt_value() {
  local key=$1 label=$2 current=$3 value
  while true; do
    if [ -n "$current" ]; then
      read -r -p "$label [$current]: " value || return 1
      [ -n "$value" ] || value=$current
    else
      read -r -p "$label: " value || return 1
    fi
    if valid "$key" "$value"; then
      STUDIO_VALUE=$value
      return 0
    fi
    printf 'Invalid value for %s. Try again.\n' "$key" >&2
  done
}

create_prompt_text() {
  local key=$1 label=$2 current=$3 value
  while true; do
    read -r -p "$label [$current]: " value || return 1
    [ -n "$value" ] || value=$current
    if text_value_valid "$key" "$value"; then
      STUDIO_VALUE=$value
      return 0
    fi
    printf 'Use non-empty printable text up to 120 characters. Try again.\n' >&2
  done
}

create_preset() {
  local id=${1:-} base_id=${2:-} base_file temporary target key value
  local current_name current_description
  [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || {
    die 'use 1–48 lowercase letters, numbers and hyphens; start with a letter or number'; return 1;
  }
  preset_target_available "$id" || { die "'$id' already exists"; return 1; }
  if [ -z "$base_id" ]; then base_id=$(active); fi
  [ -n "$base_id" ] || base_id=dracula
  base_file=$(preset_file "$base_id") || { die "no base preset '$base_id'"; return 1; }
  validate "$base_file" || return 1

  target="$USER_PRESETS/$id.preset"
  temporary=$(mktemp "$USER_PRESETS/.atelier-create.XXXXXX") || return 1
  cp "$base_file" "$temporary" || { rm -f "$temporary"; return 1; }
  current_name="$(read_key "$base_file" name) (Custom)"
  current_description=$(read_key "$base_file" description)

  printf '\nNew preset · based on %s\n' "$base_id"
  printf 'Press Enter to keep each suggested value.\n\n'
  create_prompt_text name 'Display name' "$current_name" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" name "$STUDIO_VALUE" || { rm -f "$temporary"; return 1; }
  create_prompt_text description 'Description' "$current_description" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" description "$STUDIO_VALUE" || { rm -f "$temporary"; return 1; }

  printf '\nColour system\n'
  for key in background foreground cursor_color palette name_color dir_color git_color symbol_color output_color; do
    case $key in
      background) label='Background colour' ;;
      foreground) label='Foreground colour' ;;
      cursor_color) label='Cursor colour' ;;
      palette) label='16-colour palette (space-separated)' ;;
      name_color) label='Prompt name colour' ;;
      dir_color) label='Prompt directory colour' ;;
      git_color) label='Prompt Git colour' ;;
      symbol_color) label='Prompt symbol colour' ;;
      output_color) label='Command output colour (blank uses default)' ;;
    esac
    value=$(read_key "$temporary" "$key")
    create_prompt_value "$key" "$label" "$value" || { rm -f "$temporary"; return 1; }
    write_preset_field "$temporary" "$key" "$STUDIO_VALUE" || { rm -f "$temporary"; return 1; }
  done

  printf '\nTerminal preferences\n'
  for key in cursor_shape opacity font font_size prompt_symbol; do
    case $key in
      cursor_shape) label='Cursor shape' ;;
      opacity) label='Opacity (50–100)' ;;
      font) label='Monospace font family' ;;
      font_size) label='Font size (6–48)' ;;
      prompt_symbol) label='Prompt symbol' ;;
    esac
    value=$(read_key "$temporary" "$key")
    create_prompt_value "$key" "$label" "$value" || { rm -f "$temporary"; return 1; }
    write_preset_field "$temporary" "$key" "$STUDIO_VALUE" || { rm -f "$temporary"; return 1; }
  done

  if ! validate "$temporary"; then
    printf '\nThe preset did not pass validation. No file was created.\n' >&2
    rm -f "$temporary"
    return 1
  fi
  mv "$temporary" "$target" || { rm -f "$temporary"; return 1; }
  printf '\nCreated personal preset: %s\n' "$target"
  printf 'Preview it with: atelier preview %s\n' "$id"
}

clone_preset() {
  local source_id=${1:-} new_id=${2:-} display_name=${3:-}
  local source_file source_name temporary target
  source_file=$(preset_file "$source_id") || { die "no preset '$source_id'"; return 1; }
  validate "$source_file" || return 1
  [[ $new_id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || {
    die 'use 1–48 lowercase letters, numbers and hyphens; start with a letter or number'; return 1;
  }
  preset_target_available "$new_id" || { die "'$new_id' already exists"; return 1; }
  source_name=$(read_key "$source_file" name)
  [ -n "$display_name" ] || display_name="$source_name (Copy)"
  text_value_valid name "$display_name" || { die 'display name must be printable text of 1–120 characters'; return 1; }

  target="$USER_PRESETS/$new_id.preset"
  temporary=$(mktemp "$USER_PRESETS/.atelier-clone.XXXXXX") || return 1
  cp "$source_file" "$temporary" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" name "$display_name" || { rm -f "$temporary"; return 1; }
  validate "$temporary" || { rm -f "$temporary"; return 1; }
  mv "$temporary" "$target" || { rm -f "$temporary"; return 1; }
  printf 'Cloned %s as %s\n' "$source_id" "$new_id"
}

import_preset() {
  local source=${1:-} id=${2:-} temporary target
  [ -f "$source" ] && [ -r "$source" ] || { die "cannot read preset file: $source"; return 1; }
  validate "$source" || return 1
  if [ -z "$id" ]; then
    id=${source##*/}; id=${id%.preset}
  fi
  [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || {
    die 'provide a valid target ID with 1–48 lowercase letters, numbers and hyphens'; return 1;
  }
  preset_target_available "$id" || { die "'$id' already exists"; return 1; }
  target="$USER_PRESETS/$id.preset"
  temporary=$(mktemp "$USER_PRESETS/.atelier-import.XXXXXX") || return 1
  cat "$source" > "$temporary" || { rm -f "$temporary"; return 1; }
  validate "$temporary" || { rm -f "$temporary"; return 1; }
  mv "$temporary" "$target" || { rm -f "$temporary"; return 1; }
  printf 'Imported %s as %s\n' "$source" "$id"
}

export_preset() {
  local id=${1:-} destination=${2:-} file dir temporary
  [ -n "$destination" ] || { die 'usage: atelier export <id> <file>'; return 1; }
  file=$(preset_file "$id") || { die "no preset '$id'"; return 1; }
  validate "$file" || return 1
  [[ ! -e "$destination" && ! -L "$destination" ]] || { die "destination already exists: $destination"; return 1; }
  dir=$(dirname "$destination")
  [ -d "$dir" ] && [ -w "$dir" ] || { die "destination directory is not writable: $dir"; return 1; }
  temporary=$(mktemp "$dir/.atelier-export.XXXXXX") || return 1
  cat "$file" > "$temporary" || { rm -f "$temporary"; return 1; }
  mv "$temporary" "$destination" || { rm -f "$temporary"; return 1; }
  printf 'Exported %s to %s\n' "$id" "$destination"
}

delete_preset() {
  local id=${1:-} file
  file=$(preset_file "$id") || { die "no preset '$id'"; return 1; }
  case $file in
    "$USER_PRESETS"/*) ;;
    *) die 'built-in presets are protected and cannot be deleted'; return 1 ;;
  esac
  [ "$id" != "$(active)" ] || { die 'switch to another preset before deleting the active preset'; return 1; }
  local profile
  for profile in "$PROFILES"/*.profile; do
    [ -f "$profile" ] || continue
    if [ "$(read_key "$profile" preset)" = "$id" ]; then
      die "profile '${profile##*/}' still uses this preset; update or delete that profile first"
      return 1
    fi
  done
  rm -f "$file" "$OVERRIDES/$id.conf" || return 1
  rm -rf "$HISTORY/$id"
  printf 'Deleted personal preset: %s\n' "$id"
}

completions() {
  case ${1:-} in
    bash)
      cat <<'COMP'
_atelier_complete() {
  local current previous presets commands
  current="${COMP_WORDS[COMP_CWORD]}"
  previous="${COMP_WORDS[COMP_CWORD-1]}"
  commands="list use show set reset save create clone delete import export preview info validate doctor restore version help completions theme library profile prompt revise history rollback bundle snapshot terminal plugin"
  if [[ "${COMP_WORDS[1]:-}" == plugin ]]; then
    case "$COMP_CWORD" in
      2) COMPREPLY=( $(compgen -W "list inspect install enable disable run remove" -- "$current") ) ;;
      3) case "$previous" in inspect|enable|disable|run|remove) presets="$(atelier plugin list | awk 'NR>1 {print $1}')"; COMPREPLY=( $(compgen -W "$presets" -- "$current") ) ;; esac ;;
      *) COMPREPLY=() ;;
    esac
    return
  fi
  if [[ "${COMP_WORDS[1]:-}" == terminal ]]; then
    case "$COMP_CWORD" in
      2) COMPREPLY=( $(compgen -W "detect list export" -- "$current") ) ;;
      3) presets="$(atelier list | awk '{print $2}')"; COMPREPLY=( $(compgen -W "$presets" -- "$current") ) ;;
      4) COMPREPLY=( $(compgen -W "kitty wezterm alacritty foot contour windows-terminal ghostty" -- "$current") ) ;;
      *) COMPREPLY=() ;;
    esac
    return
  fi
  case "$previous" in
    use|preview|info|delete|export|history|rollback) presets="$(atelier list | awk '{print $2}')"; COMPREPLY=( $(compgen -W "$presets" -- "$current") ) ;;
    bundle) COMPREPLY=( $(compgen -W "export inspect import" -- "$current") ) ;;
    snapshot) COMPREPLY=( $(compgen -W "list create inspect restore delete" -- "$current") ) ;;
    plugin) COMPREPLY=( $(compgen -W "list inspect install enable disable run remove" -- "$current") ) ;;
    terminal) COMPREPLY=( $(compgen -W "detect list export" -- "$current") ) ;;
    library) COMPREPLY=( $(compgen -W "list browse search collections info tags tag-add tag-remove collection" -- "$current") ) ;;
    theme) COMPREPLY=( $(compgen -W "generate inspect audit color edit workbench studio compare export" -- "$current") ) ;;
    profile) COMPREPLY=( $(compgen -W "list create update show apply auto detect delete remove" -- "$current") ) ;;
    prompt) COMPREPLY=( $(compgen -W "preview tokens studio" -- "$current") ) ;;
    *) COMPREPLY=( $(compgen -W "$commands" -- "$current") ) ;;
  esac
}
complete -F _atelier_complete atelier
COMP
      ;;
    zsh)
      cat <<'COMP'
#compdef atelier
if [[ ${words[2]:-} == plugin ]]; then
  _arguments \
    '2:plugin action:(list inspect install enable disable run remove)' \
    '3:plugin:($(atelier plugin list | awk "NR>1 {print \$1}"))'
elif [[ ${words[2]:-} == theme ]]; then
  _arguments \
    '2:theme action:(generate inspect audit color edit workbench studio compare export)' \
    '3:preset:($(atelier list | awk "{print \$2}"))'
elif [[ ${words[2]:-} == snapshot ]]; then
  _arguments '2:snapshot action:(list create inspect restore delete)' '3:snapshot:($(atelier snapshot list | awk "NR>1 {print \$1}"))'
elif [[ ${words[2]:-} == library ]]; then
  _arguments '2:library action:(list browse search collections info tags tag-add tag-remove collection)' '3:preset:($(atelier list | awk "{print \$2}"))'
else
  _arguments \
    '1:command:(list use show set reset save create clone delete import export preview info validate doctor restore version help completions theme library profile prompt revise history rollback bundle snapshot terminal plugin)' \
    '2:preset:($(atelier list | awk "{print \$2}"))'
fi
COMP
      ;;
    fish)
      cat <<'COMP'
complete -c atelier -f -n '__fish_use_subcommand' -a 'list use show set reset save create clone delete import export preview info validate doctor restore version help completions theme library profile prompt revise history rollback bundle snapshot terminal plugin'
complete -c atelier -f -n '__fish_seen_subcommand_from use preview info delete export clone revise history rollback' -a '(atelier list | string match -r "[[:space:]][a-z0-9][a-z0-9-]*[[:space:]]" | string trim)'
complete -c atelier -f -n '__fish_seen_subcommand_from theme' -a 'generate inspect audit color edit workbench studio compare export'
complete -c atelier -f -n '__fish_seen_subcommand_from library' -a 'list browse search collections info tags tag-add tag-remove collection'
complete -c atelier -f -n '__fish_seen_subcommand_from profile' -a 'list create update show apply auto detect delete remove'
complete -c atelier -f -n '__fish_seen_subcommand_from prompt' -a 'preview tokens studio'
complete -c atelier -f -n '__fish_seen_subcommand_from bundle' -a 'export inspect import'
complete -c atelier -f -n '__fish_seen_subcommand_from snapshot' -a 'list create inspect restore delete'
complete -c atelier -f -n '__fish_seen_subcommand_from plugin' -a 'list inspect install enable disable run remove'
complete -c atelier -f -n '__fish_seen_subcommand_from plugin; and __fish_seen_subcommand_from inspect enable disable run remove' -a '(atelier plugin list | string match -r "^[a-z0-9][a-z0-9-]*")'
complete -c atelier -f -n '__fish_seen_subcommand_from terminal' -a 'detect list export'
complete -c atelier -f -n '__fish_seen_subcommand_from terminal; and __fish_seen_subcommand_from export' -a 'kitty wezterm alacritty foot contour windows-terminal ghostty'
COMP
      ;;
    *) die 'usage: atelier completions <bash|zsh|fish>'; return 1 ;;
  esac
}
