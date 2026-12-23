menu() {
  local title=$1 i key rest; shift
  local items=("$@") n=$#
  CHOICE=0
  while true; do
    clear
    printf '\033[1mATELIER\033[0m  %s\n\033[2m%s · %s · arrows move, Enter selects, q goes back\033[0m\n\n' "$title" "$TERMNAME" "$SH"
    local top=$(( CHOICE > 14 ? CHOICE - 14 : 0 ))
    for (( i=top; i<n && i<top+15; i++ )); do
      if (( i == CHOICE )); then printf '\033[7m > %s \033[0m\n' "${items[i]}"
      else printf '   %s\n' "${items[i]}"; fi
    done
    IFS= read -rsn1 key || return 1
    if [[ $key == $'\033' ]]; then
      rest=""; read -rsn2 -t 0.1 rest
      case $rest in '[A') key=k ;; '[B') key=j ;; '') return 1 ;; esac
    fi
    case $key in
      k) CHOICE=$(( (CHOICE - 1 + n) % n )) ;;
      j) CHOICE=$(( (CHOICE + 1) % n )) ;;
      q) return 1 ;;
      '') return 0 ;;
    esac
  done
}
pause() { echo; read -rsn1 -p "Press any key..."; }

choices() {
  case $1 in
    syntax) printf '%s\n' default multi ;;
    prompt_layout) printf '%s\n' '{name} {dir}{git} {sym}' '{name} {dir}{git}{nl}{sym}' '╭─ {user}@{host} · {dir}{git}{nl}╰─ {status} {sym}' '{time} {dir}{git} {sym}' '{name}{sym}' '{user}@{host} {dir}{git} {sym}' ;;
    prompt_symbol) printf '%s\n' '❯' '➜' 'λ' '»' '>' ;;
    cursor_shape) printf '%s\n' block block-steady underline underline-steady bar bar-steady ;;
    opacity) printf '%s\n' 100 92 85 75 ;;
    *_color) [[ $1 == @(name|dir|git|symbol)_color ]] && printf '%s\n' $ANSI ;;
  esac
}

customise() {
  local keys=($KEYS) rows k v mark opts
  while true; do
    rows=()
    for k in "${keys[@]}"; do
      v=$(get "$k"); [ "$k" = palette ] && v="16 colours"
      mark=" "; grep -q "^$k=" "$OVERRIDES/$(active).conf" 2>/dev/null && mark="*"
      rows+=("$(printf '%s %-14s %s' "$mark" "$k" "$v")")
    done
    menu "Customise $(active)  (* = changed by you)" "${rows[@]}" || return
    k=${keys[CHOICE]}
    mapfile -t opts < <(choices "$k")
    menu "$k" "${opts[@]}" "Type a value" "Use the preset's value" || continue
    if (( CHOICE < ${#opts[@]} )); then set_value "$k" "${opts[CHOICE]}"
    elif (( CHOICE == ${#opts[@]} )); then echo; read -rp "$k: " v; set_value "$k" "$v"
    else reset "$k"; fi
    [ "$k" = syntax ] && [ "$(get syntax)" = multi ] && [ $SH != fish ] && ! highlighter >/dev/null && highlight_help
    pause
  done
}

preset_library() {
  local ids=() labels=() id action new_id display_name destination confirmation
  while true; do
    mapfile -t ids < <(preset_ids)
    labels=()
    for id in "${ids[@]}"; do
      local file name marker
      file=$(preset_file "$id") || continue
      name=$(read_key "$file" name)
      marker=''
      [ "$(preset_source_kind "$file")" = Personal ] && marker=' · Personal'
      [ "$id" = "$(active)" ] && marker=' · Active'
      local collection tags
      collection=$(read_key "$file" collection); collection=${collection:-uncategorized}
      tags=$(read_key "$file" tags); tags=${tags:-no tags}
      labels+=("$name  [$id] · $collection · $tags$marker")
    done
    menu "Preset library" "${labels[@]}" "Back" || return
    (( CHOICE < ${#ids[@]} )) || return
    id=${ids[CHOICE]}
    menu "$id" "Apply preset" "Preview colours" "View details" "Clone preset" "Export preset" "Delete personal preset" "Revision history" "Revise a preset field" "Organize tags and collection" "Back" || continue
    action=$CHOICE
    case $action in
      0) use "$id"; pause ;;
      1) clear; preview_preset "$id"; pause ;;
      2) clear; preset_info "$id"; pause ;;
      3)
        echo; read -r -p 'New preset ID: ' new_id
        [ -n "$new_id" ] || continue
        read -r -p 'Display name (blank for suggested name): ' display_name
        clone_preset "$id" "$new_id" "$display_name"; pause ;;
      4)
        echo; read -r -p 'Export file path: ' destination
        [ -n "$destination" ] && export_preset "$id" "$destination"
        pause ;;
      5)
        if [ "$(preset_source_kind "$(preset_file "$id")")" != Personal ]; then
          die 'built-in presets are protected'; pause; continue
        fi
        if [ "$id" = "$(active)" ]; then die 'switch to another preset before deleting the active preset'; pause; continue; fi
        read -r -p "Type delete to permanently remove '$id': " confirmation
        [ "$confirmation" = delete ] && delete_preset "$id" || echo 'Deletion cancelled.'
        pause ;;
      6) clear; history_list "$id"; pause ;;
      7)
        local field value
        echo; read -r -p 'Field name: ' field; read -r -p 'New value: ' value
        [ -n "$field" ] && revise_preset "$id" "$field" "$value"
        pause ;;
      8)
        if [ "$(preset_source_kind "$(preset_file "$id")")" != Personal ]; then
          die 'built-in presets are protected; clone this theme to organize it'; pause; continue
        fi
        echo
        read -r -p "Tags comma-separated [$(read_key "$(preset_file "$id")" tags)]: " value
        if [ -n "$value" ]; then
          [ "$value" = --clear ] && library_set_tags "$id" --clear || library_set_tags "$id" "$value"
        fi
        read -r -p "Collection slug [$(read_key "$(preset_file "$id")" collection)]: " value
        if [ -n "$value" ]; then library_set_collection "$id" "$value"; fi
        pause ;;
    esac
  done
}


library_studio() {
  local query tag collection
  while menu 'Theme library' 'Browse all themes' 'Search by name, ID, description or tag' 'Filter by tag' 'Filter by collection' 'View collections' 'Back'; do
    case $CHOICE in
      0) clear; library_list; pause ;;
      1)
        echo; read -r -p 'Search text: ' query
        [ -n "$query" ] && { clear; library_search "$query"; pause; } ;;
      2)
        echo; read -r -p 'Tag: ' tag
        [ -n "$tag" ] && { clear; library_list --tag "$tag"; pause; } ;;
      3)
        clear; library_collections
        echo; read -r -p 'Collection: ' collection
        [ -n "$collection" ] && { clear; library_list --collection "$collection"; pause; } ;;
      4) clear; library_collections; pause ;;
      5) return ;;
    esac
  done
}

create_from_menu() {
  local ids=() labels=() id new_id
  mapfile -t ids < <(preset_ids)
  for id in "${ids[@]}"; do
    labels+=("$(read_key "$(preset_file "$id")" name)  [$id]")
  done
  menu 'Choose a starting preset' "${labels[@]}" || return
  id=${ids[CHOICE]}
  echo; read -r -p 'New preset ID: ' new_id
  [ -n "$new_id" ] || return
  create_preset "$new_id" "$id"
  pause
}

prompt_studio() {
  local layouts=() action field value
  layouts=("{name}{dir}{git}{sym}" "{name}{dir}{git}{nl}{sym}" "╭─ {user}@{host} · {dir}{git}{nl}╰─ {status}{sym}" "{time}{dir}{git}{sym}" "{name}{sym}" "{user}@{host} {dir}{git}{sym}")
  while menu "Prompt studio" "Choose a layout" "Edit prompt name" "Edit prompt symbol" "Edit name colour" "Edit directory colour" "Edit Git colour" "Edit symbol colour" "Preview prompt" "View available tokens" "Reset prompt settings" "Back"; do
    action=$CHOICE
    case $action in
      0)
        menu 'Prompt layouts' "${layouts[@]}" 'Custom layout' || continue
        if (( CHOICE < ${#layouts[@]} )); then
          set_value prompt_layout "${layouts[CHOICE]}"
        else
          echo; read -r -p 'Layout (tokens: atelier prompt tokens): ' value
          [ -n "$value" ] && set_value prompt_layout "$value"
        fi
        pause ;;
      1) echo; read -r -p 'Prompt name (blank removes it): ' value; set_value prompt_name "$value"; pause ;;
      2) echo; read -r -p 'Prompt symbol: ' value; [ -n "$value" ] && set_value prompt_symbol "$value"; pause ;;
      3) field=name_color; echo; read -r -p 'Name colour (hex or ANSI name): ' value; set_value "$field" "$value"; pause ;;
      4) field=dir_color; echo; read -r -p 'Directory colour (hex or ANSI name): ' value; set_value "$field" "$value"; pause ;;
      5) field=git_color; echo; read -r -p 'Git colour (hex or ANSI name): ' value; set_value "$field" "$value"; pause ;;
      6) field=symbol_color; echo; read -r -p 'Symbol colour (hex or ANSI name): ' value; set_value "$field" "$value"; pause ;;
      7) clear; prompt_sample; pause ;;
      8) clear; prompt_tokens; pause ;;
      9) reset prompt_layout; reset prompt_name; reset prompt_symbol; reset name_color; reset dir_color; reset git_color; reset symbol_color; pause ;;
      10) return ;;
    esac
  done
}

theme_studio() {
  local ids=() id hue mode base destination format harmony color
  while menu 'Theme workshop' 'Open theme workbench' 'Inspect active theme' 'Inspect a colour' 'Generate a theme' 'Compare two themes' 'Export design tokens' 'Back'; do
    case $CHOICE in
      0) theme_workbench "$(active)" ;;
      1)
        id=$(active); [ -n "$id" ] || { die 'choose a preset first'; pause; continue; }
        clear; theme_audit "$id"; pause ;;
      2) echo; read -r -p 'Hex colour (#RRGGBB): ' color; clear; theme_color_info "$color"; pause ;;
      3)
        echo; read -r -p 'New preset ID: ' id; read -r -p 'Base hue (0–359): ' hue
        read -r -p 'Appearance (dark/light) [dark]: ' mode; read -r -p 'Base preset [active/Dracula]: ' base
        read -r -p 'Colour harmony [classic/analogous/complementary/triadic/split-complementary]: ' harmony
        [ -n "$mode" ] || mode=dark
        [ -n "$base" ] || base=$(active); [ -n "$base" ] || base=dracula
        [ -n "$harmony" ] || harmony=classic
        [ -n "$id" ] && theme_generate "$id" "$hue" "$mode" "$base" "$harmony"
        pause ;;
      4)
        mapfile -t ids < <(preset_ids)
        menu 'Choose first theme' "${ids[@]}" || continue; id=${ids[CHOICE]}
        menu 'Choose second theme' "${ids[@]}" || continue; base=${ids[CHOICE]}
        clear; theme_compare "$id" "$base"; pause ;;
      5)
        mapfile -t ids < <(preset_ids)
        menu 'Choose theme to export' "${ids[@]}" || continue; id=${ids[CHOICE]}
        menu 'Export format' 'CSS custom properties' 'JSON design tokens' || continue
        format=css; (( CHOICE == 1 )) && format=json
        echo; read -r -p 'Output file path: ' destination
        [ -n "$destination" ] && theme_export "$id" "$format" "$destination"
        pause ;;
      6) return ;;
    esac
  done
}

profile_studio() {
  local ids=() id preset terminal shell action
  while menu 'Terminal profiles' 'List profiles' 'Create profile' 'Edit profile' 'Apply matching profile' 'Apply profile by name' 'Inspect profile' 'Delete profile' 'Back'; do
    case $CHOICE in
      0) clear; profile_list; pause ;;
      1)
        echo; read -r -p 'Profile ID: ' id; read -r -p 'Preset ID: ' preset
        read -r -p "Terminal [$TERMNAME or *]: " terminal; read -r -p "Shell [$SH or *]: " shell
        [ -n "$terminal" ] || terminal=$TERMNAME; [ -n "$shell" ] || shell=$SH
        [ -n "$id" ] && profile_create "$id" "$preset" "$terminal" "$shell"
        pause ;;
      2)
        mapfile -t ids < <(profile_ids)
        (( ${#ids[@]} )) || { echo 'No profiles have been created.'; pause; continue; }
        menu 'Choose profile to edit' "${ids[@]}" || continue; id=${ids[CHOICE]}
        read -r -p "Preset [$(read_key "$(profile_file "$id")" preset)]: " preset
        read -r -p "Terminal [$(read_key "$(profile_file "$id")" terminal)]: " terminal
        read -r -p "Shell [$(read_key "$(profile_file "$id")" shell)]: " shell
        profile_update "$id" "$preset" "$terminal" "$shell"; pause ;;
      3) profile_auto; pause ;;
      4)
        mapfile -t ids < <(profile_ids)
        (( ${#ids[@]} )) || { echo 'No profiles have been created.'; pause; continue; }
        menu 'Choose profile' "${ids[@]}" || continue; profile_apply "${ids[CHOICE]}"; pause ;;
      5)
        mapfile -t ids < <(profile_ids)
        (( ${#ids[@]} )) || { echo 'No profiles have been created.'; pause; continue; }
        menu 'Choose profile' "${ids[@]}" || continue; clear; profile_show "${ids[CHOICE]}"; pause ;;
      6)
        mapfile -t ids < <(profile_ids)
        (( ${#ids[@]} )) || { echo 'No profiles have been created.'; pause; continue; }
        menu 'Choose profile to delete' "${ids[@]}" || continue; id=${ids[CHOICE]}
        read -r -p "Type delete to remove '$id': " action
        [ "$action" = delete ] && profile_delete "$id" || echo 'Deletion cancelled.'
        pause ;;
      7) return ;;
    esac
  done
}


terminal_studio() {
  local id adapter destination
  while menu 'Terminal integration' 'Detect current terminal' 'List supported adapters' 'Export active preset' 'Back'; do
    case $CHOICE in
      0) clear; terminal_detect; pause ;;
      1) clear; terminal_list; pause ;;
      2)
        id=$(active)
        if [ -z "$id" ]; then
          local ids=()
          mapfile -t ids < <(preset_ids)
          menu 'Choose a preset to export' "${ids[@]}" || continue
          id=${ids[CHOICE]}
        fi
        menu "Export $id for terminal" 'Kitty' 'WezTerm' 'Alacritty' 'Foot' 'Contour' 'Windows Terminal' 'Ghostty' || continue
        case $CHOICE in 0) adapter=kitty ;; 1) adapter=wezterm ;; 2) adapter=alacritty ;; 3) adapter=foot ;; 4) adapter=contour ;; 5) adapter=windows-terminal ;; 6) adapter=ghostty ;; esac
        echo; read -r -p "Output file [$HOME/$id-$adapter.theme]: " destination
        [ -n "$destination" ] || destination="$HOME/$id-$adapter.theme"
        terminal_export "$id" "$adapter" "$destination"
        pause ;;
      3) return ;;
    esac
  done
}

bundle_studio() {
  local action archive
  while menu 'Portable backup and migration' 'Create a configuration bundle' 'Inspect a bundle' 'Import a bundle' 'Back'; do
    action=$CHOICE
    case $action in
      0)
        echo; read -r -p "Bundle path [$HOME/atelier-backup.tar.gz]: " archive
        [ -n "$archive" ] || archive="$HOME/atelier-backup.tar.gz"
        bundle_export "$archive"; pause ;;
      1)
        echo; read -r -p 'Bundle path: ' archive
        [ -n "$archive" ] && bundle_inspect "$archive"
        pause ;;
      2)
        echo; read -r -p 'Bundle path: ' archive
        [ -n "$archive" ] && bundle_import "$archive"
        pause ;;
      3) return ;;
    esac
  done
}


plugin_studio() {
  local ids=() id action source confirmation args_line
  local -a plugin_args=()
  while menu 'Extension manager' 'List installed extensions' 'Install a local extension' 'Inspect an extension' 'Enable an extension' 'Disable an extension' 'Run an extension' 'Remove an extension' 'Back'; do
    action=$CHOICE
    case $action in
      0) clear; plugin_list; pause ;;
      1)
        echo; read -r -p 'Plugin directory: ' source
        [ -n "$source" ] && plugin_install "$source"
        pause ;;
      2|3|4|5|6)
        mapfile -t ids < <(plugin_ids)
        (( ${#ids[@]} )) || { echo 'No extensions are installed.'; pause; continue; }
        menu 'Choose an extension' "${ids[@]}" || continue
        id=${ids[CHOICE]}
        case $action in
          2) clear; plugin_inspect "$id"; pause ;;
          3) plugin_enable "$id"; pause ;;
          4) plugin_disable "$id"; pause ;;
          5)
            echo 'Extensions run with your account permissions.'
            read -r -p "Type run to execute '$id': " confirmation
            if [ "$confirmation" = run ]; then
              read -r -p 'Arguments (optional): ' args_line
              read -r -a plugin_args <<< "$args_line"
              plugin_run "$id" "${plugin_args[@]}"
            else echo 'Execution cancelled.'; fi
            pause ;;
          6)
            read -r -p "Type remove to permanently remove '$id': " confirmation
            [ "$confirmation" = remove ] && plugin_remove "$id" || echo 'Removal cancelled.'
            pause ;;
        esac ;;
      7) return ;;
    esac
  done
}

main_menu() {
  while menu "Active preset: $(active)" "Preset library" "Theme library search" "Theme workshop" "Terminal profiles" "Prompt studio" "Terminal integration" "Configuration snapshots" "Backup and migration" "Customise active preset" "Create a preset" "Save current look" "Reset my changes" "Restore terminal" "System diagnostics" "Extensions" "Quit"; do
    case $CHOICE in
      0) preset_library ;;
      1) library_studio ;;
      2) theme_studio ;;
      3) profile_studio ;;
      4) if [ -n "$(active)" ]; then prompt_studio; else die "choose a preset first"; pause; fi ;;
      5) terminal_studio ;;
      6) snapshot_studio ;;
      7) bundle_studio ;;
      8) if [ -n "$(active)" ]; then customise; else die "choose a preset first"; pause; fi ;;
      9) create_from_menu ;;
      10)
        local id
        echo; read -r -p 'New preset ID: ' id
        [ -n "$id" ] && save_as "$id"
        pause ;;
      11) reset; pause ;;
      12) restore; pause ;;
      13) doctor; pause ;;
      14) plugin_studio ;;
      15) break ;;
    esac
  done
  clear
}

usage() {
  cat <<'U'
atelier                         open the menu
atelier list                    list presets and pick one by number
atelier use                     pick a preset by number
atelier use <number>            apply a preset by its list number
atelier library list|search      browse and search themes by metadata
atelier library collections      list available collections
atelier library tags <id> ...   organize tags (personal presets)
atelier library collection <id> <name>
atelier use <id>                apply a preset
atelier show                    current settings
atelier set <key> <value>       change one part, preset file untouched
atelier reset [key]             go back to the preset's values
atelier save <id>               save the current look as a new preset
atelier create <id> [base-id]   create a preset with the guided studio
atelier clone <id> <new-id>     duplicate a preset for editing
atelier delete <id>             delete a personal preset (not built-ins)
atelier import <file> [id]      validate and install a preset file
atelier export <id> <file>      export a preset file
atelier preview <id>            preview the preset's colour system
atelier info <id>               inspect preset details
atelier validate <file>         check a preset file
atelier theme generate <id> <hue> [dark|light] [base] [harmony]
atelier terminal detect|list|export <id> <adapter> <file>
atelier bundle export|inspect|import <file.tar.gz>
atelier snapshot list|create|inspect|restore|delete
atelier plugin list|inspect|install|enable|disable|run|remove
atelier theme inspect <id>       audit readability and ANSI contrast
atelier theme color <hex>        inspect RGB, HSL and text contrast
atelier theme edit <id> <field> <value> edit a personal theme with revision history
atelier theme workbench [id]     open the interactive theme editor
atelier theme compare <a> <b>   compare two themes
atelier theme export <id> <css|json> <file>
atelier plugin install <directory>  install a local extension (disabled by default)
atelier plugin enable|disable <id> manage extension activation
atelier plugin run <id> [args...]  run an enabled extension
atelier profile create <id> <preset> [terminal] [shell]
atelier profile list|create|update|show|apply|auto|delete
atelier revise <id> <key> <value> save a reversible preset revision
atelier history <id>             list archived revisions
atelier rollback <id> <version> restore an archived revision
atelier prompt preview|tokens|studio
atelier doctor                  check the environment and installed presets
atelier completions <shell>     print bash, zsh or fish completions
atelier restore                 undo terminal changes
atelier version | help
U
}

main() {
  local id k
  case ${1:-} in
    '') [ -t 0 ] || { die "the menu needs a terminal"; return 1; }; main_menu ;;
    list)
      if [ -t 0 ] && [ -t 1 ]; then use_choice ''; return; fi
      while IFS= read -r id; do
        [ -n "$id" ] || continue
        local preset_path preset_name marker
        preset_path=$(preset_file "$id") || continue
        preset_name=$(read_key "$preset_path" name)
        marker=' '; [ "$id" = "$(active)" ] && marker='*'
        local preset_collection preset_tags
        preset_collection=$(read_key "$preset_path" collection); preset_collection=${preset_collection:-uncategorized}
        preset_tags=$(read_key "$preset_path" tags); preset_tags=${preset_tags:--}
        printf '%s %-18s %-24s %-14s %-24s [%s]\n' "$marker" "$id" "$preset_name" "$preset_collection" "$preset_tags" "$(preset_source_kind "$preset_path")"
      done < <(preset_ids) ;;
    use) use_choice "${2:-}" ;;
    show) echo "preset=$(active)"; for k in $KEYS; do echo "$k=$(get "$k")"; done ;;
    set) set_value "${2:-}" "${3:-}" || return 1
         [ "${2:-}=${3:-}" = syntax=multi ] && [ "$SH" != fish ] && ! highlighter >/dev/null && highlight_help
         return 0 ;;
    reset) reset "${2:-}" ;;
    save) save_as "${2:-}" ;;
    create) create_preset "${2:-}" "${3:-}" ;;
    clone) clone_preset "${2:-}" "${3:-}" "${4:-}" ;;
    delete) delete_preset "${2:-}" ;;
    import) import_preset "${2:-}" "${3:-}" ;;
    export) export_preset "${2:-}" "${3:-}" ;;
    preview) local chosen; chosen=$(resolve_choice "${2:-}") && preview_preset "$chosen" ;;
    info) local chosen; chosen=$(resolve_choice "${2:-}") && preset_info "$chosen" ;;
    validate) validate "${2:-}" && echo "OK: $2" ;;
    doctor) doctor ;;
    completions) completions "${2:-}" ;;
    theme) shift; theme_command "$@" ;;
    library) shift; library_command "$@" ;;
    bundle) shift; bundle_command "$@" ;;
    snapshot) shift; snapshot_command "$@" ;;
    terminal) shift; terminal_command "$@" ;;
    plugin) shift; plugin_command "$@" ;;
    profile) shift; profile_command "$@" ;;
    prompt) shift; prompt_command "$@" ;;
    revise) revise_preset "${2:-}" "${3:-}" "${4-}" ;;
    history) history_list "${2:-}" ;;
    rollback) rollback_preset "${2:-}" "${3:-}" ;;
    restore) restore ;;
    version|-v|--version) echo "atelier $VERSION" ;;
    help|-h|--help) usage ;;
    *) usage >&2; return 1 ;;
  esac
}
