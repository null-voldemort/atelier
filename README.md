# Atelier

Atelier 5.0.0 changes how your terminal looks using editable presets: colours, cursor, prompt, syntax colours, font and transparency.

- [Install on Windows](#install-on-windows)
- [Install on Linux or macOS](#install-on-linux-or-macos)
- [Basic commands](#basic-commands)
- [Editions](#editions)
- [More features (Bash edition)](#more-features-bash-edition)
- [Extensions](#extensions)
- [Reference](#reference)

## Install on Windows

Needs PowerShell 5.1 or newer. Bash is not required. Windows Terminal is recommended.

1. Extract the zip.
2. Double-click **`Install.cmd`** in the main folder.
3. If asked to allow local scripts (`RemoteSigned`), type `y`. The themed prompt needs this.
4. Open a **new** PowerShell window and run `atelier use nord`.

To remove it, double-click **`Uninstall.cmd`**. Your presets and settings are kept.

The files in the `windows` folder are used by the installer. You don't need to run them.

<details>
<summary>Installing from a terminal, and what gets changed</summary>

Run `.\windows\install.cmd -InstallPromptIntegration` to install, or `.\windows\install.cmd -Uninstall` to remove. Leave out `-InstallPromptIntegration` to install the command without the prompt.

The program is copied to `%LOCALAPPDATA%\Programs\Atelier`, and its `bin` folder is added to your user PATH. The prompt is set up for Windows PowerShell 5.1 and PowerShell 7. Uninstalling removes the PATH entry and the prompt block.

</details>

## Install on Linux or macOS

Needs Bash 4 or newer. macOS ships an older Bash, so install a newer one first.

```sh
bash install.sh
```

| Option | Command |
|---|---|
| Install for all users | `bash install.sh --system` |
| Install to a custom folder | `bash install.sh --prefix PATH` |
| Uninstall | `bash install.sh --uninstall` (use the same `--prefix` as before) |

Settings and personal presets stay in your home configuration directory.

## Basic commands

These work in both editions.

Wherever you type a preset name for `use`, `preview` or `info`, you can type its list number instead. Numbers can change when you add presets.

```sh
atelier list                      # show numbered presets and pick one
atelier use                       # pick a preset from a numbered list
atelier use 14                    # apply preset number 14
atelier preview dracula           # see its colours without applying
atelier info dracula              # see its details
atelier use dracula               # apply it
atelier set prompt_symbol λ       # change one setting
atelier reset prompt_symbol       # undo that change
atelier restore                   # undo Atelier's terminal changes
atelier doctor                    # check for problems
atelier validate ./my.preset      # check a preset file
atelier import ./my.preset        # add a preset
atelier export dracula ./my.preset   # save a preset to a file (won't overwrite)
```

### Theme library

Search covers preset ID, name, description, tags and collection.

```sh
atelier library list
atelier library list --tag dark
atelier library list --collection workstation
atelier library search "blue minimal"
atelier library collections
atelier library info nord
```

To organize your own presets (built-in ones are read-only). In PowerShell, which has no `clone`, make your own copy like this first:

```sh
atelier export nord ./nord-soft.preset
atelier import ./nord-soft.preset
```

Then:

```sh
atelier library tags nord-soft dark,blue,minimal    # replace all tags
atelier library tag-add nord-soft compact
atelier library tag-remove nord-soft blue
atelier library collection nord-soft workstation
```

A preset can have up to eight unique tags and one collection. Pass `--clear` to remove tags or a collection.

## Editions

| | Bash edition | PowerShell edition |
|---|---|---|
| Runs on | Linux, macOS, WSL, Git Bash, MSYS2 | Native Windows |
| Basic commands, library, extensions | Yes | Yes |
| Interactive menu (`atelier` alone) | Yes | No, shows help |
| Theme studio, profiles, revisions, bundles, snapshots, terminal export, completions | Yes | No |
| Sets font and transparency | Some terminals (see [Reference](#reference)) | No |

To use Bash-only features on Windows, run the Bash edition in WSL, Git Bash or MSYS2.

## More features (Bash edition)

Run `atelier` on its own to open the interactive menu.

### Create and edit presets

```sh
atelier create midnight-slate dracula   # guided editor, starting from dracula
atelier clone nord nord-soft            # copy into your library
atelier save my-terminal                # save the current look
atelier delete nord-soft
```

- In `create`, press Enter to keep each suggested value. Without a base preset, it uses the active one, or Dracula.
- `delete` only removes your own presets. Switch away from the active preset first, and remove it from any terminal profile.
- Your presets take priority over built-in ones with the same ID. `import` and `clone` reject duplicate IDs.

### Themes

```sh
atelier theme inspect nord                             # check contrast
atelier theme generate ocean 205 dark nord complementary
atelier theme color '#4B8BBE'                          # RGB, HSL, luminance, contrast
atelier theme workbench ocean
atelier theme edit ocean palette.4 '#5AA7D8'
atelier theme export nord css ./nord.css               # or json
```

Generated themes can be dark or light, using classic, analogous, complementary, triadic or split-complementary colours. They take prompt, font and terminal settings from the base preset, and go in the `generated` collection with tags.

### Revision history

```sh
atelier revise ocean prompt_symbol '»'
atelier history ocean
atelier rollback ocean 1
```

Each change to a personal preset, including tags, saves the previous version first. Rollback also keeps the version it replaces.

### Prompt layout

```sh
atelier prompt studio
atelier prompt tokens
atelier prompt preview
```

Available tokens: `{name}`, `{dir}`, `{git}`, `{time}`, `{sym}`, `{nl}`, `{user}`, `{host}`, `{status}`.

### Terminal profiles

A profile links a preset to a terminal and shell.

```sh
atelier profile create work nord kitty zsh
atelier profile update work dracula
atelier profile auto
```

Terminal and shell default to the current ones, and `*` works as a fallback. `auto` picks the most specific match and reports a tie instead of guessing.

### Export to terminal apps

```sh
atelier terminal detect
atelier terminal list
atelier terminal export nord kitty ./nord-kitty.conf
```

Supported: Kitty, WezTerm, Alacritty, Foot, Contour, Windows Terminal and Ghostty. Export never edits your existing terminal settings; you add the file yourself.

| Terminal | What you get |
|---|---|
| WezTerm | A complete Lua configuration |
| Contour | A `color_schemes` fragment with the required `default` scheme. When merging into an existing file, add only the `atelier-*` entry. |
| Windows Terminal | A JSON object for the `schemes` list in `settings.json` |
| Ghostty | A `config.ghostty` file |

`detect` is only a hint. Portable or custom installs may use a different config location.

### Bundles (move to another computer)

```sh
atelier bundle export ./atelier-backup.tar.gz
atelier bundle inspect ./atelier-backup.tar.gz
atelier bundle import ./atelier-backup.tar.gz
```

- Includes personal presets, profiles, overrides and revision history.
- Excludes built-in presets, shell startup files and terminal settings.
- Import only adds to unused destinations. It never overwrites existing settings or the active preset, and rejects conflicts and unsafe paths.
- Needs `tar` and `gzip`. Limit: 25 MB compressed, 50 MB uncompressed.

### Snapshots (local restore points)

```sh
atelier snapshot create before-experiment
atelier snapshot list
atelier snapshot inspect before-experiment
atelier snapshot restore before-experiment --yes
atelier snapshot delete before-experiment
```

- Includes personal presets, profiles, overrides, history and the active preset.
- Excludes shell startup files, terminal settings, extensions and built-in presets.
- **Restore replaces your current data.** It needs `--yes` and first creates a `before-restore-*` safety snapshot. Files are validated before replacement, and a failed restore is rolled back.

### Shell completions

```sh
atelier completions bash    # or zsh, fish
```

Add the printed text to your shell's completion setup.

## Extensions

> **Warning:** extensions run with your user permissions and are not sandboxed. Read the code before enabling one.

```sh
atelier plugin list
atelier plugin install ./examples/extensions/hello-world
atelier plugin inspect hello-world
atelier plugin enable hello-world
atelier plugin run hello-world Atelier
atelier plugin disable hello-world
atelier plugin remove hello-world
```

Extensions install from local folders only and start disabled. Disable one before removing it.

An extension is a folder with `plugin.ini` and a Bash script, a PowerShell script, or both:

```ini
id=hello-world
name=Hello World
version=1.0.0
api_version=1
description=Example cross-platform extension
entry_bash=run.sh
entry_powershell=run.ps1
```

Scripts receive any arguments after the extension ID, plus these variables: `ATELIER_PLUGIN_ID`, `ATELIER_PLUGIN_VERSION`, `ATELIER_PLUGIN_API_VERSION`, `ATELIER_PLUGIN_DIR`, `ATELIER_PLUGIN_CONFIG`, `ATELIER_PLUGIN_ROOT`, `ATELIER_ACTIVE_PRESET`. The manifest is read as data and never executed.

## Reference

### Preset files

Presets are plain `key=value` files. They are never executed. They must be regular files, not symbolic links. Changes that would make text or the prompt unreadable are rejected. See [PRESETS.md](PRESETS.md) for all fields and an example.

### Shells, fonts and transparency

- The terminal must support the OSC and ANSI escape sequences used for live colour and cursor changes.
- The Bash edition supports Bash, Zsh and Fish prompts.
- Command highlighting uses Fish's built-in highlighter, `zsh-syntax-highlighting` (Zsh) or `ble.sh` (Bash).
- Individual programs can override output colours.
- Font settings work in kitty, xfce4-terminal and Contour. Contour needs Python with `ruamel.yaml` (`PyYAML` only works if the config has no comments). In other terminals, set the font in their preferences.
- Transparency needs Linux X11, a compositor and `xprop`.

### Configuration

Settings are kept in your system's user configuration directory.

| Variable | Effect |
|---|---|
| `ATELIER_CONFIG_HOME` | Sets the exact configuration directory |
| `XDG_CONFIG_HOME` | Respected where defined |
| `ATELIER_SHELL` | Overrides shell detection |
| `ATELIER_TERMINAL` | Overrides terminal detection |

### Development

```sh
bash tests/run.sh
```

Windows tests are in `tests/windows-smoke.ps1` and run in CI.
