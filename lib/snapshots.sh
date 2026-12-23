# Transactional snapshots for Atelier's personal configuration library.

SNAPSHOT_FORMAT=atelier-snapshot-v1

snapshot_name_valid() {
  [[ ${1:-} =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]]
}

snapshot_archive_path() {
  snapshot_name_valid "${1:-}" || return 1
  printf '%s/%s.tar.gz' "$SNAPSHOTS" "$1"
}

snapshot_tree_safe() {
  local root=$1 item
  [ -d "$root" ] || return 0
  [ ! -L "$root" ] || { die "symbolic-link configuration directory is not supported: $root"; return 1; }
  while IFS= read -r -d '' item; do
    [ "$item" = "$root" ] && continue
    if [ -L "$item" ] || { [ ! -f "$item" ] && [ ! -d "$item" ]; }; then
      die "unsupported file in configuration tree: $item"
      return 1
    fi
    case $item in */.lock|*/.lock/*) die 'a revision is in progress; retry the snapshot after it completes'; return 1 ;; esac
  done < <(find "$root" -print0)
}

snapshot_manifest_validate() {
  local file=$1 line key value
  local -A seen=() expected=( [format]=1 [version]=1 [created]=1 [active]=1 [preset_count]=1 [profile_count]=1 [override_count]=1 [revision_count]=1 )
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    [[ -z $line ]] && continue
    [[ $line == *=* ]] || { die 'malformed snapshot manifest'; return 1; }
    key=${line%%=*}; value=${line#*=}
    [[ -n ${expected[$key]+x} ]] || { die "unknown snapshot manifest field: $key"; return 1; }
    [[ -z ${seen[$key]+x} ]] || { die "duplicate snapshot manifest field: $key"; return 1; }
    seen[$key]=1
    case $key in
      format) [[ $value == "$SNAPSHOT_FORMAT" ]] || { die 'unsupported snapshot format'; return 1; } ;;
      version) [[ $value =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { die 'invalid snapshot version'; return 1; } ;;
      created) [[ $value =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || { die 'invalid snapshot timestamp'; return 1; } ;;
      active) [[ -z $value || $value =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || { die 'invalid active preset in snapshot'; return 1; } ;;
      *_count) [[ $value =~ ^[0-9]{1,4}$ ]] && (( 10#$value <= 1000 )) || { die "invalid snapshot count: $key"; return 1; } ;;
    esac
  done < "$file"
  for key in "${!expected[@]}"; do
    [[ -n ${seen[$key]+x} ]] || { die "missing snapshot manifest field: $key"; return 1; }
  done
}

snapshot_path_allowed() {
  case $1 in
    atelier-snapshot|atelier-snapshot/|atelier-snapshot/manifest.txt| \
    atelier-snapshot/presets|atelier-snapshot/profiles|atelier-snapshot/overrides|atelier-snapshot/history| \
    atelier-snapshot/presets/|atelier-snapshot/profiles/|atelier-snapshot/overrides/|atelier-snapshot/history/) return 0 ;;
  esac
  [[ $1 =~ ^atelier-snapshot/presets/[a-z0-9][a-z0-9-]{0,47}\.preset$ ]] && return 0
  [[ $1 =~ ^atelier-snapshot/profiles/[a-z0-9][a-z0-9-]{0,47}\.profile$ ]] && return 0
  [[ $1 =~ ^atelier-snapshot/overrides/[a-z0-9][a-z0-9-]{0,47}\.conf$ ]] && return 0
  [[ $1 =~ ^atelier-snapshot/history/[a-z0-9][a-z0-9-]{0,47}/?$ ]] && return 0
  [[ $1 =~ ^atelier-snapshot/history/[a-z0-9][a-z0-9-]{0,47}/[0-9]{6}\.(preset|meta)$ ]] && return 0
  return 1
}

snapshot_archive_preflight() {
  local archive=$1 list verbose path count=0 line type expanded size
  local -A seen=()
  [ -f "$archive" ] && [ ! -L "$archive" ] || { die "no regular snapshot archive: $archive"; return 1; }
  command -v tar >/dev/null 2>&1 && command -v gzip >/dev/null 2>&1 || { die 'tar and gzip are required for snapshots'; return 1; }
  size=$(wc -c < "$archive" | tr -d ' ')
  (( size <= 26214400 )) || { die 'snapshot exceeds the 25 MB compressed size limit'; return 1; }
  expanded=$(gzip -dc "$archive" 2>/dev/null | head -c 52428801 | wc -c | tr -d ' ')
  [[ $expanded =~ ^[0-9]+$ ]] && (( expanded <= 52428800 )) || { die 'snapshot exceeds the 50 MB expanded size limit'; return 1; }
  list=$(tar -tzf "$archive" 2>/dev/null) || { die 'snapshot archive is unreadable'; return 1; }
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    count=$((count + 1))
    (( count <= 3000 )) || { die 'snapshot contains too many entries'; return 1; }
    snapshot_path_allowed "$path" || { die "snapshot contains an unsupported path: $path"; return 1; }
    [[ -z ${seen[$path]+x} ]] || { die "snapshot contains a duplicate path: $path"; return 1; }
    seen[$path]=1
  done <<< "$list"
  grep -Fqx 'atelier-snapshot/manifest.txt' <<< "$list" || { die 'snapshot manifest is missing'; return 1; }
  verbose=$(tar -tvzf "$archive" 2>/dev/null) || { die 'cannot inspect snapshot entries'; return 1; }
  while IFS= read -r line; do
    type=${line:0:1}
    case $type in d|-) ;; *) die 'snapshot may contain only regular files and directories'; return 1 ;; esac
  done <<< "$verbose"
}

snapshot_validate_contents() {
  local root=$1 file id active_id=$2 profile_preset revision
  local -a dirs=(presets profiles overrides history)
  for directory in "${dirs[@]}"; do
    [ -d "$root/$directory" ] && [ ! -L "$root/$directory" ] || {
      die "snapshot is missing a required data directory: $directory"; return 1;
    }
  done
  local actual_presets actual_profiles actual_overrides actual_revisions
  actual_presets=$(find "$root/presets" -type f -name '*.preset' | wc -l | tr -d ' ')
  actual_profiles=$(find "$root/profiles" -type f -name '*.profile' | wc -l | tr -d ' ')
  actual_overrides=$(find "$root/overrides" -type f -name '*.conf' | wc -l | tr -d ' ')
  actual_revisions=$(find "$root/history" -type f -name '*.preset' | wc -l | tr -d ' ')
  [ "$actual_presets" = "$(read_key "$root/manifest.txt" preset_count)" ] &&
    [ "$actual_profiles" = "$(read_key "$root/manifest.txt" profile_count)" ] &&
    [ "$actual_overrides" = "$(read_key "$root/manifest.txt" override_count)" ] &&
    [ "$actual_revisions" = "$(read_key "$root/manifest.txt" revision_count)" ] || {
      die 'snapshot manifest counts do not match its contents'; return 1;
    }

  for file in "$root/presets"/*.preset; do
    [ -f "$file" ] || continue
    validate "$file" >/dev/null || { die "invalid preset in snapshot: ${file##*/}"; return 1; }
  done
  for file in "$root/profiles"/*.profile; do
    [ -f "$file" ] || continue
    bundle_validate_profile_file "$file" "$root" || return 1
    id=${file##*/}; id=${id%.profile}
    [ "$(read_key "$file" name)" = "$id" ] || { die "profile filename and ID do not match: $id"; return 1; }
    profile_preset=$(read_key "$file" preset)
    [ -f "$root/presets/$profile_preset.preset" ] || [ -f "$ROOT/presets/$profile_preset.preset" ] || {
      die "profile '$id' refers to preset '$profile_preset' which is absent from the snapshot"; return 1;
    }
  done
  for file in "$root/overrides"/*.conf; do
    [ -f "$file" ] || continue
    bundle_validate_override_file "$file" || return 1
    id=${file##*/}; id=${id%.conf}
    [ -f "$root/presets/$id.preset" ] || [ -f "$ROOT/presets/$id.preset" ] || {
      die "overrides refer to preset '$id' which is absent from the snapshot"; return 1;
    }
  done
  for file in "$root/history"/*/*.meta; do
    [ -f "$file" ] || continue
    bundle_validate_history_meta "$file" || return 1
  done
  for file in "$root/history"/*/*.preset; do
    [ -f "$file" ] || continue
    id=$(basename "$(dirname "$file")")
    [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || { die 'invalid history preset ID'; return 1; }
    validate "$file" >/dev/null || { die "invalid revision for '$id'"; return 1; }
    revision=${file##*/}; revision=${revision%.preset}
    [[ $revision =~ ^[0-9]{6}$ ]] && [ -f "$root/history/$id/$revision.meta" ] || {
      die "revision metadata is missing for '$id/$revision'"; return 1;
    }
    [ -f "$root/presets/$id.preset" ] || { die "history has no matching personal preset '$id'"; return 1; }
  done
  for file in "$root/history"/*/*.meta; do
    [ -f "$file" ] || continue
    revision=${file##*/}; revision=${revision%.meta}; id=$(basename "$(dirname "$file")")
    [ -f "$root/history/$id/$revision.preset" ] || { die "orphan revision metadata for '$id/$revision'"; return 1; }
  done
  if [ -n "$active_id" ]; then
    [ -f "$root/presets/$active_id.preset" ] || [ -f "$ROOT/presets/$active_id.preset" ] || {
      die "active preset '$active_id' is not available in the snapshot"; return 1;
    }
  fi
}

snapshot_create() {
  local name=${1:-} destination stage temporary active_id file id status=0 created
  snapshot_name_valid "$name" || { die 'snapshot name must be 1–48 lowercase letters, numbers or hyphens'; return 1; }
  mkdir -p "$SNAPSHOTS" || return 1
  destination=$(snapshot_archive_path "$name") || return 1
  [ ! -e "$destination" ] && [ ! -L "$destination" ] || { die "snapshot already exists: $name"; return 1; }
  for file in "$USER_PRESETS" "$PROFILES" "$OVERRIDES" "$HISTORY"; do
    snapshot_tree_safe "$file" || return 1
  done
  stage=$(mktemp -d "${TMPDIR:-/tmp}/atelier-snapshot.XXXXXX") || return 1
  temporary=$(mktemp "$SNAPSHOTS/.atelier-snapshot.XXXXXX") || { rm -rf "$stage"; return 1; }
  mkdir -p "$stage/atelier-snapshot"/{presets,profiles,overrides,history} || status=1
  for id in presets profiles overrides history; do
    if [ -d "$CONF/$id" ]; then
      cp -R "$CONF/$id/." "$stage/atelier-snapshot/$id/" || { status=1; break; }
    fi
  done
  active_id=$(active)
  created=$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || printf '1970-01-01T00:00:00Z')
  if (( ! status )); then
    {
      printf 'format=%s\nversion=%s\ncreated=%s\nactive=%s\n' "$SNAPSHOT_FORMAT" "$VERSION" "$created" "$active_id"
      printf 'preset_count=%s\n' "$(find "$stage/atelier-snapshot/presets" -type f -name '*.preset' | wc -l | tr -d ' ')"
      printf 'profile_count=%s\n' "$(find "$stage/atelier-snapshot/profiles" -type f -name '*.profile' | wc -l | tr -d ' ')"
      printf 'override_count=%s\n' "$(find "$stage/atelier-snapshot/overrides" -type f -name '*.conf' | wc -l | tr -d ' ')"
      printf 'revision_count=%s\n' "$(find "$stage/atelier-snapshot/history" -type f -name '*.preset' | wc -l | tr -d ' ')"
    } > "$stage/atelier-snapshot/manifest.txt"
    if ! snapshot_manifest_validate "$stage/atelier-snapshot/manifest.txt" ||
       ! snapshot_validate_contents "$stage/atelier-snapshot" "$active_id"; then
      status=1
    fi
    if (( ! status )) && tar -czf "$temporary" -C "$stage" atelier-snapshot &&
       snapshot_archive_preflight "$temporary" && atomic_publish_new "$temporary" "$destination"; then
      printf 'Created snapshot: %s\n' "$name"
      printf 'Active preset: %s · Personal presets: %s · Profiles: %s\n' \
        "${active_id:-none}" \
        "$(find "$stage/atelier-snapshot/presets" -type f -name '*.preset' | wc -l | tr -d ' ')" \
        "$(find "$stage/atelier-snapshot/profiles" -type f -name '*.profile' | wc -l | tr -d ' ')"
    else
      die 'could not publish snapshot'; status=1
    fi
  fi
  rm -f "$temporary"; rm -rf "$stage"
  return "$status"
}

snapshot_inspect() {
  local name=${1:-} archive stage manifest active_id
  archive=$(snapshot_archive_path "$name") || { die 'invalid snapshot name'; return 1; }
  snapshot_archive_preflight "$archive" || return 1
  stage=$(mktemp -d "${TMPDIR:-/tmp}/atelier-snapshot-inspect.XXXXXX") || return 1
  if ! tar -xzf "$archive" -C "$stage" 2>/dev/null; then rm -rf "$stage"; die 'could not extract snapshot'; return 1; fi
  manifest="$stage/atelier-snapshot/manifest.txt"
  if ! snapshot_manifest_validate "$manifest"; then rm -rf "$stage"; return 1; fi
  active_id=$(read_key "$manifest" active)
  if ! snapshot_validate_contents "$stage/atelier-snapshot" "$active_id"; then rm -rf "$stage"; return 1; fi
  printf 'Atelier snapshot\nName:      %s\nCreated:   %s\nVersion:   %s\nActive:    %s\nPresets:   %s\nProfiles:  %s\nOverrides: %s\nRevisions: %s\n' \
    "$name" "$(read_key "$manifest" created)" "$(read_key "$manifest" version)" "${active_id:-none}" \
    "$(read_key "$manifest" preset_count)" "$(read_key "$manifest" profile_count)" \
    "$(read_key "$manifest" override_count)" "$(read_key "$manifest" revision_count)"
  rm -rf "$stage"
}

snapshot_list() {
  local archive name created size
  mkdir -p "$SNAPSHOTS" || return 1
  printf '%-22s %-22s %10s\n' 'SNAPSHOT' 'CREATED (UTC)' 'SIZE'
  for archive in "$SNAPSHOTS"/*.tar.gz; do
    [ -f "$archive" ] && [ ! -L "$archive" ] || continue
    name=${archive##*/}; name=${name%.tar.gz}
    created=$(tar -xOzf "$archive" atelier-snapshot/manifest.txt 2>/dev/null | awk -F= '$1=="created" {print $2; exit}')
    [ -n "$created" ] || created=invalid
    size=$(wc -c < "$archive" | tr -d ' ')
    printf '%-22s %-22s %7s B\n' "$name" "$created" "$size"
  done
}

snapshot_delete() {
  local name=${1:-} archive
  archive=$(snapshot_archive_path "$name") || { die 'invalid snapshot name'; return 1; }
  [ -f "$archive" ] && [ ! -L "$archive" ] || { die "snapshot does not exist: $name"; return 1; }
  rm -f "$archive" || return 1
  printf 'Deleted snapshot: %s\n' "$name"
}

snapshot_restore() {
  local name=${1:-} confirmation=${2:-} archive stage root manifest active_id directory backup_name had_active=0 status=0 item
  local -a directories=(presets profiles overrides history) backed=() installed=()
  [ "$confirmation" = --yes ] || { die 'restore replaces your personal presets, profiles, overrides and revision history; repeat with --yes'; return 1; }
  archive=$(snapshot_archive_path "$name") || { die 'invalid snapshot name'; return 1; }
  snapshot_archive_preflight "$archive" || return 1
  stage=$(mktemp -d "$CONF/.atelier-snapshot-restore.XXXXXX") || return 1
  mkdir -p "$stage/backup" || { rm -rf "$stage"; return 1; }
  if ! tar -xzf "$archive" -C "$stage" 2>/dev/null; then rm -rf "$stage"; die 'could not extract snapshot'; return 1; fi
  root="$stage/atelier-snapshot"; manifest="$root/manifest.txt"
  if ! snapshot_manifest_validate "$manifest"; then rm -rf "$stage"; return 1; fi
  active_id=$(read_key "$manifest" active)
  if ! snapshot_validate_contents "$root" "$active_id"; then rm -rf "$stage"; return 1; fi
  for directory in "${directories[@]}"; do
    [ ! -L "$CONF/$directory" ] || { rm -rf "$stage"; die "configuration directory is a symbolic link: $directory"; return 1; }
  done
  if [ -L "$CONF/active" ] || { [ -e "$CONF/active" ] && [ ! -f "$CONF/active" ]; }; then
    rm -rf "$stage"; die 'active selection is not a regular file'; return 1
  fi
  backup_name="before-restore-$(date -u '+%Y%m%d-%H%M%S')"
  snapshot_name_valid "$backup_name" || backup_name="before-restore-$BASHPID"
  if [ -e "$SNAPSHOTS/$backup_name.tar.gz" ]; then backup_name="$backup_name-$BASHPID"; fi
  snapshot_create "$backup_name" >/dev/null || { rm -rf "$stage"; die 'could not create the automatic pre-restore snapshot'; return 1; }

  mkdir -p "$stage/backup" || status=1
  if (( ! status )) && [ -f "$CONF/active" ]; then
    mv "$CONF/active" "$stage/backup/active" && had_active=1 || status=1
  fi
  for directory in "${directories[@]}"; do
    if (( status )); then break; fi
    if [ -d "$CONF/$directory" ]; then
      if mv "$CONF/$directory" "$stage/backup/$directory"; then backed+=("$directory"); else status=1; break; fi
    fi
  done
  for directory in "${directories[@]}"; do
    if (( status )); then break; fi
    if mv "$root/$directory" "$CONF/$directory"; then installed+=("$directory"); else status=1; break; fi
  done
  if (( ! status )) && [ -n "$active_id" ]; then
    printf '%s\n' "$active_id" > "$stage/new-active" && mv "$stage/new-active" "$CONF/active" || status=1
  fi
  if (( status )); then
    for item in "${installed[@]}"; do rm -rf "$CONF/$item"; done
    for item in "${backed[@]}"; do [ ! -e "$stage/backup/$item" ] || mv "$stage/backup/$item" "$CONF/$item"; done
    [ "$had_active" -eq 0 ] || mv "$stage/backup/active" "$CONF/active"
    rm -rf "$stage"
    die 'snapshot restore failed; the previous configuration was put back'
    return 1
  fi
  if [ -n "$active_id" ]; then
    render || printf 'Warning: snapshot restored, but the terminal could not be refreshed. Run: atelier use %s\n' "$active_id" >&2
  else
    clean_all_rc
    rm -f "$CONF/active" "$STATE/look.esc" "$CONF/apply" \
      "$CONF/prompt.bash" "$CONF/prompt.zsh" "$CONF/prompt.fish" "$CONF/starship.toml"
  fi
  printf 'Restored snapshot: %s\n' "$name"
  [ -z "$backup_name" ] || printf 'Safety copy: %s\n' "$backup_name"
  rm -rf "$stage"
}

snapshot_studio() {
  local name action confirmation item
  local -a names=()
  while menu 'Configuration snapshots' 'List snapshots' 'Inspect a snapshot' 'Create snapshot' 'Restore snapshot' 'Delete snapshot' 'Back'; do
    action=$CHOICE
    case $action in
      0) clear; snapshot_list; pause ;;
      1) mapfile -t names < <(for item in "$SNAPSHOTS"/*.tar.gz; do [ -f "$item" ] && basename "$item" .tar.gz; done)
         (( ${#names[@]} )) || { echo 'No snapshots are available.'; pause; continue; }
         menu 'Choose snapshot to inspect' "${names[@]}" || continue
         clear; snapshot_inspect "${names[CHOICE]}"; pause ;;
      2) echo; read -r -p 'Snapshot name: ' name; [ -n "$name" ] && snapshot_create "$name"; pause ;;
      3) mapfile -t names < <(for item in "$SNAPSHOTS"/*.tar.gz; do [ -f "$item" ] && basename "$item" .tar.gz; done)
         (( ${#names[@]} )) || { echo 'No snapshots are available.'; pause; continue; }
         menu 'Choose snapshot to restore' "${names[@]}" || continue
         name=${names[CHOICE]}; echo "This replaces your personal preset library, profiles, overrides and revision history."
         read -r -p "Type restore to confirm '$name': " confirmation
         [ "$confirmation" = restore ] && snapshot_restore "$name" --yes || echo 'Restore cancelled.'
         pause ;;
      4) mapfile -t names < <(for item in "$SNAPSHOTS"/*.tar.gz; do [ -f "$item" ] && basename "$item" .tar.gz; done)
         (( ${#names[@]} )) || { echo 'No snapshots are available.'; pause; continue; }
         menu 'Choose snapshot to delete' "${names[@]}" || continue
         name=${names[CHOICE]}; read -r -p "Type delete to remove '$name': " confirmation
         [ "$confirmation" = delete ] && snapshot_delete "$name" || echo 'Deletion cancelled.'
         pause ;;
      5) return ;;
    esac
  done
}

snapshot_command() {
  local action=${1:-}; shift || true
  case $action in
    list) snapshot_list ;;
    create) snapshot_create "${1:-}" ;;
    inspect|show) snapshot_inspect "${1:-}" ;;
    restore) snapshot_restore "${1:-}" "${2:-}" ;;
    delete|remove) snapshot_delete "${1:-}" ;;
    *) die 'usage: atelier snapshot list|create|inspect|restore|delete ...'; return 1 ;;
  esac
}
