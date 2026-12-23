# Colour science, accessible palette inspection and design-token export.

theme_generated_values() {
  local hue=$1 mode=$2 harmony=${3:-classic}
  awk -v base="$hue" -v mode="$mode" -v harmony="$harmony" '
    function h2rgb(p, q, t) {
      if (t < 0) t += 1
      if (t > 1) t -= 1
      if (t < 1/6) return p + (q-p)*6*t
      if (t < 1/2) return q
      if (t < 2/3) return p + (q-p)*(2/3-t)*6
      return p
    }
    function hex(h, s, l, hh, ss, ll, q, p, r, g, b) {
      hh = ((h % 360) + 360) % 360 / 360
      ss = s / 100
      ll = l / 100
      if (ss == 0) { r=ll; g=ll; b=ll }
      else {
        if (ll < 0.5) q = ll * (1 + ss)
        else q = ll + ss - ll * ss
        p = 2 * ll - q
        r = h2rgb(p, q, hh + 1/3)
        g = h2rgb(p, q, hh)
        b = h2rgb(p, q, hh - 1/3)
      }
      return sprintf("#%02X%02X%02X", int(r*255+0.5), int(g*255+0.5), int(b*255+0.5))
    }
    BEGIN {
      dark = (mode == "dark")
      if (dark) { bg=10; fg=93; cursor=70; normal=65; bright=77; black=23; brightblack=38; white=88; brightwhite=96; prompt=72 }
      else { bg=97; fg=15; cursor=42; normal=43; bright=33; black=24; brightblack=39; white=87; brightwhite=97; prompt=33 }
      if (harmony == "analogous") {
        offsets[1]=0; offsets[2]=-30; offsets[3]=-10; offsets[4]=10
        offsets[5]=30; offsets[6]=50; offsets[7]=70; offsets[8]=0
      } else if (harmony == "complementary") {
        offsets[1]=0; offsets[2]=180; offsets[3]=150; offsets[4]=210
        offsets[5]=170; offsets[6]=190; offsets[7]=200; offsets[8]=0
      } else if (harmony == "triadic") {
        offsets[1]=0; offsets[2]=0; offsets[3]=120; offsets[4]=60
        offsets[5]=240; offsets[6]=300; offsets[7]=180; offsets[8]=0
      } else if (harmony == "split-complementary") {
        offsets[1]=0; offsets[2]=0; offsets[3]=150; offsets[4]=35
        offsets[5]=215; offsets[6]=325; offsets[7]=180; offsets[8]=0
      } else {
        offsets[1]=0; offsets[2]=155; offsets[3]=275; offsets[4]=215
        offsets[5]=0; offsets[6]=95; offsets[7]=335; offsets[8]=0
      }
      print hex(base, 17, bg)
      print hex(base, 12, fg)
      print hex(base, 74, cursor)
      for (i=1; i<=8; i++) {
        if (i==1) color=hex(base, 15, black)
        else if (i==8) color=hex(base, 12, white)
        else color=hex(base+offsets[i], 72, normal)
        printf "%s ", color
      }
      for (i=1; i<=8; i++) {
        if (i==1) color=hex(base, 14, brightblack)
        else if (i==8) color=hex(base, 10, brightwhite)
        else color=hex(base+offsets[i], 68, bright)
        printf "%s%s", color, (i<8 ? " " : "\n")
      }
      print hex(base+95, 70, prompt)
      print hex(base+335, 68, prompt)
      print hex(base+275, 70, prompt)
      print hex(base+215, 70, prompt)
    }
  '
}

theme_generate() {
  local id=${1:-} hue=${2:-} mode=${3:-dark} base_id=${4:-} harmony=${5:-classic} base_file temporary target name description
  local -a generated=()
  [[ $id =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] || { die 'theme ID must contain 1–48 lowercase letters, numbers or hyphens'; return 1; }
  [[ $hue =~ ^[0-9]{1,3}$ ]] || { die 'hue must be an integer from 0 to 359'; return 1; }
  hue=$((10#$hue))
  (( hue >= 0 && hue <= 359 )) || { die 'hue must be an integer from 0 to 359'; return 1; }
  [[ $mode == dark || $mode == light ]] || { die 'theme mode must be dark or light'; return 1; }
  case $harmony in classic|analogous|complementary|triadic|split-complementary) ;; *) die 'harmony must be classic, analogous, complementary, triadic or split-complementary'; return 1 ;; esac
  preset_target_available "$id" || { die "'$id' already exists"; return 1; }
  [ -n "$base_id" ] || base_id=$(active)
  [ -n "$base_id" ] || base_id=dracula
  base_file=$(preset_file "$base_id") || { die "no base preset '$base_id'"; return 1; }
  validate "$base_file" || return 1
  mapfile -t generated < <(theme_generated_values "$hue" "$mode" "$harmony")
  (( ${#generated[@]} == 8 )) || { die 'palette generation failed'; return 1; }

  target="$USER_PRESETS/$id.preset"
  temporary=$(mktemp "$USER_PRESETS/.atelier-theme.XXXXXX") || return 1
  cp "$base_file" "$temporary" || { rm -f "$temporary"; return 1; }
  name="Atelier ${hue} ${mode^}"
  description="Generated ${mode} theme using hue ${hue} and ${harmony} harmony; based on ${base_id}"
  write_preset_field "$temporary" name "$name" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" description "$description" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" background "${generated[0]}" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" foreground "${generated[1]}" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" cursor_color "${generated[2]}" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" palette "${generated[3]}" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" name_color "${generated[4]}" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" dir_color "${generated[5]}" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" git_color "${generated[6]}" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" symbol_color "${generated[7]}" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" output_color '' || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" tags "generated,$mode,$harmony" || { rm -f "$temporary"; return 1; }
  write_preset_field "$temporary" collection generated || { rm -f "$temporary"; return 1; }

  if ! validate "$temporary"; then
    rm -f "$temporary"
    die 'generated theme did not pass validation; no preset was created'
    return 1
  fi
  mv "$temporary" "$target" || { rm -f "$temporary"; return 1; }
  printf 'Created %s theme: %s (%s harmony)\n' "$mode" "$id" "$harmony"
  printf 'Preview: atelier preview %s\n' "$id"
}

theme_audit() {
  local id=${1:-} file bg fg ratio palette color index=0 failures=0
  local -a colors=() labels=(black red green yellow blue purple cyan white bright-black bright-red bright-green bright-yellow bright-blue bright-purple bright-cyan bright-white)
  file=$(preset_file "$id") || { die "no preset '$id'"; return 1; }
  validate "$file" || return 1
  bg=$(read_key "$file" background)
  fg=$(read_key "$file" foreground)
  ratio=$(contrast_ratio "$bg" "$fg")
  printf 'Theme accessibility · %s\n' "$id"
  printf 'Text/background  %s / %s  %s:1  %s\n' "$fg" "$bg" "$ratio" "$(awk -v r="$ratio" 'BEGIN { print (r >= 4.5 ? "PASS" : "FAIL") }')"
  awk -v r="$ratio" 'BEGIN { exit !(r < 4.5) }' && failures=$((failures+1))
  palette=$(read_key "$file" palette)
  read -ra colors <<< "$palette"
  printf '\n%-17s %-10s %8s  %s\n' 'ANSI colour' 'Hex' 'Contrast' 'Result'
  for color in "${colors[@]}"; do
    ratio=$(contrast_ratio "$bg" "$color")
    if awk -v r="$ratio" 'BEGIN { exit !(r >= 3.0) }'; then result=PASS
    else result=CHECK; failures=$((failures+1)); fi
    printf '%-17s %-10s %7s:1  %s\n' "${labels[index]}" "$color" "$ratio" "$result"
    index=$((index+1))
  done
  printf '\nPalette colours use a 3.0:1 non-text contrast reference; terminal rendering varies by emulator.\n'
  return 0
}

theme_export() {
  local id=${1:-} format=${2:-} destination=${3:-} file dir temporary bg fg cursor palette color index=0
  file=$(preset_file "$id") || { die "no preset '$id'"; return 1; }
  validate "$file" || return 1
  [[ $format == css || $format == json ]] || { die 'usage: atelier theme export <id> <css|json> <file>'; return 1; }
  [ -n "$destination" ] || { die 'provide an output file path'; return 1; }
  [[ ! -e "$destination" && ! -L "$destination" ]] || { die "destination already exists: $destination"; return 1; }
  dir=$(dirname "$destination")
  [ -d "$dir" ] && [ -w "$dir" ] || { die "destination directory is not writable: $dir"; return 1; }
  temporary=$(mktemp "$dir/.atelier-theme-export.XXXXXX") || return 1
  bg=$(read_key "$file" background); fg=$(read_key "$file" foreground)
  cursor=$(read_key "$file" cursor_color); palette=$(read_key "$file" palette)
  read -ra colors <<< "$palette"
  if [ "$format" = css ]; then
    {
      printf ':root {\n'
      printf '  --atelier-background: %s;\n' "$bg"
      printf '  --atelier-foreground: %s;\n' "$fg"
      printf '  --atelier-cursor: %s;\n' "$cursor"
      for color in "${colors[@]}"; do
        printf '  --atelier-color-%02d: %s;\n' "$index" "$color"
        index=$((index+1))
      done
      printf '}\n'
    } > "$temporary"
  else
    {
      printf '{\n  "preset": "%s",\n' "$id"
      printf '  "background": "%s",\n  "foreground": "%s",\n  "cursor": "%s",\n' "$bg" "$fg" "$cursor"
      printf '  "palette": [\n'
      for color in "${colors[@]}"; do
        if (( index < 15 )); then printf '    "%s",\n' "$color"
        else printf '    "%s"\n' "$color"; fi
        index=$((index+1))
      done
      printf '  ]\n}\n'
    } > "$temporary"
  fi
  [ -s "$temporary" ] || { rm -f "$temporary"; return 1; }
  mv "$temporary" "$destination" || { rm -f "$temporary"; return 1; }
  printf 'Exported %s design tokens to %s\n' "$id" "$destination"
}

theme_compare() {
  local left=${1:-} right=${2:-} lf rf key lv rv
  lf=$(preset_file "$left") || { die "no preset '$left'"; return 1; }
  rf=$(preset_file "$right") || { die "no preset '$right'"; return 1; }
  validate "$lf" && validate "$rf" || return 1
  printf 'Comparing %s ↔ %s\n\n' "$left" "$right"
  for key in background foreground cursor_color cursor_shape opacity font font_size prompt_layout prompt_symbol palette; do
    lv=$(read_key "$lf" "$key"); rv=$(read_key "$rf" "$key")
    if [ "$lv" = "$rv" ]; then printf '= %-15s %s\n' "$key" "$lv"
    else printf '! %-15s\n  %-15s %s\n  %-15s %s\n' "$key" "$left" "$lv" "$right" "$rv"; fi
  done
}

theme_color_info() {
  local color=${1:-} red green blue black_ratio white_ratio
  is_hex "$color" || { die 'colour must be a six-digit hex value such as #4B8BBE'; return 1; }
  red=$((16#${color:1:2})); green=$((16#${color:3:2})); blue=$((16#${color:5:2}))
  # Re-read calculations in a portable, single awk invocation.
  local metrics
  metrics=$(awk -v r="$red" -v g="$green" -v b="$blue" '
    function channel(v) { v=v/255; return (v <= 0.04045) ? v/12.92 : ((v+0.055)/1.055)^2.4 }
    BEGIN {
      rr=channel(r); gg=channel(g); bb=channel(b); lum=0.2126*rr+0.7152*gg+0.0722*bb
      black=(lum+0.05)/0.05; white=1.05/(lum+0.05)
      mx=r; if(g>mx)mx=g; if(b>mx)mx=b; mn=r; if(g<mn)mn=g; if(b<mn)mn=b
      d=mx-mn; h=0; s=0; l=(mx+mn)/510*100
      if(d>0){if(mx==r)h=60*((g-b)/d);else if(mx==g)h=60*(2+(b-r)/d);else h=60*(4+(r-g)/d);if(h<0)h+=360;if(l<=50)s=d/(mx+mn)*100;else s=d/(510-mx-mn)*100}
      printf "%.2f %.2f %.1f %.1f %.1f",black,white,h,s,l
    }
  ')
  read -r black_ratio white_ratio hue saturation lightness <<< "$metrics"
  printf 'Colour analysis · %s\n' "${color^^}"
  printf 'RGB:          %d, %d, %d\n' "$red" "$green" "$blue"
  printf 'HSL:          %s°, %s%%, %s%%\n' "$hue" "$saturation" "$lightness"
  printf 'Luminance:    %s\n' "$(awk -v r="$red" -v g="$green" -v b="$blue" 'function c(v){v=v/255;return v<=0.04045?v/12.92:((v+0.055)/1.055)^2.4} BEGIN{printf "%.4f",0.2126*c(r)+0.7152*c(g)+0.0722*c(b)}')"
  printf 'Black text:   %s:1  %s\n' "$black_ratio" "$(awk -v x="$black_ratio" 'BEGIN{print (x >= 4.5) ? "PASS for normal text" : ((x >= 3) ? "PASS for large text" : "FAIL") }')"
  printf 'White text:   %s:1  %s\n' "$white_ratio" "$(awk -v x="$white_ratio" 'BEGIN{print (x >= 4.5) ? "PASS for normal text" : ((x >= 3) ? "PASS for large text" : "FAIL") }')"
  if awk -v b="$black_ratio" -v w="$white_ratio" 'BEGIN{exit !(b >= w)}'; then
    printf 'Suggested text: #000000\n'
  else
    printf 'Suggested text: #FFFFFF\n'
  fi
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    printf '\033[48;2;%d;%d;%dm  %s  \033[0m\n' "$red" "$green" "$blue" "${color^^}"
  fi
}

theme_set_field() {
  local id=${1:-} field=${2:-} value=${3-} source palette index
  source=$(personal_preset_file "$id") || { die "theme editing requires a personal preset; clone it first: atelier clone $id <new-id>"; return 1; }
  case $field in
    palette.[0-9]|palette.1[0-5])
      index=${field#palette.}
      is_hex "$value" || { die 'palette entries must be six-digit hex colours'; return 1; }
      read -ra colours <<< "$(read_key "$source" palette)"
      [ "${#colours[@]}" -eq 16 ] || { die 'the preset palette must contain exactly 16 colours'; return 1; }
      colours[$((10#$index))]=${value^^}
      palette=${colours[*]}
      revise_preset "$id" palette "$palette" ;;
    background|foreground|cursor_color|name_color|dir_color|git_color|symbol_color|output_color)
      valid "$field" "$value" || { die "invalid value for $field"; return 1; }
      case $value in \#*) value=${value^^} ;; esac
      revise_preset "$id" "$field" "$value" ;;
    *) die 'editable theme fields: background, foreground, cursor_color, name_color, dir_color, git_color, symbol_color, output_color, palette.0–palette.15'; return 1 ;;
  esac
}

theme_workbench() {
  local id=${1:-} file new_id action field value index
  [ -t 0 ] || { die 'the theme workbench requires an interactive terminal'; return 1; }
  if [ -z "$id" ]; then id=$(active); fi
  if [ -z "$id" ]; then
    local -a ids=()
    mapfile -t ids < <(preset_ids)
    menu 'Choose a theme for the workbench' "${ids[@]}" || return
    id=${ids[CHOICE]}
  fi
  file=$(preset_file "$id") || { die "no preset '$id'"; return 1; }
  case $file in
    "$USER_PRESETS"/*) ;;
    *)
      echo "'$id' is built in and cannot be edited directly."
      read -r -p 'Create a personal copy? Enter a new ID (blank cancels): ' new_id
      [ -n "$new_id" ] || return 0
      clone_preset "$id" "$new_id" || return 1
      id=$new_id ;;
  esac
  while menu "Theme workbench · $id" 'Preview current theme' 'Audit contrast' 'Inspect a colour' 'Edit a theme colour' 'Edit an ANSI palette slot' 'Compare with another theme' 'Back'; do
    action=$CHOICE
    case $action in
      0) clear; preview_preset "$id"; pause ;;
      1) clear; theme_audit "$id"; pause ;;
      2) echo; read -r -p 'Hex colour (#RRGGBB): ' value; theme_color_info "$value"; pause ;;
      3)
        menu 'Choose a colour role' background foreground cursor_color name_color dir_color git_color symbol_color output_color || continue
        case $CHOICE in 0) field=background ;; 1) field=foreground ;; 2) field=cursor_color ;; 3) field=name_color ;; 4) field=dir_color ;; 5) field=git_color ;; 6) field=symbol_color ;; 7) field=output_color ;; esac
        echo; read -r -p "New value for $field: " value
        [ -n "$value" ] && theme_set_field "$id" "$field" "$value"
        pause ;;
      4)
        echo; read -r -p 'ANSI slot (0–15): ' index; read -r -p 'New hex colour (#RRGGBB): ' value
        if [[ $index =~ ^([0-9]|1[0-5])$ ]]; then theme_set_field "$id" "palette.$index" "$value"
        else die 'slot must be a number from 0 to 15'; fi
        pause ;;
      5)
        local -a ids=()
        mapfile -t ids < <(preset_ids)
        menu 'Compare with' "${ids[@]}" || continue
        clear; theme_compare "$id" "${ids[CHOICE]}"; pause ;;
      6) return ;;
    esac
  done
}

theme_command() {
  local action=${1:-}; shift || true
  case $action in
    generate) theme_generate "$@" ;;
    inspect|audit) theme_audit "$@" ;;
    color) theme_color_info "${1:-}" ;;
    edit) theme_set_field "$@" ;;
    workbench|studio) theme_workbench "${1:-}" ;;
    export) theme_export "$@" ;;
    compare) theme_compare "$@" ;;
    *) die 'usage: atelier theme <generate|inspect|color|edit|workbench|export|compare> ...'; return 1 ;;
  esac
}
