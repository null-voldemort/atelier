# Preset format

A preset is one UTF-8 text file named `presets/<id>.preset`. The ID uses 1–48 lowercase letters, numbers and hyphens, and begins with a letter or number. Preset files contain plain data; they are parsed and never sourced as shell code.

## Structure

Use one `key=value` entry per line. Blank lines and lines beginning with `#` are ignored. Do not quote values or put spaces around `=`. Each key may appear once.

| Key | Requirement | Value |
|---|---|---|
| `name` | Required | Display name, up to 120 characters |
| `description` | Optional | Short description, up to 120 characters |
| `tags` | Optional | Comma-separated list of up to eight unique lowercase tags; each uses letters, numbers and hyphens |
| `collection` | Optional | One lowercase collection slug, up to 32 characters |
| `background` | Required | `#RRGGBB` |
| `foreground` | Required | `#RRGGBB`; at least 4.5:1 contrast against the background |
| `cursor_color` | Optional | `#RRGGBB` |
| `palette` | Required | Exactly 16 `#RRGGBB` colours, space-separated in ANSI order 0–15 |
| `cursor_shape` | Optional | `block`, `underline` or `bar`, optionally followed by `-steady` |
| `opacity` | Optional | Integer from 50 to 100 |
| `font` | Optional | Installed monospace family |
| `font_size` | Optional | Integer from 6 to 48 |
| `prompt_layout` | Optional | Text using `{name}`, `{dir}`, `{git}`, `{time}`, `{sym}`, `{nl}`, `{user}`, `{host}` and `{status}` |
| `prompt_name`, `prompt_symbol` | Optional | Short prompt text |
| `name_color`, `dir_color`, `git_color`, `symbol_color` | Optional | `#RRGGBB` or `red`, `green`, `yellow`, `blue`, `purple`, `cyan`, `white` |
| `output_color` | Optional | `#RRGGBB`; empty uses the foreground |
| `syntax` | Optional | `default` or `multi` |
| `syn_command`, `syn_keyword`, `syn_string`, `syn_option`, `syn_variable`, `syn_comment`, `syn_error`, `syn_path` | Optional | `#RRGGBB`; empty uses the preset palette |

Tags and collection are library metadata, not terminal appearance settings. Organize personal presets with `atelier library tags <id> <tag,...>` and `atelier library collection <id> <collection>`. Each metadata change creates a reversible revision. Built-in presets cannot be modified.

Prompt text must not contain quotes, `$`, backticks, backslashes or unknown `{placeholders}`. `{user}`, `{host}` and `{status}` resolve to the active account, short host name and previous command exit status. The same placeholders are supported when the Starship integration is active. Optional text and colour values may be left empty where the field supports an empty value.

Prompt and output colours are checked for a minimum contrast of 3:1 against the background. The same checks run against the complete effective preset after personal overrides are merged, so an override cannot make an otherwise valid preset unreadable. Duplicate, unknown or protected override keys are rejected. Preset, override and active-selection files must be regular files rather than symbolic links. The diagnostics command checks the active selection and each effective preset for invalid configuration. Keep palette slots close to their conventional meaning: 1 red, 2 green, 3 yellow, 4 blue, 5 magenta/purple, 6 cyan and 7 light foreground. The theme generator anchors the supplied hue to the blue slot and rotates the remaining hues while preserving this ANSI role order.

## Example

```ini
name=Midnight Slate
description=Cool slate tones with a compact two-line prompt
background=#171c26
foreground=#e6edf7
cursor_color=#8cc8ff
palette=#171c26 #e06c75 #98c379 #e5c07b #61afef #c678dd #56b6c2 #e6edf7 #5c6370 #e06c75 #98c379 #e5c07b #61afef #c678dd #56b6c2 #ffffff
cursor_shape=bar-steady
opacity=96
font=JetBrains Mono
font_size=12
prompt_layout=╭─ {name}{dir}{git}{nl}╰─{sym}
prompt_name=
prompt_symbol=❯
tags=dark,blue,compact
collection=personal
name_color=#c678dd
dir_color=#56b6c2
git_color=#e5c07b
symbol_color=#61afef
output_color=
syntax=default
```

## Validate and install

```sh
atelier validate presets/midnight-slate.preset
atelier use midnight-slate
```

The validator checks required fields, unknown and duplicate keys, value types, prompt placeholders, palette size and contrast. Run `bash tests/run.sh` before sharing changes.
