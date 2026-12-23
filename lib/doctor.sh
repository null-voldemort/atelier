# Environment and installation diagnostics.

doctor() {
  local failures=0 id file snapshot_count=0 item
  printf 'Atelier system check\n'
  printf '  Platform:       %s\n' "$PLATFORM"
  printf '  Shell:          %s\n' "$SH"
  printf '  Terminal:       %s\n' "$TERMNAME"
  printf '  Config:         %s\n' "$CONF"
  printf '  Preset count:   %s\n' "$(preset_ids | wc -l | tr -d '[:space:]')"
  printf '  Plugin count:   %s\n' "$(plugin_ids | wc -l | tr -d '[:space:]')"
  for item in "$SNAPSHOTS"/*.tar.gz; do
    [ -f "$item" ] && [ ! -L "$item" ] && snapshot_count=$((snapshot_count + 1))
  done
  printf '  Snapshots:      %s\n\n' "$snapshot_count"

  if [ -L "$CONF/active" ] || { [ -e "$CONF/active" ] && [ ! -f "$CONF/active" ]; }; then
    printf '  [error] Active selection is not a regular file.\n'
    failures=$((failures + 1))
  elif [ -e "$CONF/active" ]; then
    local active_id
    active_id=$(active) || active_id=''
    if [ -z "$active_id" ] || ! preset_file "$active_id" >/dev/null 2>&1; then
      printf '  [error] Active selection does not reference a valid preset.\n'
      failures=$((failures + 1))
    else
      printf '  [ok] Active preset: %s\n' "$active_id"
    fi
  fi

  if (( BASH_VERSINFO[0] >= 4 )); then
    printf '  [ok] Bash %s.%s\n' "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}"
  else
    printf '  [error] Bash 4 or newer is required.\n'; failures=$((failures + 1))
  fi

  for tool in awk grep sort tr ps; do
    if command -v "$tool" >/dev/null 2>&1; then printf '  [ok] %s\n' "$tool"
    else printf '  [error] Missing required command: %s\n' "$tool"; failures=$((failures + 1)); fi
  done

  if [ -d "$CONF" ] && [ -w "$CONF" ]; then printf '  [ok] Configuration directory is writable.\n'
  else printf '  [error] Configuration directory is not writable.\n'; failures=$((failures + 1)); fi

  if [ "$TERMNAME" = unknown ]; then
    printf '  [info] Terminal type was not identified; terminal escape support depends on your emulator.\n'
  fi
  if ! command -v fc-list >/dev/null 2>&1; then
    printf '  [info] Font discovery is unavailable; configure fonts in the terminal settings if needed.\n'
  fi
  if [ "$PLATFORM" = linux ] && [ -z "${DISPLAY:-}" ]; then
    printf '  [info] Window transparency requires an X11 session and xprop.\n'
  fi

  while IFS= read -r id; do
    [ -n "$id" ] || continue
    file=$(preset_file "$id") || continue
    if validate "$file" >/dev/null 2>&1; then
      printf '  [ok] Preset: %s\n' "$id"
      if ! effective_preset_validate "$id" >/dev/null 2>&1; then
        printf '  [error] Invalid effective configuration: %s\n' "$id"
        failures=$((failures + 1))
      fi
    else
      printf '  [error] Invalid preset: %s\n' "$id"
      failures=$((failures + 1))
    fi
  done < <(preset_ids)

  while IFS= read -r id; do
    [ -n "$id" ] || continue
    if plugin_read_installed "$id" >/dev/null 2>&1; then
      if plugin_enabled "$id"; then printf '  [ok] Extension: %s (enabled)\n' "$id"
      else printf '  [ok] Extension: %s (disabled)\n' "$id"; fi
    else
      printf '  [error] Invalid extension: %s\n' "$id"; failures=$((failures + 1))
    fi
  done < <(plugin_ids)

  if (( failures )); then
    printf '\n%d issue(s) need attention.\n' "$failures"
    return 1
  fi
  printf '\nAll required checks passed.\n'
}
