# Portable configuration bundles. Imports are validated and merge-only.

BUNDLE_FORMAT=atelier-bundle-v1

bundle_stage() {
  mktemp -d "${TMPDIR:-/tmp}/atelier-bundle.XXXXXX"
}

bundle_copy_tree() {
  local source=$1 destination=$2 file
  [ -d "$source" ] || return 0
  mkdir -p "$destination" || return 1
  for file in "$source"/*; do
    [ -f "$file" ] || continue
    cp -p "$file" "$destination/" || return 1
  done
}

bundle_validate_profile_file() {
  local file=$1 available_presets=${2:-} line key value line_no=0
  local -A seen=()
  while IFS= read -r line || [ -n "$line" ]; do
    line_no=$((line_no + 1)); line=${line%$'\r'}
    [[ -z $line || $line == \#* ]] && continue
    [[ $line == *=* ]] || { die "invalid profile record at $file:$line_no"; return 1; }
    key=${line%%=*}; value=${line#*=}
    [[ -z ${seen[$key]+x} ]] || { die "duplicate profile field '$key' in $file"; return 1; }
    seen[$key]=1
    case $key in
      name) [[ $value =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || { die "invalid profile name in $file"; return 1; } ;;
      preset)
        [[ $value =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || { die "invalid profile preset in $file"; return 1; }
        if ! preset_file "$value" >/dev/null 2>&1 && { [ -z "$available_presets" ] || [ ! -f "$available_presets/presets/$value.preset" ]; }; then
          die "profile refers to an unavailable preset '$value' in $file"; return 1
        fi ;;
      terminal|shell) profile_value_valid "$key" "$value" || { die "invalid profile $key in $file"; return 1; } ;;
      *) die "unknown profile field '$key' in $file"; return 1 ;;
    esac
  done < "$file"
  for key in name preset terminal shell; do
    [[ -n ${seen[$key]+x} ]] || { die "missing profile field '$key' in $file"; return 1; }
  done
}

bundle_validate_override_file() {
  local file=$1 line key value line_no=0
  local -A seen=()
  while IFS= read -r line || [ -n "$line" ]; do
    line_no=$((line_no + 1)); line=${line%$'\r'}
    [[ -z $line || $line == \#* ]] && continue
    [[ $line == *=* ]] || { die "invalid override record at $file:$line_no"; return 1; }
    key=${line%%=*}; value=${line#*=}
    [[ -z ${seen[$key]+x} ]] || { die "duplicate override '$key' in $file"; return 1; }
    seen[$key]=1
    key_known "$key" && valid "$key" "$value" || { die "invalid override '$key' in $file"; return 1; }
  done < "$file"
}

bundle_validate_manifest() {
  local file=$1 line key value
  local -A seen=() expected=( [format]=1 [version]=1 [preset_count]=1 [profile_count]=1 [override_count]=1 )
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    [[ -z $line ]] && continue
    [[ $line == *=* ]] || { die 'malformed bundle manifest'; return 1; }
    key=${line%%=*}; value=${line#*=}
    [[ -n ${expected[$key]+x} ]] || { die "unknown bundle manifest field: $key"; return 1; }
    [[ -z ${seen[$key]+x} ]] || { die "duplicate bundle manifest field: $key"; return 1; }
    seen[$key]=1
    case $key in
      format) [[ $value == "$BUNDLE_FORMAT" ]] || { die 'unsupported bundle format'; return 1; } ;;
      version) [[ $value =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { die 'invalid bundle version'; return 1; } ;;
      *_count) [[ $value =~ ^[0-9]{1,4}$ ]] && (( 10#$value <= 1000 )) || { die "invalid bundle count: $key"; return 1; } ;;
    esac
  done < "$file"
  for key in "${!expected[@]}"; do
    [[ -n ${seen[$key]+x} ]] || { die "missing bundle manifest field: $key"; return 1; }
  done
}

bundle_validate_history_meta() {
  local file=$1 line key value found=0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    [[ -z $line ]] && continue
    [[ $line == created=* ]] || { die "invalid revision metadata: $file"; return 1; }
    (( found == 0 )) || { die "duplicate revision metadata: $file"; return 1; }
    value=${line#created=}
    [[ $value =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ || $value == unknown ]] || {
      die "invalid revision timestamp: $file"; return 1;
    }
    found=1
  done < "$file"
  (( found == 1 )) || { die "empty revision metadata: $file"; return 1; }
}

bundle_export() {
  local destination=${1:-} parent name stage archive file id status=0
  [ -n "$destination" ] || { die 'usage: atelier bundle export <file.tar.gz>'; return 1; }
  command -v tar >/dev/null 2>&1 || { die 'tar is required for portable bundles'; return 1; }
  [ ! -e "$destination" ] || { die "destination already exists: $destination"; return 1; }
  parent=$(dirname "$destination"); name=$(basename "$destination")
  [ -d "$parent" ] || { die "destination directory does not exist: $parent"; return 1; }
  stage=$(bundle_stage) || return 1
  archive=$(mktemp "$parent/.atelier-bundle.XXXXXX") || { rm -rf "$stage"; return 1; }
  mkdir -p "$stage/atelier-bundle"/{presets,profiles,overrides,history} || { rm -rf "$stage"; return 1; }

  for file in "$USER_PRESETS"/*.preset; do
    [ -f "$file" ] || continue
    validate "$file" >/dev/null || { die "cannot export invalid preset: ${file##*/}"; status=1; break; }
    cp -p "$file" "$stage/atelier-bundle/presets/" || { status=1; break; }
    id=${file##*/}; id=${id%.preset}
    if [ -d "$HISTORY/$id" ]; then
      bundle_copy_tree "$HISTORY/$id" "$stage/atelier-bundle/history/$id" || { status=1; break; }
    fi
  done

  if (( ! status )); then
    for file in "$PROFILES"/*.profile; do
      [ -f "$file" ] || continue
      bundle_validate_profile_file "$file" || { status=1; break; }
      id=${file##*/}; id=${id%.profile}
      cp -p "$file" "$stage/atelier-bundle/profiles/" || { status=1; break; }
    done
  fi

  if (( ! status )); then
    for file in "$OVERRIDES"/*.conf; do
      [ -f "$file" ] || continue
      bundle_validate_override_file "$file" || { status=1; break; }
      cp -p "$file" "$stage/atelier-bundle/overrides/" || { status=1; break; }
    done
  fi

  if (( ! status )); then
    {
      printf 'format=%s\n' "$BUNDLE_FORMAT"
      printf 'version=%s\n' "$VERSION"
      printf 'preset_count=%s\n' "$(find "$stage/atelier-bundle/presets" -type f -name '*.preset' | wc -l | tr -d ' ')"
      printf 'profile_count=%s\n' "$(find "$stage/atelier-bundle/profiles" -type f -name '*.profile' | wc -l | tr -d ' ')"
      printf 'override_count=%s\n' "$(find "$stage/atelier-bundle/overrides" -type f -name '*.conf' | wc -l | tr -d ' ')"
    } > "$stage/atelier-bundle/manifest.txt"
    if tar -czf "$archive" -C "$stage" atelier-bundle; then
      if atomic_publish_new "$archive" "$destination"; then
        printf 'Created portable bundle: %s\n' "$destination"
        printf 'Personal presets: %s · Profiles: %s · Overrides: %s\n' \
          "$(awk -F= '$1=="preset_count" {print $2}' "$stage/atelier-bundle/manifest.txt")" \
          "$(awk -F= '$1=="profile_count" {print $2}' "$stage/atelier-bundle/manifest.txt")" \
          "$(awk -F= '$1=="override_count" {print $2}' "$stage/atelier-bundle/manifest.txt")"
      else
        die "could not create destination (it may already exist): $destination"; status=1
      fi
    else
      die 'could not create bundle archive'; status=1
    fi
  fi
  rm -f "$archive"; rm -rf "$stage"
  return "$status"
}

bundle_path_allowed() {
  case $1 in
    atelier-bundle|atelier-bundle/|atelier-bundle/manifest.txt| \
    atelier-bundle/presets|atelier-bundle/profiles|atelier-bundle/overrides|atelier-bundle/history| \
    atelier-bundle/presets/|atelier-bundle/profiles/|atelier-bundle/overrides/|atelier-bundle/history/) return 0 ;;
  esac
  [[ $1 =~ ^atelier-bundle/presets/[a-z0-9][a-z0-9-]{0,47}\.preset$ ]] && return 0
  [[ $1 =~ ^atelier-bundle/profiles/[a-z0-9][a-z0-9-]{0,47}\.profile$ ]] && return 0
  [[ $1 =~ ^atelier-bundle/overrides/[a-z0-9][a-z0-9-]{0,47}\.conf$ ]] && return 0
  [[ $1 =~ ^atelier-bundle/history/[a-z0-9][a-z0-9-]{0,47}/?$ ]] && return 0
  [[ $1 =~ ^atelier-bundle/history/[a-z0-9][a-z0-9-]{0,47}/[0-9]{6}\.(preset|meta)$ ]] && return 0
  return 1
}

bundle_inspect() {
  local archive=${1:-} stage manifest path verbose size expanded count=0 presets=0 profiles=0 overrides=0
  [ -f "$archive" ] || { die "no bundle file: $archive"; return 1; }
  command -v tar >/dev/null 2>&1 && command -v gzip >/dev/null 2>&1 || { die 'tar and gzip are required to inspect bundles'; return 1; }
  size=$(wc -c < "$archive" | tr -d ' ')
  (( size <= 26214400 )) || { die 'bundle exceeds the 25 MB compressed size limit'; return 1; }
  expanded=$(gzip -dc "$archive" 2>/dev/null | head -c 52428801 | wc -c | tr -d ' ')
  [[ $expanded =~ ^[0-9]+$ ]] && (( expanded <= 52428800 )) || { die 'bundle exceeds the 50 MB uncompressed archive limit'; return 1; }
  stage=$(bundle_stage) || return 1
  local -A inspect_paths=()
  local listing
  listing=$(tar -tzf "$archive" 2>/dev/null) || { rm -rf "$stage"; die 'not a readable Atelier bundle'; return 1; }
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    count=$((count + 1))
    (( count <= 1000 )) || { rm -rf "$stage"; die 'bundle contains too many entries'; return 1; }
    bundle_path_allowed "$path" || { rm -rf "$stage"; die "bundle contains an unsupported path: $path"; return 1; }
    [[ -z ${inspect_paths[$path]+x} ]] || { rm -rf "$stage"; die "bundle contains a duplicate path: $path"; return 1; }
    inspect_paths[$path]=1
    case $path in
      atelier-bundle/presets/*.preset) presets=$((presets + 1)) ;;
      atelier-bundle/profiles/*.profile) profiles=$((profiles + 1)) ;;
      atelier-bundle/overrides/*.conf) overrides=$((overrides + 1)) ;;
    esac
  done <<< "$listing"
  verbose=$(tar -tvzf "$archive" 2>/dev/null) || { rm -rf "$stage"; die 'cannot inspect archive entries'; return 1; }
  while IFS= read -r path; do
    case ${path:0:1} in d|-) ;; *) rm -rf "$stage"; die 'bundle may contain only regular files and directories'; return 1 ;; esac
  done <<< "$verbose"
  if ! tar -xOzf "$archive" atelier-bundle/manifest.txt > "$stage/manifest.txt" 2>/dev/null; then
    rm -rf "$stage"; die 'not a readable Atelier bundle'; return 1
  fi
  manifest="$stage/manifest.txt"
  if ! bundle_validate_manifest "$manifest"; then
    rm -rf "$stage"; return 1
  fi
  [ "$presets" = "$(read_key "$manifest" preset_count)" ] &&
    [ "$profiles" = "$(read_key "$manifest" profile_count)" ] &&
    [ "$overrides" = "$(read_key "$manifest" override_count)" ] || {
      rm -rf "$stage"; die 'bundle manifest counts do not match its contents'; return 1;
    }
  printf 'Atelier bundle\nFormat:   %s\nVersion:  %s\nPresets:  %s\nProfiles: %s\nOverrides: %s\n' \
    "$BUNDLE_FORMAT" "$(read_key "$manifest" version)" "$(read_key "$manifest" preset_count)" \
    "$(read_key "$manifest" profile_count)" "$(read_key "$manifest" override_count)"
  rm -rf "$stage"
}

bundle_import() {
  local archive=${1:-} stage list verbose path file id key value source target moved_file preset
  local -A seen_paths=()
  local -a moved=()
  [ -f "$archive" ] || { die "no bundle file: $archive"; return 1; }
  command -v tar >/dev/null 2>&1 || { die 'tar is required to import bundles'; return 1; }
  local archive_size
  archive_size=$(wc -c < "$archive" | tr -d ' ')
  (( archive_size <= 26214400 )) || { die 'bundle exceeds the 25 MB compressed size limit'; return 1; }
  command -v gzip >/dev/null 2>&1 || { die 'gzip is required to import bundles'; return 1; }
  local expanded_archive_size
  expanded_archive_size=$(gzip -dc "$archive" 2>/dev/null | head -c 52428801 | wc -c | tr -d ' ')
  [[ $expanded_archive_size =~ ^[0-9]+$ ]] && (( expanded_archive_size <= 52428800 )) || {
    die 'bundle exceeds the 50 MB uncompressed archive limit'; return 1;
  }
  stage=$(bundle_stage) || return 1

  list=$(tar -tzf "$archive" 2>/dev/null) || { rm -rf "$stage"; die 'invalid or unreadable archive'; return 1; }
  local count=0
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    count=$((count + 1))
    (( count <= 1000 )) || { rm -rf "$stage"; die 'bundle contains too many entries'; return 1; }
    bundle_path_allowed "$path" || { rm -rf "$stage"; die "bundle contains an unsupported path: $path"; return 1; }
    [[ -z ${seen_paths[$path]+x} ]] || { rm -rf "$stage"; die "bundle contains a duplicate path: $path"; return 1; }
    seen_paths[$path]=1
  done <<< "$list"
  grep -Fqx 'atelier-bundle/manifest.txt' <<< "$list" || { rm -rf "$stage"; die 'bundle manifest is missing'; return 1; }

  verbose=$(tar -tvzf "$archive" 2>/dev/null) || { rm -rf "$stage"; die 'cannot inspect archive entries'; return 1; }
  while IFS= read -r path; do
    case ${path:0:1} in d|-) ;; *) rm -rf "$stage"; die 'bundle may contain only regular files and directories'; return 1 ;; esac
  done <<< "$verbose"

  if ! tar -xzf "$archive" -C "$stage" 2>/dev/null; then
    rm -rf "$stage"; die 'could not extract bundle'; return 1
  fi
  local bundle="$stage/atelier-bundle" manifest
  manifest="$bundle/manifest.txt"
  if [ ! -f "$manifest" ] || ! bundle_validate_manifest "$manifest"; then
    rm -rf "$stage"; die 'unsupported or malformed bundle manifest'; return 1
  fi

  local actual_presets actual_profiles actual_overrides
  actual_presets=$(find "$bundle/presets" -type f -name '*.preset' | wc -l | tr -d ' ')
  actual_profiles=$(find "$bundle/profiles" -type f -name '*.profile' | wc -l | tr -d ' ')
  actual_overrides=$(find "$bundle/overrides" -type f -name '*.conf' | wc -l | tr -d ' ')
  [ "$actual_presets" = "$(read_key "$manifest" preset_count)" ] &&
    [ "$actual_profiles" = "$(read_key "$manifest" profile_count)" ] &&
    [ "$actual_overrides" = "$(read_key "$manifest" override_count)" ] || {
      rm -rf "$stage"; die 'bundle manifest counts do not match its contents'; return 1;
    }

  local total_size
  total_size=$(find "$bundle" -type f -exec wc -c {} + | awk '{s+=$1} END {print s+0}')
  (( total_size <= 52428800 )) || { rm -rf "$stage"; die 'bundle expands beyond the 50 MB safety limit'; return 1; }

  for file in "$bundle/presets"/*.preset; do
    [ -f "$file" ] || continue
    validate "$file" >/dev/null || { rm -rf "$stage"; die "bundle contains an invalid preset: ${file##*/}"; return 1; }
    id=${file##*/}; id=${id%.preset}
    [ ! -e "$USER_PRESETS/$id.preset" ] && ! [ -f "$ROOT/presets/$id.preset" ] || {
      rm -rf "$stage"; die "preset already exists: $id (nothing was imported)"; return 1;
    }
  done
  for file in "$bundle/profiles"/*.profile; do
    [ -f "$file" ] || continue
    bundle_validate_profile_file "$file" "$bundle" || { rm -rf "$stage"; return 1; }
    id=${file##*/}; id=${id%.profile}
    [ "$(read_key "$file" name)" = "$id" ] || { rm -rf "$stage"; die "profile filename and name do not match: $id"; return 1; }
    [ ! -e "$PROFILES/$id.profile" ] || { rm -rf "$stage"; die "profile already exists: $id (nothing was imported)"; return 1; }
    preset=$(read_key "$file" preset)
    preset_file "$preset" >/dev/null 2>&1 || [ -f "$bundle/presets/$preset.preset" ] || {
      rm -rf "$stage"; die "profile '$id' refers to missing preset '$preset'"; return 1;
    }
  done
  for file in "$bundle/overrides"/*.conf; do
    [ -f "$file" ] || continue
    bundle_validate_override_file "$file" || { rm -rf "$stage"; return 1; }
    id=${file##*/}; id=${id%.conf}
    [ ! -e "$OVERRIDES/$id.conf" ] || { rm -rf "$stage"; die "overrides already exist for '$id' (nothing was imported)"; return 1; }
    preset_file "$id" >/dev/null 2>&1 || [ -f "$bundle/presets/$id.preset" ] || {
      rm -rf "$stage"; die "overrides refer to missing preset '$id'"; return 1;
    }
  done
  for file in "$bundle/history"/*/*.meta; do
    [ -f "$file" ] || continue
    bundle_validate_history_meta "$file" || { rm -rf "$stage"; return 1; }
  done
  for file in "$bundle/history"/*/*.preset; do
    [ -f "$file" ] || continue
    id=$(basename "$(dirname "$file")")
    [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || { rm -rf "$stage"; die 'invalid history preset ID'; return 1; }
    validate "$file" >/dev/null || { rm -rf "$stage"; die "invalid revision in history for '$id'"; return 1; }
    [ -f "$bundle/presets/$id.preset" ] || { rm -rf "$stage"; die "history has no matching personal preset '$id'"; return 1; }
    [ ! -e "$HISTORY/$id" ] || { rm -rf "$stage"; die "revision history already exists for '$id' (nothing was imported)"; return 1; }
  done

  # Preflight passed. Track each installed file so a write failure can be rolled back.
  mkdir -p "$USER_PRESETS" "$PROFILES" "$OVERRIDES" "$HISTORY" || { rm -rf "$stage"; return 1; }
  for source in "$bundle/presets"/*.preset; do
    [ -f "$source" ] || continue; target="$USER_PRESETS/${source##*/}"
    if cp -p "$source" "$target"; then moved+=("$target"); else break; fi
  done
  if [ "${#moved[@]}" -eq "$(find "$bundle/presets" -type f -name '*.preset' | wc -l | tr -d ' ')" ]; then
    for source in "$bundle/profiles"/*.profile; do
      [ -f "$source" ] || continue; target="$PROFILES/${source##*/}"
      if cp -p "$source" "$target"; then moved+=("$target"); else break; fi
    done
  fi
  if [ "${#moved[@]}" -eq "$(( $(find "$bundle/presets" -type f -name '*.preset' | wc -l) + $(find "$bundle/profiles" -type f -name '*.profile' | wc -l) ))" ]; then
    for source in "$bundle/overrides"/*.conf; do
      [ -f "$source" ] || continue; target="$OVERRIDES/${source##*/}"
      if cp -p "$source" "$target"; then moved+=("$target"); else break; fi
    done
  fi
  local expected
  expected=$(( $(find "$bundle/presets" -type f -name '*.preset' | wc -l) + $(find "$bundle/profiles" -type f -name '*.profile' | wc -l) + $(find "$bundle/overrides" -type f -name '*.conf' | wc -l) ))
  if [ "${#moved[@]}" -eq "$expected" ]; then
    for source in "$bundle/history"/*; do
      [ -d "$source" ] || continue; id=${source##*/}; target="$HISTORY/$id"
      if cp -R "$source" "$target"; then moved+=("$target"); else break; fi
    done
  fi
  local history_count=0 history_entry
  for history_entry in "$bundle/history"/*; do
    [ -d "$history_entry" ] && history_count=$((history_count + 1))
  done
  if [ "${#moved[@]}" -ne "$(( expected + history_count ))" ]; then
    for moved_file in "${moved[@]}"; do rm -rf "$moved_file"; done
    rm -rf "$stage"; die 'import failed while writing files; the partial import was rolled back'; return 1
  fi
  printf 'Imported bundle into %s\n' "$CONF"
  printf 'Personal presets: %s · Profiles: %s · Overrides: %s\n' \
    "$(find "$bundle/presets" -type f -name '*.preset' | wc -l | tr -d ' ')" \
    "$(find "$bundle/profiles" -type f -name '*.profile' | wc -l | tr -d ' ')" \
    "$(find "$bundle/overrides" -type f -name '*.conf' | wc -l | tr -d ' ')"
  echo 'Existing settings and the active preset were left unchanged.'
  rm -rf "$stage"
}

bundle_command() {
  local action=${1:-}; shift || true
  case $action in
    export) bundle_export "${1:-}" ;;
    inspect) bundle_inspect "${1:-}" ;;
    import) bundle_import "${1:-}" ;;
    *) die 'usage: atelier bundle export|inspect|import <file.tar.gz>' ;;
  esac
}
