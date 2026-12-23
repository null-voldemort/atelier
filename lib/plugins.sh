# Local extensions with explicit activation and a versioned, data-only manifest.

PLUGIN_API_VERSION=1
PLUGIN_MAX_MANIFEST_BYTES=16384
PLUGIN_MAX_ENTRY_BYTES=524288
PLUGIN_MAX_TOTAL_BYTES=1048576

plugin_id_valid() {
  [[ ${1:-} =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]]
}

plugin_directory() {
  local id=${1:-}
  plugin_id_valid "$id" || return 1
  [ -d "$PLUGINS/$id" ] && [ ! -L "$PLUGINS/$id" ] || return 1
  printf '%s\n' "$PLUGINS/$id"
}

plugin_manifest_read() {
  local directory=$1 manifest="$1/plugin.ini" line key value line_no=0 total=0 file
  local -A fields=()
  [ -d "$directory" ] && [ ! -L "$directory" ] || { die 'plugin directory must be a real directory'; return 1; }
  [ -f "$manifest" ] && [ ! -L "$manifest" ] || { die 'plugin.ini is missing or is not a regular file'; return 1; }
  total=$(wc -c < "$manifest" | tr -d ' ')
  (( total <= PLUGIN_MAX_MANIFEST_BYTES )) || { die 'plugin manifest is too large'; return 1; }
  while IFS= read -r line || [ -n "$line" ]; do
    line_no=$((line_no + 1)); line=${line%$'\r'}
    [[ -z $line || $line == \#* ]] && continue
    [[ $line == *=* ]] || { die "invalid plugin manifest record at line $line_no"; return 1; }
    key=${line%%=*}; value=${line#*=}
    [[ $key =~ ^[a-z_]+$ ]] || { die "invalid plugin manifest key at line $line_no"; return 1; }
    [[ -z ${fields[$key]+x} ]] || { die "duplicate plugin manifest field: $key"; return 1; }
    case $key in
      id|name|version|api_version|description|entry_bash|entry_powershell) fields[$key]=$value ;;
      *) die "unknown plugin manifest field: $key"; return 1 ;;
    esac
  done < "$manifest"

  for key in id name version api_version; do
    [[ -n ${fields[$key]+x} ]] || { die "missing plugin manifest field: $key"; return 1; }
  done
  plugin_id_valid "${fields[id]}" || { die 'invalid plugin ID'; return 1; }
  local name_pattern='^[A-Za-z0-9][A-Za-z0-9._ -]{0,79}$'
  [[ ${fields[name]} =~ $name_pattern ]] || { die 'invalid plugin name'; return 1; }
  [[ ${fields[version]} =~ ^[0-9]+\.[0-9]+\.[0-9]+([+-][A-Za-z0-9.-]+)?$ ]] || { die 'invalid plugin version'; return 1; }
  [[ ${fields[api_version]} == "$PLUGIN_API_VERSION" ]] || { die "unsupported plugin API version: ${fields[api_version]}"; return 1; }
  local description=${fields[description]:-}
  if printf '%s' "$description" | LC_ALL=C grep -q '[[:cntrl:]]'; then die 'invalid plugin description'; return 1; fi
  (( ${#description} <= 160 )) || { die 'plugin description is too long'; return 1; }

  local has_entry=0
  for key in entry_bash entry_powershell; do
    value=${fields[$key]:-}
    [ -n "$value" ] || continue
    case "$key:$value" in
      entry_bash:run.sh|entry_powershell:run.ps1) ;;
      *) die "unsupported plugin entry point: $value"; return 1 ;;
    esac
    file="$directory/$value"
    [ -f "$file" ] && [ ! -L "$file" ] || { die "plugin entry point is missing or unsafe: $value"; return 1; }
    total=$(wc -c < "$file" | tr -d ' ')
    (( total <= PLUGIN_MAX_ENTRY_BYTES )) || { die "plugin entry point is too large: $value"; return 1; }
    has_entry=1
  done
  (( has_entry )) || { die 'plugin must provide entry_bash, entry_powershell or both'; return 1; }

  total=0
  for file in "$directory"/*; do
    [ -e "$file" ] || continue
    [ ! -L "$file" ] || { die "plugin directory contains a symbolic link: ${file##*/}"; return 1; }
    [ -f "$file" ] || { die "plugin directory contains an unsupported entry: ${file##*/}"; return 1; }
    case ${file##*/} in plugin.ini|run.sh|run.ps1|README.md|LICENSE) ;; *) die "unsupported plugin file: ${file##*/}"; return 1 ;; esac
    total=$((total + $(wc -c < "$file" | tr -d ' ')))
    (( total <= PLUGIN_MAX_TOTAL_BYTES )) || { die 'plugin package exceeds the 1 MB size limit'; return 1; }
  done

  PLUGIN_ID=${fields[id]}
  PLUGIN_NAME=${fields[name]}
  PLUGIN_VERSION=${fields[version]}
  PLUGIN_API=${fields[api_version]}
  PLUGIN_DESCRIPTION=${fields[description]:-}
  PLUGIN_BASH_ENTRY=${fields[entry_bash]:-}
  PLUGIN_PS_ENTRY=${fields[entry_powershell]:-}
}

plugin_read_installed() {
  local id=$1 directory
  directory=$(plugin_directory "$id") || { die "plugin not installed: $id"; return 1; }
  plugin_manifest_read "$directory" || return 1
  [ "$PLUGIN_ID" = "$id" ] || { die "plugin directory and manifest IDs do not match: $id"; return 1; }
}

plugin_enabled() {
  local id=$1
  [ -f "$PLUGIN_ENABLED" ] && grep -Fqx -- "$id" "$PLUGIN_ENABLED"
}

plugin_ids() {
  local directory id
  for directory in "$PLUGINS"/*; do
    [ -d "$directory" ] && [ ! -L "$directory" ] || continue
    id=${directory##*/}
    plugin_id_valid "$id" || continue
    if plugin_read_installed "$id" >/dev/null 2>&1; then printf '%s\n' "$id"; fi
  done | sort -u
}

plugin_enabled_write() {
  local operation=$1 id=$2 temporary line
  local -a current=() next=()
  [ -f "$PLUGIN_ENABLED" ] && mapfile -t current < "$PLUGIN_ENABLED"
  for line in "${current[@]}"; do
    plugin_id_valid "$line" || continue
    [ "$line" = "$id" ] && continue
    next+=("$line")
  done
  if [ "$operation" = enable ]; then next+=("$id"); fi
  temporary=$(mktemp "$STATE/.plugins-enabled.XXXXXX") || return 1
  printf '%s\n' "${next[@]}" | awk 'NF && !seen[$0]++' > "$temporary" || { rm -f "$temporary"; return 1; }
  mv "$temporary" "$PLUGIN_ENABLED" || { rm -f "$temporary"; return 1; }
}

plugin_install() {
  local source=${1:-} directory id staging
  [ -n "$source" ] || { die 'usage: atelier plugin install <directory>'; return 1; }
  [ -d "$source" ] && [ ! -L "$source" ] || { die "plugin source must be a real directory: $source"; return 1; }
  directory=$(cd -P "$source" 2>/dev/null && pwd -P) || { die 'cannot resolve plugin source directory'; return 1; }
  plugin_manifest_read "$directory" || return 1
  id=$PLUGIN_ID
  [ ! -e "$PLUGINS/$id" ] || { die "plugin already installed: $id"; return 1; }
  staging=$(mktemp -d "$PLUGINS/.install-$id.XXXXXX") || return 1
  local file
  for file in plugin.ini run.sh run.ps1 README.md LICENSE; do
    [ -f "$directory/$file" ] || continue
    [ ! -L "$directory/$file" ] || { rm -rf "$staging"; die "unsafe plugin file: $file"; return 1; }
    cp -p "$directory/$file" "$staging/$file" || { rm -rf "$staging"; return 1; }
  done
  plugin_manifest_read "$staging" || { rm -rf "$staging"; return 1; }
  [ "$PLUGIN_ID" = "$id" ] || { rm -rf "$staging"; die 'plugin identity changed during installation'; return 1; }
  mv "$staging" "$PLUGINS/$id" || { rm -rf "$staging"; return 1; }
  printf 'Installed plugin %s (%s). It remains disabled until explicitly enabled.\n' "$id" "$PLUGIN_VERSION"
}

plugin_list() {
  local id status runtime
  printf '%-20s %-13s %-10s %-12s %s\n' 'PLUGIN' 'VERSION' 'STATUS' 'RUNTIME' 'NAME'
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    plugin_read_installed "$id" || continue
    status=disabled; plugin_enabled "$id" && status=enabled
    runtime=''
    [ -n "$PLUGIN_BASH_ENTRY" ] && runtime=bash
    [ -n "$PLUGIN_PS_ENTRY" ] && { [ -n "$runtime" ] && runtime+=', '; runtime+=powershell; }
    printf '%-20s %-13s %-10s %-12s %s\n' "$id" "$PLUGIN_VERSION" "$status" "$runtime" "$PLUGIN_NAME"
  done < <(plugin_ids)
}

plugin_inspect() {
  local id=${1:-} status
  plugin_read_installed "$id" || return 1
  status=disabled; plugin_enabled "$id" && status=enabled
  printf 'Plugin:       %s\nName:         %s\nVersion:      %s\nAPI version:  %s\nStatus:       %s\n' \
    "$PLUGIN_ID" "$PLUGIN_NAME" "$PLUGIN_VERSION" "$PLUGIN_API" "$status"
  [ -z "$PLUGIN_DESCRIPTION" ] || printf 'Description:  %s\n' "$PLUGIN_DESCRIPTION"
  [ -z "$PLUGIN_BASH_ENTRY" ] || printf 'Bash entry:   %s\n' "$PLUGIN_BASH_ENTRY"
  [ -z "$PLUGIN_PS_ENTRY" ] || printf 'PowerShell:   %s\n' "$PLUGIN_PS_ENTRY"
  printf 'Location:     %s/%s\n' "$PLUGINS" "$PLUGIN_ID"
}

plugin_enable() {
  local id=${1:-}
  plugin_read_installed "$id" || return 1
  if plugin_enabled "$id"; then printf 'Plugin %s is already enabled.\n' "$id"; return 0; fi
  plugin_enabled_write enable "$id" || return 1
  printf 'Enabled %s. Extensions run with your account permissions; inspect their source before running them.\n' "$id"
}

plugin_disable() {
  local id=${1:-}
  plugin_read_installed "$id" || return 1
  plugin_enabled_write disable "$id" || return 1
  printf 'Disabled plugin %s.\n' "$id"
}

plugin_remove() {
  local id=${1:-} directory
  plugin_read_installed "$id" || return 1
  plugin_enabled "$id" && { die "disable plugin '$id' before removing it"; return 1; }
  directory=$(plugin_directory "$id") || return 1
  rm -rf -- "$directory" || return 1
  printf 'Removed plugin %s.\n' "$id"
}

plugin_run() {
  local id=${1:-} directory entry active_id
  [ -n "$id" ] || { die 'usage: atelier plugin run <id> [arguments...]'; return 1; }
  shift || true
  plugin_read_installed "$id" || return 1
  plugin_enabled "$id" || { die "plugin '$id' is disabled; enable it first"; return 1; }
  [ -n "$PLUGIN_BASH_ENTRY" ] || { die "plugin '$id' does not provide a Bash entry point"; return 1; }
  directory=$(plugin_directory "$id") || return 1
  entry="$directory/$PLUGIN_BASH_ENTRY"
  active_id=$(active)
  ATELIER_PLUGIN_ID="$id" \
  ATELIER_PLUGIN_VERSION="$PLUGIN_VERSION" \
  ATELIER_PLUGIN_API_VERSION="$PLUGIN_API" \
  ATELIER_PLUGIN_DIR="$directory" \
  ATELIER_PLUGIN_CONFIG="$CONF" \
  ATELIER_PLUGIN_ROOT="$ROOT" \
  ATELIER_ACTIVE_PRESET="$active_id" \
    command bash --noprofile --norc "$entry" "$@"
}

plugin_command() {
  local action=${1:-}; shift || true
  case $action in
    list) plugin_list ;;
    inspect|info) plugin_inspect "${1:-}" ;;
    install|add) plugin_install "${1:-}" ;;
    enable) plugin_enable "${1:-}" ;;
    disable) plugin_disable "${1:-}" ;;
    remove|uninstall) plugin_remove "${1:-}" ;;
    run) plugin_run "$@" ;;
    *) die 'usage: atelier plugin <list|inspect|install|enable|disable|run|remove> ...'; return 1 ;;
  esac
}
