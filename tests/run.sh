#!/usr/bin/env bash
set -u
cd "$(dirname "$0")/.." || exit 1
export HOME
HOME=$(mktemp -d)
unset XDG_CONFIG_HOME APPDATA
export ATELIER_CONFIG_HOME="$HOME/.config/atelier"
trap 'rm -rf "$HOME"' EXIT

a() { "$BASH" bin/atelier "$@"; }
PYTHON=python3; "$PYTHON" -c '' >/dev/null 2>&1 || PYTHON=python
fail=0
failed=()
# Git Bash copies instead of linking unless native symlinks are enabled.
symlinks=1
: > "$HOME/link-target"; ln -s link-target "$HOME/link-probe" 2>/dev/null
[ -L "$HOME/link-probe" ] || symlinks=0
# The Bash startup file differs on macOS.
bashrc=.bashrc; [ "$(uname -s)" = Darwin ] && bashrc=.bash_profile

check() {
  if (( ! symlinks )); then
    case $1 in *'symbolic-link override'*|*'through a symbolic link'*|*'symbolic-link personal'*|*'symbolic-link extension'*|*'symbolic links in'*|*symlinked*)
      printf 'skip %s (no symlink support)\n' "$1"; return ;;
    esac
  fi
  if eval "$2" >"$HOME/check.log" 2>&1; then printf 'ok   %s\n' "$1"
  else
    printf 'FAIL %s\n' "$1"; fail=1
    failed+=("$1")
    tail -n 20 "$HOME/check.log" | sed 's/^/     | /'
  fi
}

for f in bin/atelier install.sh lib/*.sh; do check "syntax $f" "\"$BASH\" -n '$f'"; done
for f in presets/*.preset; do check "valid $f" "a validate '$f'"; done

before=$(cksum presets/dracula.preset)
check 'use' 'a use dracula'
check 'list includes preset names' 'a list | grep -q "dracula.*Dracula"'
check 'use accepts a list number' 'second=$(ls presets/*.preset | sed "s|.*/||; s|\.preset$||" | LC_ALL=C sort | sed -n 2p) && a use 2 && a show | grep -qx "preset=$second" && a use dracula'
check 'use rejects a number outside the list' '! a use 0 && ! a use 9999'
check 'override' 'a set prompt_symbol λ && a show | grep -qx prompt_symbol=λ'
check 'preset untouched' '[ "$(cksum presets/dracula.preset)" = "$before" ]'
check 'override is per preset' "a use nord && a show | grep -qx 'prompt_symbol=❯' && a use dracula && a show | grep -qx prompt_symbol=λ"
check 'reset' 'a reset prompt_symbol && a show | grep -qx prompt_symbol=❯'
check 'save' 'a save mine && a use mine'
check 'rejects code in prompt' '! a set prompt_symbol "\$(id)"'
check 'multi syntax' 'a use dracula && a set syntax multi && grep -q LS_COLORS "$HOME/.config/atelier/prompt.bash"'
check 'multi shell file' '"$BASH" -n "$HOME/.config/atelier/prompt.bash"'
check 'default syntax' 'a set syntax default && ! grep -q LS_COLORS "$HOME/.config/atelier/prompt.bash"'
check 'doctor' 'a doctor'
check 'rejects low-contrast effective foreground without changing saved overrides' 'a use dracula && ! a set foreground "#111111" && ! grep -q "^foreground=#111111$" "$HOME/.config/atelier/overrides/dracula.conf" && [ "$(a show | sed -n "s/^foreground=//p")" = "#f8f8f2" ]'
check 'rejects low-contrast prompt accent colours without saving them' '! a set name_color "#111111" && ! grep -q "^name_color=#111111$" "$HOME/.config/atelier/overrides/dracula.conf"'
check 'refuses to activate a preset with a corrupted effective override' 'a use nord && printf "foreground=#111111\n" > "$HOME/.config/atelier/overrides/nord.conf" && a use dracula && ! a use nord && [ "$(a show | sed -n "s/^preset=//p")" = dracula ] && rm -f "$HOME/.config/atelier/overrides/nord.conf"'
check 'rejects symbolic-link personal presets' 'ln -s "$PWD/presets/nord.preset" "$HOME/.config/atelier/presets/unsafe-preset.preset" && ! a use unsafe-preset && rm -f "$HOME/.config/atelier/presets/unsafe-preset.preset"'
check 'doctor detects invalid effective overrides' 'printf "foreground=#111111\n" > "$HOME/.config/atelier/overrides/dracula.conf" && ! a doctor >/dev/null 2>&1 && rm -f "$HOME/.config/atelier/overrides/dracula.conf" && a use dracula'
check 'rejects duplicate keys in override files' 'printf "prompt_symbol=x\nprompt_symbol=y\n" > "$HOME/.config/atelier/overrides/dracula.conf" && ! a use dracula && rm -f "$HOME/.config/atelier/overrides/dracula.conf" && a use dracula'
check 'rejects symbolic-link override files' 'printf "prompt_symbol=outside\n" > "$HOME/external-override" && ln -s "$HOME/external-override" "$HOME/.config/atelier/overrides/dracula.conf" && ! a use dracula && grep -qx "prompt_symbol=outside" "$HOME/external-override" && rm -f "$HOME/.config/atelier/overrides/dracula.conf" && a use dracula'
check 'refuses to write active selection through a symbolic link' 'printf "sentinel\n" > "$HOME/external-active" && rm -f "$HOME/.config/atelier/active" && ln -s "$HOME/external-active" "$HOME/.config/atelier/active" && ! a doctor >/dev/null 2>&1 && ! a use nord && grep -qx sentinel "$HOME/external-active" && rm -f "$HOME/.config/atelier/active" && a use dracula'
check 'supports configuration paths with spaces' 'ATELIER_CONFIG_HOME="$HOME/config with spaces/atelier" a use dracula && [ -f "$HOME/config with spaces/atelier/state/look.esc" ]'
check 'clone creates a personal preset' 'a clone dracula studio-clone && [ -f "$HOME/.config/atelier/presets/studio-clone.preset" ]'
check 'preset details show source and metadata' 'a info studio-clone | grep -q "Source:   Personal"'
check 'preview leaves the active preset untouched' 'a use dracula && NO_COLOR=1 a preview studio-clone | grep -q "Background" && [ "$(a show | sed -n "s/^preset=//p")" = dracula ]'
check 'built-in presets cannot be deleted' '! a delete dracula'
check 'active personal preset cannot be deleted' 'a use studio-clone && ! a delete studio-clone && a use dracula'
check 'personal preset can be deleted after switching away' 'a delete studio-clone && [ ! -e "$HOME/.config/atelier/presets/studio-clone.preset" ]'
check 'export writes a valid preset file' 'a export nord "$HOME/nord-export.preset" && a validate "$HOME/nord-export.preset"'
check 'export refuses to overwrite existing files' '! a export nord "$HOME/nord-export.preset"'
check 'import validates and adds a personal preset' 'a import "$HOME/nord-export.preset" nord-imported && a info nord-imported | grep -q "Source:   Personal"'
check 'import refuses duplicate IDs' '! a import "$HOME/nord-export.preset" nord-imported'
check 'import rejects invalid files' '! a import "$HOME/contrast.preset"'
check 'imported preset can be deleted' 'a delete nord-imported'
check 'import rejects path-like preset IDs' '! a import "$HOME/nord-export.preset" ../escape && ! a clone dracula ../escape && ! a create ../escape dracula'
check 'export and import support paths containing spaces' 'mkdir -p "$HOME/preset exports" && a export nord "$HOME/preset exports/nord copy.preset" && a import "$HOME/preset exports/nord copy.preset" nord-path && a delete nord-path'
check 'guided creation builds a valid personal preset' 'printf "\\n%.0s" {1..16} | a create guided dracula && a validate "$HOME/.config/atelier/presets/guided.preset"'
check 'completion output is available' 'a completions bash | grep -q "complete -F" && a completions zsh | grep -q "_arguments" && a completions fish | grep -q "complete -c atelier"'
check 'completion output includes new toolkit commands' 'a completions bash | grep -q "theme library profile prompt revise history rollback" && a completions bash | grep -q plugin && a completions zsh | grep -q plugin && a completions fish | grep -q plugin && a completions bash | grep -q library && a completions zsh | grep -q library && a completions fish | grep -q library'
check 'generates a validated dark theme' 'a theme generate deep-blue 205 dark nord && a validate "$HOME/.config/atelier/presets/deep-blue.preset"'
check 'generates a validated light theme' 'a theme generate paper-light 120 light nord && a validate "$HOME/.config/atelier/presets/paper-light.preset"'
check 'generated ANSI palette has exactly 16 colours' 'awk -F= '\''$1 == "palette" { exit !(split($2, values, " ") == 16) }'\'' "$HOME/.config/atelier/presets/deep-blue.preset"'
check 'theme audit reports text and ANSI contrast' 'a theme inspect deep-blue | grep -q "Text/background" && a theme inspect deep-blue | grep -q "bright-white"'
check 'theme comparison works' 'a theme compare deep-blue nord | grep -q "Comparing deep-blue"'
check 'theme exports CSS design tokens' 'mkdir -p "$HOME/exports" && a theme export deep-blue css "$HOME/exports/deep-blue.css" && grep -q -- "--atelier-color-15" "$HOME/exports/deep-blue.css"'
check 'theme exports valid JSON design tokens' 'a theme export deep-blue json "$HOME/exports/deep-blue.json" && "$PYTHON" -m json.tool "$HOME/exports/deep-blue.json" >/dev/null'
check 'theme export refuses to overwrite files' '! a theme export deep-blue json "$HOME/exports/deep-blue.json"'
check 'creates terminal profiles with validated targets' 'ATELIER_TERMINAL=kitty ATELIER_SHELL=zsh a profile create kitty-work deep-blue kitty zsh'
check 'creates wildcard fallback terminal profiles' 'a profile create kitty-fallback nord kitty "*"'
check 'profile update changes a preset while preserving unspecified match rules' 'a profile update kitty-fallback paper-light && a profile show kitty-fallback | grep -q "Preset:   paper-light" && a profile show kitty-fallback | grep -q "Shell:    \\*"'
check 'profile auto selects the most specific matching profile' 'ATELIER_TERMINAL=kitty ATELIER_SHELL=zsh a profile auto && [ "$(a show | sed -n "s/^preset=//p")" = deep-blue ]'
check 'profile auto refuses equal-priority ambiguous matches' 'a profile create kitty-ambiguous nord kitty zsh && ! ATELIER_TERMINAL=kitty ATELIER_SHELL=zsh a profile auto && a profile delete kitty-ambiguous'
check 'profile list displays configured profiles' 'a profile list | grep -q kitty-work'
check 'profile show displays target shell and terminal' 'a profile show kitty-work | grep -q "Terminal: kitty" && a profile show kitty-work | grep -q "Shell:    zsh"'
check 'profiles prevent deletion of referenced personal presets' 'a use nord && ! a delete deep-blue'
check 'profiles can be removed' 'a profile delete kitty-work && a profile delete kitty-fallback'
check 'unreferenced personal themes can be deleted' 'a delete deep-blue && [ ! -e "$HOME/.config/atelier/presets/deep-blue.preset" ]'
check 'named ANSI colours resolve to their matching palette slots' 'a clone dracula named-color && a revise named-color name_color red && a validate "$HOME/.config/atelier/presets/named-color.preset" && a delete named-color'
check 'clone creates a personal preset for revision history' 'a clone nord history-test'
check 'preset revision archives the previous version' 'a revise history-test prompt_symbol "»" && [ -f "$HOME/.config/atelier/history/history-test/000001.preset" ]'
check 'revision lock blocks overlapping writes' '(mkdir -p "$HOME/.config/atelier/history/history-test/.lock" && printf "%s\n" "$$" > "$HOME/.config/atelier/history/history-test/.lock/pid" && ! a revise history-test prompt_symbol "x"); result=$?; rm -rf "$HOME/.config/atelier/history/history-test/.lock"; [ "$result" -eq 0 ]'
check 'each revision receives a monotonically increasing version' 'a revise history-test prompt_symbol "λ" && [ -f "$HOME/.config/atelier/history/history-test/000002.preset" ]'
check 'history lists archived revisions' 'a history history-test | grep -q 000001 && a history history-test | grep -q 000002'
check 'rollback restores a selected revision and archives current state' 'a rollback history-test 1 && grep -qx "prompt_symbol=❯" "$HOME/.config/atelier/presets/history-test.preset" && [ -f "$HOME/.config/atelier/history/history-test/000003.preset" ]'
check 'built-in presets cannot be revised or rolled back' '! a revise nord prompt_symbol "x" && ! a rollback nord 1'
check 'revision history is removed with its personal preset' 'a delete history-test && [ ! -d "$HOME/.config/atelier/history/history-test" ]'

check 'library metadata supports tags and collections' 'a clone nord library-theme && a library tags library-theme dark minimal developer && a library collection library-theme workstation && a validate "$HOME/.config/atelier/presets/library-theme.preset" && grep -qx "tags=dark,minimal,developer" "$HOME/.config/atelier/presets/library-theme.preset" && grep -qx "collection=workstation" "$HOME/.config/atelier/presets/library-theme.preset"'
check 'library list filters exact tags and collections' 'a library list --tag minimal | grep -q library-theme && a library list --collection workstation | grep -q library-theme && ! a library list --tag minimal | grep -qE "^Nord[[:space:]]+nord[[:space:]]"'
check 'library search finds metadata and descriptions' 'a library search workstation | grep -q library-theme && a library search "Nord colours" | grep -q nord'
check 'library collection index counts themes' 'a library collections | grep -q "workstation.*1"'
check 'library tag add and remove create reversible revisions' 'a library tag-add library-theme compact && a library tag-remove library-theme dark && a library info library-theme | grep -q "Tags:.*minimal,developer,compact" && [ -f "$HOME/.config/atelier/history/library-theme/000003.preset" ]'
check 'library metadata rejects duplicate, malformed and excessive tags' '! a library tags library-theme dark,dark && ! a library tags library-theme bad_tag && ! a library tags library-theme a,b,c,d,e,f,g,h,i'
check 'library metadata cannot be changed on built-in presets or as appearance overrides' '! a library collection nord favourite && ! a set tags x && ! a reset collection'
check 'library metadata can be cleared and themes remain valid' 'a library tags library-theme --clear && a library collection library-theme --clear && a validate "$HOME/.config/atelier/presets/library-theme.preset" && a delete library-theme'
check 'new prompt context tokens validate and render' 'a use nord && a set prompt_layout "{user}@{host}{dir}{git}{nl}{status}{sym}" && a prompt preview | grep -q "user@workstation" && grep -Fq "\\u@\\h" "$HOME/.config/atelier/prompt.bash" && grep -Fq __atelier_status "$HOME/.config/atelier/prompt.bash"'
check 'prompt token reference includes contextual values' 'a prompt tokens | grep -q "{status}" && a prompt tokens | grep -q "{host}"'
check 'prompt reset returns to the preset layout' 'a reset prompt_layout && [ "$(a show | sed -n "s/^prompt_layout=//p")" = "{name}{dir}{git}{sym}" ]'
check 'Zsh prompt renderer maps contextual prompt tokens' 'ATELIER_SHELL=zsh a set prompt_layout "{user}@{host}{dir}{git}{nl}{status}{sym}" && grep -Fq "%n@%m" "$HOME/.config/atelier/prompt.zsh" && grep -Fq "%?" "$HOME/.config/atelier/prompt.zsh"'
check 'Fish prompt renderer maps contextual prompt tokens' 'ATELIER_SHELL=fish a set prompt_layout "{user}@{host}{dir}{git}{nl}{status}{sym}" && grep -q prompt_hostname "$HOME/.config/atelier/prompt.fish" && grep -Fq 'status' "$HOME/.config/atelier/prompt.fish"'

# Earlier tests apply themes as kitty. Where fc-list is missing (Git Bash) that
# records font state, so clear it before creating the files to preserve.
a restore >/dev/null 2>&1
mkdir -p "$HOME/mock-bin" "$HOME/.config/kitty"
printf '#!/usr/bin/env bash\nprintf "JetBrains Mono\\n"\n' > "$HOME/mock-bin/fc-list"
chmod +x "$HOME/mock-bin/fc-list"
printf 'include atelier.conf\n' > "$HOME/.config/kitty/kitty.conf"
printf 'font_family Original Mono\nfont_size 10\n' > "$HOME/.config/kitty/atelier.conf"
check 'kitty integration preserves existing configuration' 'PATH="$HOME/mock-bin:$PATH" ATELIER_TERMINAL=kitty a use dracula && grep -q "font_family JetBrains Mono" "$HOME/.config/kitty/atelier.conf" && PATH="$HOME/mock-bin:$PATH" ATELIER_TERMINAL=kitty a restore && grep -qx "font_family Original Mono" "$HOME/.config/kitty/atelier.conf" && grep -qx "include atelier.conf" "$HOME/.config/kitty/kitty.conf"'

rm -f "$HOME/.config/kitty/atelier.conf" "$HOME/.config/kitty/kitty.conf"
check 'kitty integration removes files it creates on restore' 'PATH="$HOME/mock-bin:$PATH" ATELIER_TERMINAL=kitty a use dracula && [ -f "$HOME/.config/kitty/atelier.conf" ] && PATH="$HOME/mock-bin:$PATH" ATELIER_TERMINAL=kitty a restore && [ ! -e "$HOME/.config/kitty/atelier.conf" ] && [ ! -e "$HOME/.config/kitty/kitty.conf" ]'

cat > "$HOME/unknown.preset" <<'PRESET'
name=Unknown
background=#111111
foreground=#ffffff
palette=#000000 #ff0000 #00ff00 #ffff00 #0000ff #ff00ff #00ffff #ffffff #555555 #ff5555 #55ff55 #ffff55 #5555ff #ff55ff #55ffff #eeeeee
not_a_real_key=value
PRESET
check 'rejects unknown preset key' '! a validate "$HOME/unknown.preset"'

cat > "$HOME/duplicate.preset" <<'PRESET'
name=Duplicate
background=#111111
foreground=#ffffff
background=#000000
palette=#000000 #ff0000 #00ff00 #ffff00 #0000ff #ff00ff #00ffff #ffffff #555555 #ff5555 #55ff55 #ffff55 #5555ff #ff55ff #55ffff #eeeeee
PRESET
check 'rejects duplicate preset key' '! a validate "$HOME/duplicate.preset"'

cat > "$HOME/contrast.preset" <<'PRESET'
name=Low Contrast
background=#ffffff
foreground=#eeeeee
palette=#000000 #ff0000 #00ff00 #ffff00 #0000ff #ff00ff #00ffff #ffffff #555555 #ff5555 #55ff55 #ffff55 #5555ff #ff55ff #55ffff #eeeeee
PRESET
check 'rejects unreadable preset contrast' '! a validate "$HOME/contrast.preset"'

check 'terminal adapter discovery lists supported emulators' 'a terminal list | grep -q windows-terminal && a terminal list | grep -q wezterm && a terminal list | grep -q ghostty'
check 'terminal detection reports the current shell and platform' 'ATELIER_TERMINAL=kitty a terminal detect | grep -q "Terminal:  kitty"'
check 'terminal detection recognizes Ghostty terminal identification' 'TERM=xterm-ghostty a terminal detect | grep -q "Terminal:  ghostty"'
check 'Ghostty configuration path respects XDG_CONFIG_HOME' 'XDG_CONFIG_HOME="$HOME/ghostty-config/" ATELIER_TERMINAL=ghostty a terminal detect | grep -q "$HOME/ghostty-config/ghostty/config.ghostty"'
check 'exports native theme formats for all supported emulators' 'for adapter in kitty wezterm alacritty foot contour windows-terminal ghostty; do a terminal export nord "$adapter" "$HOME/$adapter.theme" || exit 1; done && grep -q "foreground" "$HOME/kitty.theme" && grep -q "config.color_scheme =" "$HOME/wezterm.theme" && grep -q "config.color_schemes" "$HOME/wezterm.theme" && grep -q "\\[colors.primary\\]" "$HOME/alacritty.theme" && grep -q "\\[colors\\]" "$HOME/foot.theme" && grep -q "color_schemes:" "$HOME/contour.theme" && grep -q "atelier-nord:" "$HOME/contour.theme" && grep -q "  default:" "$HOME/contour.theme" && grep -q "      default:" "$HOME/contour.theme" && grep -q "    bright:" "$HOME/contour.theme" && grep -q "background =" "$HOME/ghostty.theme" && grep -q "palette = 15=" "$HOME/ghostty.theme" && "$PYTHON" -m json.tool "$HOME/windows-terminal.theme" >/dev/null'
check 'terminal theme export refuses to overwrite existing files' '! a terminal export nord kitty "$HOME/kitty.theme"'

check 'creates portable config bundle with personal data' 'a clone nord bundle-theme && a library tags bundle-theme transfer,portable && a library collection bundle-theme migration && a revise bundle-theme prompt_symbol "»" && a use bundle-theme && a set prompt_name "Bundle Profile" && a profile create bundle-work bundle-theme kitty zsh && a bundle export "$HOME/atelier-config.tar.gz"'
check 'inspects portable config bundle metadata' 'a bundle inspect "$HOME/atelier-config.tar.gz" | grep -q "Profiles: 1"'
check 'imports a validated bundle into a clean configuration' 'ATELIER_CONFIG_HOME="$HOME/restored-config" a bundle import "$HOME/atelier-config.tar.gz" && [ -f "$HOME/restored-config/presets/bundle-theme.preset" ] && [ -f "$HOME/restored-config/profiles/bundle-work.profile" ] && [ -f "$HOME/restored-config/overrides/bundle-theme.conf" ] && [ -f "$HOME/restored-config/history/bundle-theme/000001.preset" ] && grep -qx "tags=transfer,portable" "$HOME/restored-config/presets/bundle-theme.preset" && grep -qx "collection=migration" "$HOME/restored-config/presets/bundle-theme.preset" && [ ! -f "$HOME/restored-config/state/active" ]'
check 'bundle import is merge-only and rejects conflicts' '! ATELIER_CONFIG_HOME="$HOME/restored-config" a bundle import "$HOME/atelier-config.tar.gz" && [ -f "$HOME/restored-config/presets/bundle-theme.preset" ]'
check 'bundle export never overwrites an existing archive' '! a bundle export "$HOME/atelier-config.tar.gz"'
mkdir -p "$HOME/malicious-bundle"
(cd "$HOME" && "$PYTHON" -c 'import io,tarfile; t=tarfile.open("malicious.tar.gz", "w:gz"); d=b"payload\n"; i=tarfile.TarInfo("../escape"); i.size=len(d); t.addfile(i, io.BytesIO(d)); t.close()')
check 'bundle import rejects archive path traversal' '! ATELIER_CONFIG_HOME="$HOME/malicious-target" a bundle import "$HOME/malicious.tar.gz" && [ ! -e "$HOME/malicious-target/escape" ]'
(cd "$HOME" && "$PYTHON" -c 'import tarfile; t=tarfile.open("symlink.tar.gz", "w:gz"); i=tarfile.TarInfo("atelier-bundle/presets/linked.preset"); i.type=tarfile.SYMTYPE; i.linkname="/etc/passwd"; t.addfile(i); t.close()')
[ -f "$HOME/symlink.tar.gz" ] || exit 1
check 'bundle import rejects symbolic-link entries' '! ATELIER_CONFIG_HOME="$HOME/symlink-target" a bundle import "$HOME/symlink.tar.gz" && [ ! -e "$HOME/symlink-target/presets/linked.preset" ]'

mkdir -p "$HOME/sample-extension"
cat > "$HOME/sample-extension/plugin.ini" <<'MANIFEST'
id=sample-extension
name=Sample Extension
version=1.2.3
api_version=1
description=Local test extension
entry_bash=run.sh
MANIFEST
cat > "$HOME/sample-extension/run.sh" <<'PLUGIN'
printf 'PLUGIN:%s:%s:%s\n' "$ATELIER_PLUGIN_ID" "$ATELIER_PLUGIN_API_VERSION" "$ATELIER_ACTIVE_PRESET"
printf 'ARG:%s\n' "$1"
PLUGIN
check 'installs a local extension without enabling it' 'a plugin install "$HOME/sample-extension" && ! a plugin run sample-extension && a plugin list | grep -q "sample-extension.*disabled"'
check 'plugin inspection reports its API and entry point' 'a plugin inspect sample-extension | grep -q "API version:  1" && a plugin inspect sample-extension | grep -q "Bash entry:   run.sh"'
check 'diagnostics report installed extension state' 'a plugin enable sample-extension >/dev/null && a doctor | grep -q "Extension: sample-extension (enabled)"'
check 'enabled plugin receives a stable runtime context and arguments' 'a plugin enable sample-extension >/dev/null && a plugin run sample-extension "argument value" | grep -q "ARG:argument value" && a plugin run sample-extension | grep -q "PLUGIN:sample-extension:1:"'
check 'enabled plugins cannot be removed until disabled' '! a plugin remove sample-extension'
check 'disabled plugins cannot execute and can be removed' 'a plugin disable sample-extension && ! a plugin run sample-extension && a plugin remove sample-extension && ! a plugin inspect sample-extension'
cat > "$HOME/bad-extension.ini" <<'MANIFEST'
id=bad-extension
id=other-id
name=Bad Extension
version=1.0.0
api_version=1
entry_bash=run.sh
MANIFEST
mkdir -p "$HOME/bad-extension" && cp "$HOME/bad-extension.ini" "$HOME/bad-extension/plugin.ini" && cp "$HOME/sample-extension/run.sh" "$HOME/bad-extension/run.sh"
check 'rejects duplicate extension manifest keys' '! a plugin install "$HOME/bad-extension"'
mkdir -p "$HOME/symlink-extension"
cat > "$HOME/symlink-extension/plugin.ini" <<'MANIFEST'
id=symlink-extension
name=Symlink Extension
version=1.0.0
api_version=1
entry_bash=run.sh
MANIFEST
ln -s "$HOME/sample-extension/run.sh" "$HOME/symlink-extension/run.sh"
check 'rejects symbolic-link extension entry points' '! a plugin install "$HOME/symlink-extension"'
mkdir -p "$HOME/injection-extension"
cat > "$HOME/injection-extension/plugin.ini" <<'MANIFEST'
id=injection-extension
name=$(touch marker)
version=1.0.0
api_version=1
entry_bash=run.sh
MANIFEST
cp "$HOME/sample-extension/run.sh" "$HOME/injection-extension/run.sh"
check 'plugin manifests are parsed as data and reject executable-looking metadata' '! a plugin install "$HOME/injection-extension" && [ ! -e "$HOME/marker" ]'

check 'restore keeps plugin activation' 'a plugin install examples/extensions/hello-world && a plugin enable hello-world && a restore && a plugin list | grep -q "hello-world.*enabled" && a plugin disable hello-world && a plugin remove hello-world'
check 'apply keeps the installer PATH line' 'printf "export PATH=/x:\$PATH # atelier-path\n" > "$HOME/$bashrc" && ATELIER_SHELL=bash a use nord && grep -q "# atelier-path$" "$HOME/$bashrc"'
check 'apply and restore keep a symlinked startup file and its mode' 'rm -f "$HOME/$bashrc" && printf "export KEEP=1\n" > "$HOME/bashrc.real" && chmod 644 "$HOME/bashrc.real" && ln -s bashrc.real "$HOME/$bashrc" && ATELIER_SHELL=bash a use nord && ATELIER_SHELL=bash a use dracula && [ -L "$HOME/$bashrc" ] && grep -q "# atelier$" "$HOME/bashrc.real" && ATELIER_SHELL=bash a restore && [ -L "$HOME/$bashrc" ] && [ -n "$(find "$HOME/bashrc.real" -perm 644)" ] && grep -qx "export KEEP=1" "$HOME/bashrc.real"'
check 'restore cleans startup files of other shells' 'ATELIER_SHELL=bash a use nord && ATELIER_SHELL=zsh a use nord && ATELIER_SHELL=fish a use nord && ATELIER_SHELL=zsh a restore && ! grep -q "# atelier$" "$HOME/$bashrc" "$HOME/.zshrc" "$HOME/.config/fish/config.fish"'
if [ "$(uname -s)" = Linux ]; then
  check 'startup script replays opacity' 'a use nord && a set opacity 80 && grep -q "_NET_WM_WINDOW_OPACITY 3435973836" "$HOME/.config/atelier/apply" && sh -n "$HOME/.config/atelier/apply" && DISPLAY= sh "$HOME/.config/atelier/apply" && a reset opacity && a restore'
fi
mkdir -p "$HOME/contour-test"; printf '# my note\ndefault_profile: main\nprofiles:\n  main:\n    font:\n      size: 10\n' > "$HOME/contour-test/contour.yml"
check 'contour font change never drops comments' 'PATH="$HOME/mock-bin-contour:$PATH" ATELIER_CONTOUR_CONFIG="$HOME/contour-test/contour.yml" ATELIER_TERMINAL=contour a use dracula && grep -qx "# my note" "$HOME/contour-test/contour.yml" && ATELIER_CONTOUR_CONFIG="$HOME/contour-test/contour.yml" a restore'

# Render the generated prompts in real shells, where they are installed.
a use nord >/dev/null 2>&1
a set prompt_layout '[{status}]{dir}{git}{sym}' >/dev/null 2>&1
check 'bash prompt shows the last exit status' '[ "${BASH_VERSINFO[0]}" -lt 5 ] && [ "${BASH_VERSINFO[1]}" -lt 4 ] || "$BASH" --norc -c "source \"$HOME/.config/atelier/prompt.bash\"; cd /; false; eval \"\$PROMPT_COMMAND\"; printf %s \"\${PS1@P}\"" | grep -Fq "[1]"'
if command -v fish >/dev/null 2>&1; then
  ATELIER_SHELL=fish a set prompt_symbol '>' >/dev/null 2>&1
  check 'fish prompt is not blank outside a git repository' 'fish -N -c "source \"$HOME/.config/atelier/prompt.fish\"; cd /; false; fish_prompt" | grep -Fq "[1]"'
  a reset prompt_symbol >/dev/null 2>&1
fi
if command -v zsh >/dev/null 2>&1; then
  ATELIER_SHELL=zsh a set prompt_symbol '>' >/dev/null 2>&1
  check 'zsh prompt shows the last exit status' 'zsh -f -c "source \"$HOME/.config/atelier/prompt.zsh\"; cd /; false; print -P -- \"\$PROMPT\"" | grep -Fq "[1]"'
  a reset prompt_symbol >/dev/null 2>&1
fi
a reset prompt_layout >/dev/null 2>&1

check 'installer rejects an empty prefix' '! "$BASH" install.sh --prefix ""'
check 'installer rejects the filesystem root as a prefix' '! "$BASH" install.sh --prefix /'
INSTALL_PREFIX="$HOME/package dir's"
check 'installer packages the new modules and a launcher with a complex path' '"$BASH" install.sh --prefix "$INSTALL_PREFIX" && "$INSTALL_PREFIX/bin/atelier" version | grep -q "atelier 5.0.0" && "$INSTALL_PREFIX/bin/atelier" theme inspect dracula | grep -q "Text/background" && "$INSTALL_PREFIX/bin/atelier" profile list | grep -q "PROFILE" && "$INSTALL_PREFIX/bin/atelier" plugin list | grep -q "PLUGIN"'
check 'installer uninstalls cleanly' '"$BASH" install.sh --prefix "$INSTALL_PREFIX" --uninstall && [ ! -e "$INSTALL_PREFIX/bin/atelier" ]'
check 'installer creates its launcher under a separate temporary directory' 'mkdir -p "$HOME/temp directory" && TMPDIR="$HOME/temp directory" "$BASH" install.sh --prefix "$HOME/temp-launcher-prefix" && [ -x "$HOME/temp-launcher-prefix/bin/atelier" ] && [ -z "$(find "$HOME/temp directory" -type f -name "atelier-launcher.*" -print -quit)" ] && "$BASH" install.sh --prefix "$HOME/temp-launcher-prefix" --uninstall'
check 'installer normalizes a relative prefix' '"$BASH" install.sh --prefix "relative install prefix" && [ -x "$PWD/relative install prefix/bin/atelier" ] && "$BASH" install.sh --prefix "relative install prefix" --uninstall && [ ! -e "$PWD/relative install prefix/share/atelier" ] && [ ! -e "$PWD/relative install prefix/bin/atelier" ]'
check 'installer preserves symlinked shell startup files on uninstall' 'mkdir -p "$HOME/installer-symlink-home" && printf "export KEEP_ME=1\n" > "$HOME/installer-symlink-home/bashrc.real" && ln -s bashrc.real "$HOME/installer-symlink-home/$bashrc" && HOME="$HOME/installer-symlink-home" SHELL=/bin/bash "$BASH" install.sh --prefix "$HOME/installer-symlink-home/installer-symlink-prefix" && [ -L "$HOME/installer-symlink-home/$bashrc" ] && grep -q "# atelier-path$" "$HOME/installer-symlink-home/bashrc.real" && HOME="$HOME/installer-symlink-home" "$BASH" install.sh --prefix "$HOME/installer-symlink-home/installer-symlink-prefix" --uninstall && [ -L "$HOME/installer-symlink-home/$bashrc" ] && grep -q "export KEEP_ME=1" "$HOME/installer-symlink-home/bashrc.real" && ! grep -q "# atelier-path$" "$HOME/installer-symlink-home/bashrc.real"'
check 'theme colour analysis reports RGB, HSL and contrast' 'a theme color "#4B8BBE" | grep -q "RGB:          75, 139, 190" && a theme color "#4B8BBE" | grep -q "HSL:" && a theme color "#4B8BBE" | grep -q "Suggested text:"'
check 'theme colour analysis rejects malformed hex values' '! a theme color "#12345G"'
check 'theme harmony generator accepts complementary palettes' 'a theme generate harmony-test 205 dark nord complementary && grep -q "complementary harmony" "$HOME/.config/atelier/presets/harmony-test.preset" && a validate "$HOME/.config/atelier/presets/harmony-test.preset"'
check 'theme harmony generator rejects unknown harmony modes' '! a theme generate harmony-invalid 205 dark nord random'
check 'theme editor protects built-in presets' '! a theme edit nord background "#101010"'
check 'theme editor writes a reversible colour-role revision' 'a clone nord workbench-test && a theme edit workbench-test background "#101820" && grep -qx "background=#101820" "$HOME/.config/atelier/presets/workbench-test.preset" && [ -f "$HOME/.config/atelier/history/workbench-test/000001.preset" ]'
check 'theme editor supports an individual ANSI palette slot' 'a theme edit workbench-test palette.4 "#4B8BBE" && awk -F= '\''$1=="palette" {split($2,a," "); exit !(a[5]=="#4B8BBE")}'\'' "$HOME/.config/atelier/presets/workbench-test.preset"'
check 'theme editor rejects palette slots outside zero to fifteen' '! a theme edit workbench-test palette.16 "#4B8BBE"'
check 'theme editor rejects invalid contrast changes without recording a revision' '! a theme edit workbench-test foreground "#111111" && [ "$(find "$HOME/.config/atelier/history/workbench-test" -name "*.preset" | wc -l | tr -d " ")" -eq 2 ]'
check 'edited workbench themes can be removed after switching away' 'a delete workbench-test && a delete harmony-test'

check 'snapshot creates a complete personal configuration restore point' 'a clone nord snapshot-theme && a library tags snapshot-theme recovery,local && a library collection snapshot-theme checkpoints && a revise snapshot-theme prompt_symbol "»" && a profile create snapshot-profile snapshot-theme "*" "*" && a use snapshot-theme && a set prompt_symbol "◆" && a snapshot create checkpoint-one'
check 'snapshot inspection validates metadata and content' 'a snapshot inspect checkpoint-one | grep -q "Active:    snapshot-theme" && a snapshot inspect checkpoint-one | grep -q "Profiles:  2"'
check 'snapshot list includes created restore point' 'a snapshot list | grep -q checkpoint-one'
check 'snapshot restore requires explicit confirmation' '! a snapshot restore checkpoint-one'
check 'snapshot restore replaces the personal library and active selection' 'a use nord && a profile delete snapshot-profile && a delete snapshot-theme && a snapshot restore checkpoint-one --yes && [ -f "$HOME/.config/atelier/presets/snapshot-theme.preset" ] && [ -f "$HOME/.config/atelier/profiles/snapshot-profile.profile" ] && [ "$(a show | sed -n "s/^preset=//p")" = snapshot-theme ] && grep -qx "prompt_symbol=◆" "$HOME/.config/atelier/overrides/snapshot-theme.conf"'
check 'snapshot restore creates an automatic safety copy' 'a snapshot list | grep -q before-restore-'
check 'snapshot restore retains preset revision history' '[ -f "$HOME/.config/atelier/history/snapshot-theme/000001.preset" ] && grep -qx "tags=recovery,local" "$HOME/.config/atelier/presets/snapshot-theme.preset" && grep -qx "collection=checkpoints" "$HOME/.config/atelier/presets/snapshot-theme.preset"'
check 'snapshot deletion removes only the selected archive' 'a snapshot delete checkpoint-one && [ ! -f "$HOME/.config/atelier/snapshots/checkpoint-one.tar.gz" ] && a snapshot list | grep -q before-restore-'
check 'snapshot names reject path traversal' '! a snapshot create ../escape'
mkdir -p "$HOME/malicious-snapshots"
(cd "$HOME" && "$PYTHON" -c 'import io,tarfile; t=tarfile.open("malicious-snapshot.tar.gz", "w:gz"); d=b"malicious\\n"; i=tarfile.TarInfo("atelier-snapshot/../escape"); i.size=len(d); t.addfile(i, io.BytesIO(d)); t.close()')
cp "$HOME/malicious-snapshot.tar.gz" "$HOME/.config/atelier/snapshots/malicious.tar.gz"
check 'snapshot inspection rejects archive path traversal' '! a snapshot inspect malicious && [ ! -e "$HOME/.config/atelier/escape" ]'
rm -f "$HOME/.config/atelier/snapshots/malicious.tar.gz"
(cd "$HOME" && "$PYTHON" -c 'import tarfile; t=tarfile.open("malicious-link.tar.gz", "w:gz"); i=tarfile.TarInfo("atelier-snapshot/presets/linked.preset"); i.type=tarfile.SYMTYPE; i.linkname="/etc/passwd"; t.addfile(i); t.close()')
cp "$HOME/malicious-link.tar.gz" "$HOME/.config/atelier/snapshots/malicious-link.tar.gz"
check 'snapshot inspection rejects symbolic-link archive entries' '! a snapshot inspect malicious-link'
rm -f "$HOME/.config/atelier/snapshots/malicious-link.tar.gz"
ln -s "$HOME/.config/atelier/presets/nord.preset" "$HOME/.config/atelier/presets/unsafe-link.preset"
check 'snapshot creation rejects symbolic links in the personal library' '! a snapshot create symlink-source'
rm -f "$HOME/.config/atelier/presets/unsafe-link.preset"

check 'restore' 'a restore'

if (( fail )); then
  printf '\n%d check(s) failed:\n' "${#failed[@]}"
  printf '  %s\n' "${failed[@]}"
fi
exit "$fail"
