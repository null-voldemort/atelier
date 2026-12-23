# Recoverable revisions for personal presets.

personal_preset_file() {
  local id=${1:-} file
  file=$(preset_file "$id") || return 1
  case $file in "$USER_PRESETS"/*) printf '%s\n' "$file" ;; *) return 1 ;; esac
}

history_next_version() {
  local id=$1 dir="$HISTORY/$1" file base number max=0
  [ -d "$dir" ] || { printf '000001'; return; }
  for file in "$dir"/[0-9]*.preset; do
    [ -f "$file" ] || continue
    base=${file##*/}; base=${base%.preset}
    [[ $base =~ ^[0-9]{6}$ ]] || continue
    number=$((10#$base))
    (( number > max )) && max=$number
  done
  printf '%06d' "$((max + 1))"
}

history_lock() {
  local id=$1 dir="$HISTORY/$1" lock="$HISTORY/$1/.lock" owner
  mkdir -p "$dir" || return 1
  if ! mkdir "$lock" 2>/dev/null; then
    owner=$(cat "$lock/pid" 2>/dev/null || printf '')
    if [[ $owner =~ ^[0-9]+$ ]] && ! kill -0 "$owner" 2>/dev/null; then
      rm -rf "$lock"
      mkdir "$lock" 2>/dev/null || { die "revision history for '$id' is busy"; return 1; }
    else
      die "revision history for '$id' is being updated by another process"
      return 1
    fi
  fi
  printf '%s\n' "$BASHPID" > "$lock/pid" || { rm -rf "$lock"; return 1; }
  HISTORY_LOCK_DIR=$lock
}

history_unlock() {
  [ -n "${HISTORY_LOCK_DIR:-}" ] || return 0
  rm -f "$HISTORY_LOCK_DIR/pid"
  rmdir "$HISTORY_LOCK_DIR" 2>/dev/null || true
  HISTORY_LOCK_DIR=''
}

history_snapshot() {
  local id=$1 source=$2 dir="$HISTORY/$1" version temporary timestamp
  mkdir -p "$dir" || return 1
  version=$(history_next_version "$id")
  temporary=$(mktemp "$dir/.atelier-history.XXXXXX") || return 1
  cp "$source" "$temporary" || { rm -f "$temporary"; return 1; }
  mv "$temporary" "$dir/$version.preset" || { rm -f "$temporary"; return 1; }
  timestamp=$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || printf unknown)
  printf 'created=%s\n' "$timestamp" > "$dir/$version.meta" || { rm -f "$dir/$version.preset"; return 1; }
  HISTORY_VERSION=$version
}

history_list() {
  local id=${1:-} source dir file version date_value found=0
  source=$(personal_preset_file "$id") || { die "history is available for personal presets only: $id"; return 1; }
  dir="$HISTORY/$id"
  printf 'Revision history · %s\n' "$id"
  printf '%-10s %-22s %s\n' 'VERSION' 'CREATED (UTC)' 'STATE'
  for file in "$dir"/[0-9]*.preset; do
    [ -f "$file" ] || continue
    version=${file##*/}; version=${version%.preset}
    date_value=$(read_key "$dir/$version.meta" created)
    [ -n "$date_value" ] || date_value=unknown
    printf '%-10s %-22s %s\n' "$version" "$date_value" "$([ -f "$source" ] && printf archived)"
    found=1
  done
  (( found )) || printf 'No revisions yet. Use: atelier revise %s <key> <value>\n' "$id"
}

revise_preset() {
  local id=${1:-} key=${2:-} value=${3-} source temporary
  source=$(personal_preset_file "$id") || { die "only personal presets can be revised: $id"; return 1; }
  history_lock "$id" || return 1
  case $key in
    name|description) text_value_valid "$key" "$value" || { die "invalid $key text"; history_unlock; return 1; } ;;
    *) key_known "$key" || { die "unknown preset key: $key"; history_unlock; return 1; }
       valid "$key" "$value" || { die "invalid value for $key"; history_unlock; return 1; } ;;
  esac
  temporary=$(mktemp "$USER_PRESETS/.atelier-revise.XXXXXX") || { history_unlock; return 1; }
  cp "$source" "$temporary" || { rm -f "$temporary"; history_unlock; return 1; }
  write_preset_field "$temporary" "$key" "$value" || { rm -f "$temporary"; history_unlock; return 1; }
  validate "$temporary" || { rm -f "$temporary"; history_unlock; return 1; }
  history_snapshot "$id" "$source" || { rm -f "$temporary"; history_unlock; return 1; }
  mv "$temporary" "$source" || { rm -f "$temporary"; history_unlock; return 1; }
  history_unlock
  printf 'Updated %s (%s); previous version archived as %s.\n' "$id" "$key" "$HISTORY_VERSION"
  [ "$id" != "$(active)" ] || render
}

rollback_preset() {
  local id=${1:-} requested=${2:-} source dir version_number version archive temporary
  source=$(personal_preset_file "$id") || { die "only personal presets can be rolled back: $id"; return 1; }
  history_lock "$id" || return 1
  [[ $requested =~ ^[0-9]{1,6}$ ]] || { die 'version must be a number shown by atelier history'; history_unlock; return 1; }
  version_number=$((10#$requested))
  (( version_number > 0 )) || { die 'version must be greater than zero'; history_unlock; return 1; }
  printf -v version '%06d' "$version_number"
  dir="$HISTORY/$id"
  archive="$dir/$version.preset"
  [ -f "$archive" ] || { die "revision $version does not exist for $id"; history_unlock; return 1; }
  validate "$archive" || { die 'archived revision failed validation'; history_unlock; return 1; }
  temporary=$(mktemp "$USER_PRESETS/.atelier-rollback.XXXXXX") || { history_unlock; return 1; }
  cp "$archive" "$temporary" || { rm -f "$temporary"; history_unlock; return 1; }
  validate "$temporary" || { rm -f "$temporary"; history_unlock; return 1; }
  history_snapshot "$id" "$source" || { rm -f "$temporary"; history_unlock; return 1; }
  mv "$temporary" "$source" || { rm -f "$temporary"; history_unlock; return 1; }
  history_unlock
  printf 'Restored %s from revision %s; current version archived as %s.\n' "$id" "$version" "$HISTORY_VERSION"
  [ "$id" != "$(active)" ] || render
}
