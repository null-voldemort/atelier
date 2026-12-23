# Named terminal/shell combinations that select a preset consistently.

profile_file() {
  local id=${1:-}
  [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || return 1
  [ -f "$PROFILES/$id.profile" ] || return 1
  printf '%s\n' "$PROFILES/$id.profile"
}

profile_ids() {
  local file id
  for file in "$PROFILES"/*.profile; do
    [ -f "$file" ] || continue
    id=${file##*/}; id=${id%.profile}
    [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] && printf '%s\n' "$id"
  done | sort -u
}

profile_value_valid() {
  local key=$1 value=${2:-}
  case $key in
    preset)
      [[ $value =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] && preset_file "$value" >/dev/null ;;
    terminal)
      [[ $value == '*' || $value =~ ^[A-Za-z0-9][A-Za-z0-9._+-]{0,39}$ ]] ;;
    shell) [[ $value == '*' || $value == bash || $value == zsh || $value == fish ]] ;;
    *) return 1 ;;
  esac
}

profile_create() {
  local id=${1:-} preset=${2:-} terminal=${3:-$TERMNAME} shell=${4:-$SH} target temporary
  [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || { die 'profile ID must contain 1–48 lowercase letters, numbers or hyphens'; return 1; }
  ! profile_file "$id" >/dev/null 2>&1 || { die "profile '$id' already exists"; return 1; }
  profile_value_valid preset "$preset" || { die "unknown or invalid preset: $preset"; return 1; }
  profile_value_valid terminal "$terminal" || { die 'terminal must be * or a simple terminal identifier'; return 1; }
  profile_value_valid shell "$shell" || { die 'shell must be bash, zsh, fish or *'; return 1; }
  target="$PROFILES/$id.profile"
  temporary=$(mktemp "$PROFILES/.atelier-profile.XXXXXX") || return 1
  {
    printf 'name=%s\n' "$id"
    printf 'preset=%s\n' "$preset"
    printf 'terminal=%s\n' "$terminal"
    printf 'shell=%s\n' "$shell"
  } > "$temporary" || { rm -f "$temporary"; return 1; }
  mv "$temporary" "$target" || { rm -f "$temporary"; return 1; }
  printf 'Created profile %s · %s · %s · %s\n' "$id" "$preset" "$terminal" "$shell"
}

profile_update() {
  local id=${1:-} preset=${2:-} terminal=${3:-} shell=${4:-} file temporary
  file=$(profile_file "$id") || { die "no profile '$id'"; return 1; }
  [ -n "$preset" ] || preset=$(read_key "$file" preset)
  [ -n "$terminal" ] || terminal=$(read_key "$file" terminal)
  [ -n "$shell" ] || shell=$(read_key "$file" shell)
  profile_value_valid preset "$preset" || { die "unknown or invalid preset: $preset"; return 1; }
  profile_value_valid terminal "$terminal" || { die 'terminal must be * or a simple terminal identifier'; return 1; }
  profile_value_valid shell "$shell" || { die 'shell must be bash, zsh, fish or *'; return 1; }
  temporary=$(mktemp "$PROFILES/.atelier-profile-update.XXXXXX") || return 1
  {
    printf 'name=%s\n' "$id"
    printf 'preset=%s\n' "$preset"
    printf 'terminal=%s\n' "$terminal"
    printf 'shell=%s\n' "$shell"
  } > "$temporary" || { rm -f "$temporary"; return 1; }
  mv "$temporary" "$file" || { rm -f "$temporary"; return 1; }
  printf 'Updated profile %s · %s · %s · %s\n' "$id" "$preset" "$terminal" "$shell"
}

profile_show() {
  local id=${1:-} file
  file=$(profile_file "$id") || { die "no profile '$id'"; return 1; }
  printf 'Profile:  %s\n' "$id"
  printf 'Preset:   %s\n' "$(read_key "$file" preset)"
  printf 'Terminal: %s\n' "$(read_key "$file" terminal)"
  printf 'Shell:    %s\n' "$(read_key "$file" shell)"
  terminal=$(read_key "$file" terminal)
  shell=$(read_key "$file" shell)
  if { [ "$terminal" = "$TERMNAME" ] || [ "$terminal" = '*' ]; } && { [ "$shell" = "$SH" ] || [ "$shell" = '*' ]; }; then
    printf 'Match:    Current environment\n'
  fi
}

profile_list() {
  local id file preset terminal shell marker found=0
  printf '%-20s %-18s %-20s %-8s %s\n' 'PROFILE' 'PRESET' 'TERMINAL' 'SHELL' 'STATUS'
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    file=$(profile_file "$id") || continue
    preset=$(read_key "$file" preset); terminal=$(read_key "$file" terminal); shell=$(read_key "$file" shell)
    marker=''
    if { [ "$terminal" = "$TERMNAME" ] || [ "$terminal" = '*' ]; } && { [ "$shell" = "$SH" ] || [ "$shell" = '*' ]; }; then marker='matches'; fi
    printf '%-20s %-18s %-20s %-8s %s\n' "$id" "$preset" "$terminal" "$shell" "$marker"
    found=1
  done < <(profile_ids)
  (( found )) || printf 'No profiles yet. Create one with: atelier profile create <id> <preset>\n'
}

profile_apply() {
  local id=${1:-} file preset
  file=$(profile_file "$id") || { die "no profile '$id'"; return 1; }
  preset=$(read_key "$file" preset)
  printf 'Applying profile %s…\n' "$id"
  use "$preset"
}

profile_auto() {
  local id file terminal shell score best_score=-1 best_id='' ties=0
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    file=$(profile_file "$id") || continue
    terminal=$(read_key "$file" terminal); shell=$(read_key "$file" shell)
    { [ "$terminal" = "$TERMNAME" ] || [ "$terminal" = '*' ]; } || continue
    { [ "$shell" = "$SH" ] || [ "$shell" = '*' ]; } || continue
    score=0
    [ "$terminal" = '*' ] || score=$((score + 2))
    [ "$shell" = '*' ] || score=$((score + 1))
    if (( score > best_score )); then
      best_score=$score; best_id=$id; ties=1
    elif (( score == best_score )); then
      ties=$((ties + 1))
    fi
  done < <(profile_ids)
  [ -n "$best_id" ] || { die "no profile matches terminal '$TERMNAME' and shell '$SH'"; return 1; }
  (( ties == 1 )) || { die "multiple profiles match this environment; apply one by name"; return 1; }
  profile_apply "$best_id"
}

profile_delete() {
  local id=${1:-} file
  file=$(profile_file "$id") || { die "no profile '$id'"; return 1; }
  rm -f "$file" || return 1
  printf 'Deleted profile %s\n' "$id"
}

profile_command() {
  local action=${1:-}; shift || true
  case $action in
    list) profile_list ;;
    create) profile_create "$@" ;;
    update|edit) profile_update "$@" ;;
    show) profile_show "$@" ;;
    apply|use) profile_apply "$@" ;;
    auto|detect) profile_auto ;;
    delete|remove) profile_delete "$@" ;;
    *) die 'usage: atelier profile <list|create|update|show|apply|auto|delete> ...'; return 1 ;;
  esac
}
