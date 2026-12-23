# set_font <family> <size>: kitty, Contour and xfce4-terminal only
set_font() {
  local font=$1 size=${2:-12}
  [ -n "$font" ] || return 0
  if command -v fc-list >/dev/null 2>&1; then
    fc-list : family 2>/dev/null | tr ',' '\n' | grep -qixF "$font" || { echo "Font '$font' is not installed; keeping yours."; return 0; }
  fi
  case $TERMNAME in
    xfce4-terminal)
      if ! command -v xfconf-query >/dev/null 2>&1; then
        echo 'xfconf-query is unavailable; set the font in terminal preferences.'
        return 0
      fi
      if [ ! -f "$CONF/xfce-font.bak" ]; then
        local old_use old_font
        old_use=$(xfconf-query -c xfce4-terminal -p /font-use-system 2>/dev/null || printf '__missing__')
        old_font=$(xfconf-query -c xfce4-terminal -p /font-name 2>/dev/null || printf '__missing__')
        printf '%s\n%s\n' "$old_use" "$old_font" > "$CONF/xfce-font.bak"
      fi
      xfconf-query -c xfce4-terminal -p /font-use-system -n -t bool -s false
      xfconf-query -c xfce4-terminal -p /font-name -n -t string -s "$font $size" ;;
    kitty)
      local kitty_dir kitty_settings kitty_state
      kitty_dir=$(dirname "$KITTY")
      kitty_settings="$kitty_dir/atelier.conf"
      kitty_state="$CONF/kitty-font.state"
      mkdir -p "$kitty_dir"
      if [ ! -f "$kitty_state" ]; then
        if [ -f "$kitty_settings" ]; then
          cp "$kitty_settings" "$CONF/kitty-font.bak" || return 1
          printf 'existing\n' > "$kitty_state"
        else
          printf 'created\n' > "$kitty_state"
        fi
        if grep -Fqx 'include atelier.conf' "$KITTY" 2>/dev/null; then
          printf 'present\n' >> "$kitty_state"
        else
          printf 'added\n' >> "$kitty_state"
        fi
        if [ -f "$KITTY" ]; then printf 'config-existing\n' >> "$kitty_state"
        else printf 'config-created\n' >> "$kitty_state"; fi
      fi
      printf 'font_family %s\nfont_size %s\n' "$font" "$size" > "$kitty_settings"
      grep -Fqx 'include atelier.conf' "$KITTY" 2>/dev/null || printf '\ninclude atelier.conf\n' >> "$KITTY"
      echo "Restart kitty to see the font." ;;
    contour)
      [ -f "$CONTOUR" ] || return 0
      if ! command -v python3 >/dev/null 2>&1; then
        echo 'Contour font configuration requires Python 3 with ruamel.yaml or PyYAML.'
        return 0
      fi
      if ! python3 -c 'import ruamel.yaml' >/dev/null 2>&1; then
        if ! python3 -c 'import yaml' >/dev/null 2>&1; then
          echo 'Contour font configuration requires Python 3 with ruamel.yaml or PyYAML.'
          return 0
        fi
        # PyYAML drops comments, so never rewrite a commented file with it.
        if grep -Eq '(^|[[:space:]])#' "$CONTOUR"; then
          echo "Contour config has comments; left unchanged. Install ruamel.yaml, or set the font to $font $size yourself."
          return 0
        fi
      fi
      [ -f "$CONF/contour.bak" ] || cp "$CONTOUR" "$CONF/contour.bak"
      python3 - "$CONTOUR" "$font" "$size" <<'PY' && echo "Restart Contour to see the font."
import sys
try:
    from ruamel.yaml import YAML
    engine = YAML()
    engine.preserve_quotes = True
    load = engine.load
    dump = engine.dump
except ImportError:
    import yaml
    load = yaml.safe_load
    def dump(data, stream): yaml.safe_dump(data, stream, sort_keys=False, allow_unicode=True)
path, family, size = sys.argv[1:]
with open(path, encoding="utf-8") as f: cfg = load(f) or {}
name = cfg.get("default_profile", "main")
profiles = cfg.get("profiles") or {}
cfg["profiles"] = profiles
prof = profiles.get(name) or {}
profiles[name] = prof
font = prof.get("font") or {}
prof["font"] = font
font["size"] = int(size)
if isinstance(font.get("regular"), dict): font["regular"]["family"] = family
else: font["regular"] = family
with open(path, "w", encoding="utf-8") as f: dump(cfg, f)
PY
      ;;
    *) printf "Set the font to %s %s in your terminal preferences.\n" "$font" "$size" ;;
  esac
}
