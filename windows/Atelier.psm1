if ($PSVersionTable.PSVersion -lt [Version]'5.1') {
    throw 'Atelier requires Windows PowerShell 5.1 or PowerShell 7 or newer.'
}
$script:AtelierVersion = '5.0.0'
$script:AtelierRoot = if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'presets') -PathType Container) { $PSScriptRoot } else { Split-Path -Parent $PSScriptRoot }
$script:AtelierKnownKeys = @(
    'background', 'foreground', 'cursor_color', 'palette', 'cursor_shape', 'opacity',
    'font', 'font_size', 'prompt_layout', 'prompt_name', 'prompt_symbol',
    'name_color', 'dir_color', 'git_color', 'symbol_color', 'output_color',
    'syntax', 'syn_command', 'syn_keyword', 'syn_string', 'syn_option',
    'syn_variable', 'syn_comment', 'syn_error', 'syn_path', 'tags', 'collection'
)

function Get-AtelierPaths {
    if ($env:ATELIER_CONFIG_HOME) {
        $config = $env:ATELIER_CONFIG_HOME
    } elseif ($env:XDG_CONFIG_HOME) {
        $config = Join-Path $env:XDG_CONFIG_HOME 'atelier'
    } elseif ($env:APPDATA) {
        $config = Join-Path $env:APPDATA 'Atelier'
    } else {
        $config = Join-Path $HOME '.config/atelier'
    }

    $paths = @{
        Config = $config
        Presets = Join-Path $config 'presets'
        Overrides = Join-Path $config 'overrides'
        State = Join-Path $config 'state'
        BuiltinPresets = Join-Path $script:AtelierRoot 'presets'
        Active = Join-Path $config 'active'
        LegacyActive = Join-Path (Join-Path $config 'state') 'active'
        Plugins = Join-Path $config 'plugins'
        History = Join-Path $config 'history'
        PluginEnabled = Join-Path (Join-Path $config 'state') 'plugins.enabled'
    }
    foreach ($directory in @($paths.Config, $paths.Presets, $paths.Overrides, $paths.State, $paths.Plugins, $paths.History)) {
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
            New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop | Out-Null
        }
    }
    return $paths
}

function Test-AtelierId {
    param([Parameter(Mandatory = $true)][string]$Id)
    return ($Id -cmatch '^[a-z0-9][a-z0-9-]{0,47}$')
}

function Get-AtelierPresetPath {
    param([Parameter(Mandatory = $true)][string]$Id)
    if (-not (Test-AtelierId $Id)) { throw "Invalid preset ID: $Id" }
    $paths = Get-AtelierPaths
    $personal = Join-Path $paths.Presets "$Id.preset"
    $builtin = Join-Path $paths.BuiltinPresets "$Id.preset"
    foreach ($candidate in @($personal, $builtin)) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            $item = Get-Item -LiteralPath $candidate -Force
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Preset file must not be a link: $candidate" }
            return $candidate
        }
    }
    throw "Preset not found: $Id"
}

function Get-AtelierActiveId {
    $paths = Get-AtelierPaths
    $activePath = $paths.Active
    $item = Get-Item -LiteralPath $activePath -Force -ErrorAction SilentlyContinue
    if (-not $item) {
        # Selections written by earlier PowerShell builds lived under state/.
        $activePath = $paths.LegacyActive
        $item = Get-Item -LiteralPath $activePath -Force -ErrorAction SilentlyContinue
    }
    if (-not $item) { return '' }
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Active selection must be a regular file, not a directory or link.'
    }
    $id = ([string](Get-Content -LiteralPath $activePath -Raw -ErrorAction Stop)).Trim()
    if (-not (Test-AtelierId $id)) { throw 'Active selection contains an invalid preset ID.' }
    return $id
}

function Set-AtelierActiveId {
    param([Parameter(Mandatory = $true)][string]$Id)
    if (-not (Test-AtelierId $Id)) { throw "Invalid preset ID: $Id" }
    $paths = Get-AtelierPaths
    $current = Get-Item -LiteralPath $paths.Active -Force -ErrorAction SilentlyContinue
    if ($current -and ($current.PSIsContainer -or ($current.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw 'Active selection must be a regular file, not a directory or link.'
    }
    $temporary = Join-Path $paths.State ('.active-' + [Guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($temporary, "$Id`n", [Text.Encoding]::ASCII)
        if ($current) { [IO.File]::Replace($temporary, $paths.Active, [NullString]::Value) }
        else { [IO.File]::Move($temporary, $paths.Active) }
        Remove-Item -LiteralPath $paths.LegacyActive -Force -ErrorAction SilentlyContinue
    } finally {
        Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
    }
}

function Read-AtelierPreset {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Preset file not found: $Path" }
    $data = [ordered]@{}
    $lineNumber = 0
    foreach ($line in Get-Content -LiteralPath $Path -Encoding UTF8 -ErrorAction Stop) {
        $lineNumber++
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) { continue }
        $separator = $line.IndexOf('=')
        if ($separator -lt 1) { throw "${Path}:$lineNumber expected key=value" }
        $key = $line.Substring(0, $separator)
        if ($key -cnotmatch '^[a-z_]+$') { throw "${Path}:$lineNumber invalid key name: $key" }
        $value = $line.Substring($separator + 1).TrimEnd("`r")
        if ($data.Contains($key)) { throw "${Path}:$lineNumber duplicate key: $key" }
        $data[$key] = $value
    }
    return $data
}

function Get-AtelierRgb {
    param([string]$Color)
    if ($Color -notmatch '^#([0-9a-fA-F]{6})$') { throw "Invalid colour: $Color" }
    return @(
        [Convert]::ToInt32($Color.Substring(1, 2), 16),
        [Convert]::ToInt32($Color.Substring(3, 2), 16),
        [Convert]::ToInt32($Color.Substring(5, 2), 16)
    )
}

function Get-AtelierLuminance {
    param([string]$Color)
    $rgb = Get-AtelierRgb $Color
    $channels = foreach ($component in $rgb) {
        $value = $component / 255.0
        if ($value -le 0.04045) { $value / 12.92 }
        else { [Math]::Pow(($value + 0.055) / 1.055, 2.4) }
    }
    return (0.2126 * $channels[0]) + (0.7152 * $channels[1]) + (0.0722 * $channels[2])
}

function Get-AtelierContrast {
    param([string]$Foreground, [string]$Background)
    $first = Get-AtelierLuminance $Foreground
    $second = Get-AtelierLuminance $Background
    $lighter = [Math]::Max($first, $second)
    $darker = [Math]::Min($first, $second)
    return (($lighter + 0.05) / ($darker + 0.05))
}

function Test-AtelierValue {
    param([string]$Key, [AllowEmptyString()][string]$Value)
    if ($Value -match '[\x00-\x1F\x7F]') { return $false }
    if ([string]::IsNullOrEmpty($Value)) {
        return ($Key -in @('description', 'tags', 'collection', 'font', 'prompt_layout', 'prompt_name', 'prompt_symbol', 'output_color', 'syn_command', 'syn_keyword', 'syn_string', 'syn_option', 'syn_variable', 'syn_comment', 'syn_error', 'syn_path'))
    }
    switch -Regex ($Key) {
        '^(background|foreground|cursor_color|output_color|syn_command|syn_keyword|syn_string|syn_option|syn_variable|syn_comment|syn_error|syn_path)$' { return ($Value -match '^#[0-9a-fA-F]{6}$') }
        '^(name_color|dir_color|git_color|symbol_color)$' { return (($Value -match '^#[0-9a-fA-F]{6}$') -or ($Value -cin @('red', 'green', 'yellow', 'blue', 'purple', 'cyan', 'white'))) }
        '^palette$' {
            $colors = @($Value -split '\s+')
            return (($colors.Count -eq 16) -and (@($colors | Where-Object { $_ -notmatch '^#[0-9a-fA-F]{6}$' }).Count -eq 0))
        }
        '^cursor_shape$' { return ($Value -match '^(block|underline|bar)(-steady)?$') }
        '^opacity$' { return (($Value -match '^\d{1,3}$') -and ([int]$Value -ge 50) -and ([int]$Value -le 100)) }
        '^font_size$' { return (($Value -match '^\d{1,2}$') -and ([int]$Value -ge 6) -and ([int]$Value -le 48)) }
        '^font$' { return ($Value -match '^[\w\s.+-]{1,80}$') }
        '^tags$' {
            $tags = @($Value -split ',')
            return (($tags.Count -ge 1) -and ($tags.Count -le 8) -and (@($tags | Where-Object { $_ -cnotmatch '^[a-z0-9][a-z0-9-]{0,23}$' }).Count -eq 0) -and (@($tags | Select-Object -Unique).Count -eq $tags.Count))
        }
        '^collection$' { return ($Value -cmatch '^[a-z0-9][a-z0-9-]{0,31}$') }
        '^syntax$' { return ($Value -cin @('default', 'multi')) }
        '^(prompt_layout|prompt_symbol|prompt_name)$' {
            if ($Value -match '[\x27"`$\\]') { return $false }
            $remaining = $Value
            foreach ($token in @('{name}', '{dir}', '{git}', '{time}', '{sym}', '{nl}', '{user}', '{host}', '{status}')) {
                $remaining = $remaining.Replace($token, '')
            }
            return (($remaining -notmatch '[{}]') -and ($Value.Length -le 240))
        }
        default { return $false }
    }
}

function Test-AtelierPresetData {
    param([Parameter(Mandatory = $true)][System.Collections.IDictionary]$Data)
    foreach ($key in $Data.Keys) {
        if (($key -cnotin $script:AtelierKnownKeys) -and ($key -cnotin @('name', 'description'))) {
            throw "Unknown field: $key"
        }
        if ($key -eq 'name') {
            if ([string]::IsNullOrWhiteSpace($Data[$key]) -or $Data[$key].Length -gt 120 -or $Data[$key] -match '[\x00-\x1F\x7F]') { throw 'Invalid preset name' }
        } elseif ($key -eq 'description') {
            if ($Data[$key].Length -gt 120 -or $Data[$key] -match '[\x00-\x1F\x7F]') { throw 'Invalid preset description' }
        } elseif (-not (Test-AtelierValue $key $Data[$key])) {
            throw "Invalid value for $key"
        }
    }
    foreach ($required in @('name', 'background', 'foreground', 'palette')) {
        if (-not $Data.Contains($required)) { throw "Missing required field: $required" }
    }

    $background = [string]$Data.background
    $foreground = [string]$Data.foreground
    $ratio = Get-AtelierContrast $foreground $background
    if ($ratio -lt 4.5) { throw ('Foreground contrast is {0:N2}:1; at least 4.5:1 is required' -f $ratio) }

    $palette = @($Data.palette -split '\s+')
    $namedSlots = @{ red = 1; green = 2; yellow = 3; blue = 4; purple = 5; cyan = 6; white = 7 }
    foreach ($key in @('name_color', 'dir_color', 'git_color', 'symbol_color', 'output_color')) {
        if (-not $Data.Contains($key) -or [string]::IsNullOrEmpty([string]$Data[$key])) { continue }
        $color = [string]$Data[$key]
        if ($namedSlots.ContainsKey($color)) { $color = [string]$palette[$namedSlots[$color]] }
        $ratio = Get-AtelierContrast $color $background
        if ($ratio -lt 3.0) { throw ("{0} contrast is {1:N2}:1; at least 3.0:1 is required" -f $key, $ratio) }
    }
    return $true
}

function Test-AtelierPreset {
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Preset must be a regular file, not a directory or link.'
        }
        $data = Read-AtelierPreset $Path
        return (Test-AtelierPresetData -Data $data)
    } catch {
        Write-Error $_.Exception.Message -ErrorAction Continue
        return $false
    }
}

function Get-AtelierEffectivePreset {
    param([string]$Id)
    $path = Get-AtelierPresetPath $Id
    if (-not (Test-AtelierPreset $path)) { throw "Preset failed validation: $Id" }
    $data = Read-AtelierPreset $path
    $paths = Get-AtelierPaths
    $override = Join-Path $paths.Overrides "$Id.conf"
    $overrideItem = Get-Item -LiteralPath $override -Force -ErrorAction SilentlyContinue
    if ($overrideItem) {
        if ($overrideItem.PSIsContainer -or ($overrideItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Override must be a regular file, not a directory or link: $override"
        }
        $extra = Read-AtelierPreset -Path $override
        foreach ($key in $extra.Keys) {
            if (($key -notin $script:AtelierKnownKeys) -or ($key -in @('tags', 'collection')) -or -not (Test-AtelierValue $key $extra[$key])) {
                throw "Invalid override '$key' for preset '$Id'"
            }
            $data[$key] = $extra[$key]
        }
    }
    if (-not (Test-AtelierPresetData -Data $data)) { throw "Effective preset failed validation: $Id" }
    return $data
}

function Write-AtelierEscapes {
    param([System.Collections.IDictionary]$Preset)
    $escape = [char]27
    $sequence = New-Object System.Text.StringBuilder
    [void]$sequence.Append(('{0}]11;{1}{0}\' -f $escape, $Preset.background))
    [void]$sequence.Append(('{0}]10;{1}{0}\' -f $escape, $Preset.foreground))
    if (-not [string]::IsNullOrEmpty([string]$Preset.cursor_color)) {
        [void]$sequence.Append(('{0}]12;{1}{0}\' -f $escape, $Preset.cursor_color))
    }
    $colors = @($Preset.palette -split '\s+')
    for ($index = 0; $index -lt 16; $index++) {
        [void]$sequence.Append(('{0}]4;{1};{2}{0}\' -f $escape, $index, $colors[$index]))
    }
    $shape = switch -Regex ($Preset.cursor_shape) {
        '^block' { 1; break }
        '^underline' { 3; break }
        '^bar' { 5; break }
        default { 0 }
    }
    if ($shape -gt 0) {
        if ($Preset.cursor_shape -like '*-steady') { $shape++ }
        [void]$sequence.Append(('{0}[{1} q' -f $escape, $shape))
    }
    [Console]::Write($sequence.ToString())
}

function Format-AtelierColor {
    param([string]$Text, [string]$Color)
    if ([string]::IsNullOrEmpty($Text) -or $env:NO_COLOR) { return $Text }
    $named = @{ red = 31; green = 32; yellow = 33; blue = 34; purple = 35; cyan = 36; white = 37 }
    if ($named.ContainsKey($Color)) { $code = [string]$named[$Color] }
    else { $code = '38;2;' + ((Get-AtelierRgb $Color) -join ';') }
    $escape = [char]27
    return "$escape[${code}m$Text$escape[0m"
}

function Get-AtelierPromptLine {
    param([int]$Status = 0)
    try { $id = Get-AtelierActiveId } catch { return "PS $($ExecutionContext.SessionState.Path.CurrentLocation)> " }
    if (-not $id) { return "PS $($ExecutionContext.SessionState.Path.CurrentLocation)> " }
    try { $preset = Get-AtelierEffectivePreset $id } catch { return "PS $($ExecutionContext.SessionState.Path.CurrentLocation)> " }
    $layout = [string]$preset.prompt_layout
    if ([string]::IsNullOrEmpty($layout)) { $layout = '{name}{dir}{git}{sym}' }
    $branch = ''
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $branchName = & git branch --show-current 2>$null
        if ($LASTEXITCODE -eq 0 -and $branchName) { $branch = " ($branchName)" }
    }
    $user = [Environment]::UserName
    $hostName = [Environment]::MachineName
    $directory = Split-Path -Leaf $ExecutionContext.SessionState.Path.CurrentLocation.Path
    if ([string]::IsNullOrEmpty($directory)) { $directory = [string]$ExecutionContext.SessionState.Path.CurrentLocation }
    $nameColor = if ($preset.name_color) { [string]$preset.name_color } else { 'green' }
    $dirColor = if ($preset.dir_color) { [string]$preset.dir_color } else { 'blue' }
    $gitColor = if ($preset.git_color) { [string]$preset.git_color } else { 'yellow' }
    $symbolColor = if ($preset.symbol_color) { [string]$preset.symbol_color } else { $nameColor }
    $symbol = if ($preset.prompt_symbol) { [string]$preset.prompt_symbol } else { '>' }
    $values = @{
        '{name}' = (Format-AtelierColor ([string]$preset.prompt_name) $nameColor)
        '{dir}' = (Format-AtelierColor $directory $dirColor)
        '{git}' = (Format-AtelierColor $branch $gitColor)
        '{time}' = (Get-Date -Format 'HH:mm')
        '{sym}' = (Format-AtelierColor $symbol $symbolColor)
        '{nl}' = [Environment]::NewLine
        '{user}' = $user
        '{host}' = $hostName
        '{status}' = [string]$Status
    }
    foreach ($token in $values.Keys) { $layout = $layout.Replace($token, $values[$token]) }
    return ($layout + ' ')
}

function Install-AtelierPromptIntegration {
    # Replay the active preset's colours in this new session.
    try {
        $id = Get-AtelierActiveId
        if ($id -and -not [Console]::IsOutputRedirected) { Write-AtelierEscapes (Get-AtelierEffectivePreset $id) }
    } catch { Write-Warning "Atelier colours were not applied: $($_.Exception.Message)" }
    function global:prompt {
        # Read the result of the last command before anything else overwrites it.
        $succeeded = $?
        $exitCode = $global:LASTEXITCODE
        $status = 0
        if (-not $succeeded) { $status = if ($exitCode) { $exitCode } else { 1 } }
        Get-AtelierPromptLine -Status $status
        $global:LASTEXITCODE = $exitCode
    }
}

function Get-AtelierPresetIds {
    $paths = Get-AtelierPaths
    $ids = @()
    foreach ($directory in @($paths.BuiltinPresets, $paths.Presets)) {
        if (Test-Path -LiteralPath $directory -PathType Container) {
            Get-ChildItem -LiteralPath $directory -Filter '*.preset' -File | ForEach-Object {
                $id = [IO.Path]::GetFileNameWithoutExtension($_.Name)
                if (Test-AtelierId $id) { $ids += $id }
            }
        }
    }
    return @($ids | Sort-Object -Unique)
}


# A preset ID, or its number in the list. A real ID wins over a number.
function Resolve-AtelierChoice {
    param([string]$Choice)
    $ids = @(Get-AtelierPresetIds)
    if ($ids -contains $Choice -or $Choice -notmatch '^\d{1,4}$') { return $Choice }
    $number = [int]$Choice
    if ($number -lt 1 -or $number -gt $ids.Count) { throw "No preset number $Choice (choose 1-$($ids.Count))." }
    return $ids[$number - 1]
}

# Show numbered presets in columns and return the chosen ID, or nothing.
function Select-AtelierPreset {
    $ids = @(Get-AtelierPresetIds)
    $width = 80
    try { if ([Console]::WindowWidth -gt 0) { $width = [Console]::WindowWidth } } catch { $width = 80 }
    $columns = [Math]::Max(1, [Math]::Min(3, [int][Math]::Floor($width / 26)))
    $rows = [int][Math]::Ceiling($ids.Count / $columns)
    $active = Get-AtelierActiveId
    for ($row = 0; $row -lt $rows; $row++) {
        $line = ''
        for ($index = $row; $index -lt $ids.Count; $index += $rows) {
            $mark = if ($ids[$index] -eq $active) { '*' } else { ' ' }
            $line += '{0,3}){1}{2,-20} ' -f ($index + 1), $mark, $ids[$index]
        }
        Write-Host $line
    }
    $choice = Read-Host 'Number (Enter to cancel)'
    if ([string]::IsNullOrWhiteSpace($choice)) { return }
    return Resolve-AtelierChoice $choice.Trim()
}

function Set-AtelierLibraryField {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][ValidateSet('tags', 'collection')][string]$Key,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Value
    )
    $paths = Get-AtelierPaths
    $source = Get-AtelierPresetPath $Id
    $personalRoot = [IO.Path]::GetFullPath($paths.Presets).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if (-not $source.StartsWith($personalRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Built-in presets are protected; clone the preset before changing its library metadata.'
    }
    if (-not (Test-AtelierValue $Key $Value)) { throw "Invalid $Key metadata." }

    $historyDirectory = Join-Path $paths.History $Id
    New-Item -ItemType Directory -Path $historyDirectory -Force | Out-Null
    $lockPath = Join-Path $historyDirectory '.lock'
    $lockStream = $null
    $ownsLock = $false
    $temporary = $null
    $archive = $null
    $metadata = $null
    try {
        try {
            $lockStream = [IO.File]::Open($lockPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
            $ownsLock = $true
        } catch {
            throw "Revision history for '$Id' is already being updated."
        }
        $maximum = 0
        foreach ($entry in Get-ChildItem -LiteralPath $historyDirectory -Filter '*.preset' -File -ErrorAction SilentlyContinue) {
            if ($entry.BaseName -cmatch '^\d{6}$') { $maximum = [Math]::Max($maximum, [int]$entry.BaseName) }
        }
        $version = '{0:D6}' -f ($maximum + 1)
        $archive = Join-Path $historyDirectory "$version.preset"
        $metadata = Join-Path $historyDirectory "$version.meta"
        $data = Read-AtelierPreset $source
        $data[$Key] = $Value
        $lines = foreach ($entry in $data.Keys) { "$entry=$($data[$entry])" }
        $temporary = Join-Path $paths.Presets ('.atelier-library-' + [Guid]::NewGuid().ToString('N') + '.preset')
        [IO.File]::WriteAllLines($temporary, [string[]]$lines, ([System.Text.UTF8Encoding]::new($false)))
        if (-not (Test-AtelierPreset $temporary)) { throw "The new $Key value would make the preset invalid." }
        [IO.File]::Copy($source, $archive, $false)
        [IO.File]::WriteAllText($metadata, ('created=' + [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ') + [Environment]::NewLine), ([System.Text.UTF8Encoding]::new($false)))
        [IO.File]::Replace($temporary, $source, [NullString]::Value)
        $temporary = $null
        Write-Output "Updated $Key for $Id; previous version archived as $version."
    } catch {
        if ($archive -and (Test-Path -LiteralPath $archive)) { Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue }
        if ($metadata -and (Test-Path -LiteralPath $metadata)) { Remove-Item -LiteralPath $metadata -Force -ErrorAction SilentlyContinue }
        throw
    } finally {
        if ($temporary) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
        if ($lockStream) { $lockStream.Dispose() }
        if ($ownsLock -and (Test-Path -LiteralPath $lockPath)) { Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue }
    }
}

function Invoke-AtelierLibraryCommand {
    param([string[]]$Arguments)
    $action = if ($Arguments.Count -gt 0) { $Arguments[0].ToLowerInvariant() } else { 'list' }
    $tail = @()
    if ($Arguments.Count -gt 1) { $tail = $Arguments[1..($Arguments.Count - 1)] }
    $paths = Get-AtelierPaths
    switch ($action) {
        { $_ -in @('list', 'browse') } {
            $tagFilter = ''; $collectionFilter = ''
            for ($index = 0; $index -lt $tail.Count; $index++) {
                if ($tail[$index] -eq '--tag' -and ($index + 1) -lt $tail.Count) { $tagFilter = ([string]$tail[$index + 1]).ToLowerInvariant(); $index++ }
                elseif ($tail[$index] -eq '--collection' -and ($index + 1) -lt $tail.Count) { $collectionFilter = ([string]$tail[$index + 1]).ToLowerInvariant(); $index++ }
                else { throw "Unknown library option: $($tail[$index])" }
            }
            Write-Output ('{0,-22} {1,-20} {2,-16} {3,-28} {4,-9} {5}' -f 'NAME', 'ID', 'COLLECTION', 'TAGS', 'SOURCE', 'STATUS')
            $found = 0
            $active = Get-AtelierActiveId
            foreach ($id in Get-AtelierPresetIds) {
                $presetPath = Get-AtelierPresetPath $id
                if (-not (Test-AtelierPreset $presetPath)) { continue }
                $data = Read-AtelierPreset $presetPath
                $tags = [string]$data.tags
                $collection = if ([string]::IsNullOrEmpty([string]$data.collection)) { 'uncategorized' } else { [string]$data.collection }
                if ($tagFilter -and (@($tags -split ',' | Where-Object { $_ -ceq $tagFilter }).Count -eq 0)) { continue }
                if ($collectionFilter -and $collection -cne $collectionFilter) { continue }
                $source = if ($presetPath.StartsWith($paths.Presets, [StringComparison]::OrdinalIgnoreCase)) { 'Personal' } else { 'Built-in' }
                $status = if ($id -eq $active) { 'Active' } else { 'Available' }
                Write-Output ('{0,-22} {1,-20} {2,-16} {3,-28} {4,-9} {5}' -f $data.name, $id, $collection, $(if ($tags) { $tags } else { '-' }), $source, $status)
                $found++
            }
            if ($found -eq 0) { Write-Output 'No themes match the selected filters.' }
            return
        }
        'search' {
            if ($tail.Count -eq 0) { throw 'Usage: atelier library search <text>' }
            $query = $tail -join ' '
            Write-Output ('{0,-22} {1,-20} {2,-16} {3,-28} {4,-9} {5}' -f 'NAME', 'ID', 'COLLECTION', 'TAGS', 'SOURCE', 'STATUS')
            $found = 0
            $active = Get-AtelierActiveId
            foreach ($id in Get-AtelierPresetIds) {
                $presetPath = Get-AtelierPresetPath $id
                if (-not (Test-AtelierPreset $presetPath)) { continue }
                $data = Read-AtelierPreset $presetPath
                $haystack = "$id $($data.name) $($data.description) $($data.tags) $($data.collection)"
                if ($haystack.IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
                $source = if ($presetPath.StartsWith($paths.Presets, [StringComparison]::OrdinalIgnoreCase)) { 'Personal' } else { 'Built-in' }
                $status = if ($id -eq $active) { 'Active' } else { 'Available' }
                Write-Output ('{0,-22} {1,-20} {2,-16} {3,-28} {4,-9} {5}' -f $data.name, $id, $(if ($data.collection) { $data.collection } else { 'uncategorized' }), $(if ($data.tags) { $data.tags } else { '-' }), $source, $status)
                $found++
            }
            if ($found -eq 0) { Write-Output 'No themes match the search.' }
            return
        }
        'collections' {
            $counts = @{}
            foreach ($id in Get-AtelierPresetIds) {
                $data = Read-AtelierPreset (Get-AtelierPresetPath $id)
                $collection = if ([string]::IsNullOrEmpty([string]$data.collection)) { 'uncategorized' } else { [string]$data.collection }
                if (-not $counts.ContainsKey($collection)) { $counts[$collection] = 0 }
                $counts[$collection]++
            }
            Write-Output ('{0,-20} {1}' -f 'COLLECTION', 'THEMES')
            foreach ($collection in ($counts.Keys | Sort-Object)) { Write-Output ('{0,-20} {1}' -f $collection, $counts[$collection]) }
            return
        }
        'info' {
            if ($tail.Count -lt 1) { throw 'Usage: atelier library info <id>' }
            $path = Get-AtelierPresetPath $tail[0]
            if (-not (Test-AtelierPreset $path)) { throw 'Preset validation failed.' }
            $data = Read-AtelierPreset $path
            Write-Output "Theme:       $($data.name)"
            Write-Output "ID:          $($tail[0])"
            Write-Output "Collection:  $(if ($data.collection) { $data.collection } else { 'uncategorized' })"
            Write-Output "Tags:        $(if ($data.tags) { $data.tags } else { 'none' })"
            Write-Output "Description: $($data.description)"
            return
        }
        'tags' {
            if ($tail.Count -lt 2) { throw 'Usage: atelier library tags <id> <tag,...|--clear>' }
            $value = if ($tail[1] -eq '--clear') { '' } else { [string]($tail[1..($tail.Count - 1)] -join ',') }
            Set-AtelierLibraryField -Id $tail[0] -Key tags -Value $value
            return
        }
        'tag-add' {
            if ($tail.Count -lt 2) { throw 'Usage: atelier library tag-add <id> <tag>' }
            $data = Read-AtelierPreset (Get-AtelierPresetPath $tail[0])
            $tag = ([string]$tail[1]).ToLowerInvariant()
            $tags = @(); if ($data.tags) { $tags = @($data.tags -split ',') }
            if ($tag -in $tags) { throw "Tag already exists: $tag" }
            $tags += $tag
            Set-AtelierLibraryField -Id $tail[0] -Key tags -Value ($tags -join ',')
            return
        }
        'tag-remove' {
            if ($tail.Count -lt 2) { throw 'Usage: atelier library tag-remove <id> <tag>' }
            $data = Read-AtelierPreset (Get-AtelierPresetPath $tail[0])
            $tag = ([string]$tail[1]).ToLowerInvariant()
            $tags = @($data.tags -split ',' | Where-Object { $_ -and $_ -cne $tag })
            if ($tags.Count -eq @($data.tags -split ',').Count) { throw "Tag not found: $tag" }
            Set-AtelierLibraryField -Id $tail[0] -Key tags -Value ($tags -join ',')
            return
        }
        'collection' {
            if ($tail.Count -lt 2) { throw 'Usage: atelier library collection <id> <name|--clear>' }
            $value = if ($tail[1] -eq '--clear') { '' } else { [string]$tail[1] }
            Set-AtelierLibraryField -Id $tail[0] -Key collection -Value $value
            return
        }
        default { throw 'Usage: atelier library <list|search|collections|info|tags|tag-add|tag-remove|collection> ...' }
    }
}

function Get-AtelierPluginManifest {
    param([Parameter(Mandatory = $true)][string]$Directory)
    $root = Get-Item -LiteralPath $Directory -Force -ErrorAction Stop
    if (-not $root.PSIsContainer -or ($root.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Plugin directory must be a real directory, not a link.'
    }
    $manifestPath = Join-Path $root.FullName 'plugin.ini'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'plugin.ini is missing.' }
    $manifestItem = Get-Item -LiteralPath $manifestPath -Force
    if (($manifestItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $manifestItem.Length -gt 16384) {
        throw 'Plugin manifest is unsafe or too large.'
    }
    $fields = [ordered]@{}
    $lineNumber = 0
    foreach ($line in Get-Content -LiteralPath $manifestPath -Encoding UTF8) {
        $lineNumber++
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) { continue }
        $separator = $line.IndexOf('=')
        if ($separator -lt 1) { throw "plugin.ini:$lineNumber expected key=value" }
        $key = $line.Substring(0, $separator)
        $value = $line.Substring($separator + 1).TrimEnd("`r")
        if ($key -cnotmatch '^(id|name|version|api_version|description|entry_bash|entry_powershell)$') {
            throw "Unknown plugin field: $key"
        }
        if ($fields.Contains($key)) { throw "Duplicate plugin field: $key" }
        $fields[$key] = $value
    }
    foreach ($required in @('id', 'name', 'version', 'api_version')) {
        if (-not $fields.Contains($required) -or [string]::IsNullOrWhiteSpace($fields[$required])) {
            throw "Missing plugin field: $required"
        }
    }
    if (-not (Test-AtelierId ([string]$fields.id))) { throw 'Invalid plugin ID.' }
    if ([string]$fields.name -notmatch '^[A-Za-z0-9][A-Za-z0-9._ -]{0,79}$') { throw 'Invalid plugin name.' }
    if ([string]$fields.version -notmatch '^\d+\.\d+\.\d+([+-][A-Za-z0-9.-]+)?$') { throw 'Invalid plugin version.' }
    if ([string]$fields.api_version -cne '1') { throw "Unsupported plugin API version: $($fields.api_version)" }
    $description = [string]$fields['description']
    if ($description.Length -gt 160 -or $description -match '[\x00-\x1F\x7F]') { throw 'Invalid plugin description.' }
    $entryCount = 0
    $entryMap = @{ entry_bash = 'run.sh'; entry_powershell = 'run.ps1' }
    foreach ($field in $entryMap.Keys) {
        $filename = [string]$entryMap[$field]
        if (-not $fields.Contains($field) -or [string]::IsNullOrEmpty($fields[$field])) { continue }
        if ([string]$fields[$field] -cne $filename) { throw "Unsupported plugin entry point: $($fields[$field])" }
        $entryPath = Join-Path $root.FullName $filename
        if (-not (Test-Path -LiteralPath $entryPath -PathType Leaf)) { throw "Missing plugin entry point: $filename" }
        $entryItem = Get-Item -LiteralPath $entryPath -Force
        if (($entryItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $entryItem.Length -gt 524288) {
            throw "Plugin entry point is unsafe or too large: $filename"
        }
        $entryCount++
    }
    if ($entryCount -eq 0) { throw 'Plugin must provide run.sh, run.ps1 or both.' }
    $totalSize = 0L
    foreach ($item in Get-ChildItem -LiteralPath $root.FullName -Force) {
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unsupported or unsafe plugin package entry: $($item.Name)"
        }
        if ($item.Name -cnotin @('plugin.ini', 'run.sh', 'run.ps1', 'README.md', 'LICENSE')) {
            throw "Unsupported plugin file: $($item.Name)"
        }
        $totalSize += $item.Length
    }
    if ($totalSize -gt 1048576) { throw 'Plugin package exceeds the 1 MB size limit.' }
    return [pscustomobject]@{
        Id = [string]$fields.id
        Name = [string]$fields.name
        Version = [string]$fields.version
        ApiVersion = [string]$fields.api_version
        Description = $description
        BashEntry = [string]$fields['entry_bash']
        PowerShellEntry = [string]$fields['entry_powershell']
        Directory = $root.FullName
    }
}

function Get-AtelierEnabledPlugins {
    $paths = Get-AtelierPaths
    if (-not (Test-Path -LiteralPath $paths.PluginEnabled -PathType Leaf)) { return @() }
    return @((Get-Content -LiteralPath $paths.PluginEnabled -ErrorAction Stop) | ForEach-Object { $_.Trim() } | Where-Object { Test-AtelierId $_ } | Select-Object -Unique)
}

function Set-AtelierPluginEnabled {
    param([Parameter(Mandatory = $true)][string]$Id, [Parameter(Mandatory = $true)][bool]$Enabled)
    $paths = Get-AtelierPaths
    $current = @(Get-AtelierEnabledPlugins | Where-Object { $_ -cne $Id })
    if ($Enabled) { $current += $Id }
    if (Test-Path -LiteralPath $paths.PluginEnabled) {
        $enabledItem = Get-Item -LiteralPath $paths.PluginEnabled -Force
        if (($enabledItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $enabledItem.PSIsContainer) {
            throw 'Plugin activation state is not a regular file.'
        }
    }
    $temporary = $paths.PluginEnabled + '.tmp.' + [Guid]::NewGuid().ToString('N')
    try {
        [IO.File]::WriteAllLines($temporary, [string[]]@($current | Select-Object -Unique), ([System.Text.UTF8Encoding]::new($false)))
        if (Test-Path -LiteralPath $paths.PluginEnabled) {
            $backup = $paths.PluginEnabled + '.bak.' + [Guid]::NewGuid().ToString('N')
            [IO.File]::Replace($temporary, $paths.PluginEnabled, $backup)
            Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
        } else {
            [IO.File]::Move($temporary, $paths.PluginEnabled)
        }
    } finally {
        Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-AtelierPluginCommand {
    param([string[]]$Arguments)
    $action = if ($Arguments.Count -gt 0) { $Arguments[0].ToLowerInvariant() } else { 'list' }
    $tail = @()
    if ($Arguments.Count -gt 1) { $tail = $Arguments[1..($Arguments.Count - 1)] }
    $paths = Get-AtelierPaths
    switch ($action) {
        'list' {
            Write-Output ('{0,-20} {1,-13} {2,-10} {3,-12} {4}' -f 'PLUGIN', 'VERSION', 'STATUS', 'RUNTIME', 'NAME')
            foreach ($directory in Get-ChildItem -LiteralPath $paths.Plugins -Directory -ErrorAction SilentlyContinue) {
                try {
                    $plugin = Get-AtelierPluginManifest $directory.FullName
                    if ($plugin.Id -cne $directory.Name) { throw 'Plugin directory and manifest IDs do not match.' }
                    $status = if ((Get-AtelierEnabledPlugins) -ccontains $plugin.Id) { 'enabled' } else { 'disabled' }
                    $runtime = if ($plugin.PowerShellEntry) { if ($plugin.BashEntry) { 'Bash, PowerShell' } else { 'PowerShell' } } elseif ($plugin.BashEntry) { 'Bash' } else { '' }
                    Write-Output ('{0,-20} {1,-13} {2,-10} {3,-12} {4}' -f $plugin.Id, $plugin.Version, $status, $runtime, $plugin.Name)
                } catch { Write-Warning "Skipped invalid plugin folder '$($directory.Name)': $($_.Exception.Message)" }
            }
            return
        }
        'install' {
            if ($tail.Count -lt 1) { throw 'Usage: atelier plugin install <directory>' }
            $sourceItem = Get-Item -LiteralPath $tail[0] -Force -ErrorAction Stop
            if (-not $sourceItem.PSIsContainer -or ($sourceItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Plugin source must be a real directory, not a link.'
            }
            $source = (Resolve-Path -LiteralPath $tail[0] -ErrorAction Stop).Path
            $plugin = Get-AtelierPluginManifest $source
            $destination = Join-Path $paths.Plugins $plugin.Id
            if (Test-Path -LiteralPath $destination) { throw "Plugin already installed: $($plugin.Id)" }
            $temporary = Join-Path $paths.Plugins ('.install-' + [Guid]::NewGuid().ToString('N'))
            try {
                New-Item -ItemType Directory -Path $temporary -ErrorAction Stop | Out-Null
                foreach ($file in @('plugin.ini', 'run.sh', 'run.ps1', 'README.md', 'LICENSE')) {
                    $sourceFile = Join-Path $source $file
                    if (Test-Path -LiteralPath $sourceFile -PathType Leaf) {
                        Copy-Item -LiteralPath $sourceFile -Destination (Join-Path $temporary $file) -ErrorAction Stop
                    }
                }
                $copied = Get-AtelierPluginManifest $temporary
                if ($copied.Id -cne $plugin.Id) { throw 'Plugin identity changed during installation.' }
                [IO.Directory]::Move($temporary, $destination)
            } finally {
                if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Recurse -Force }
            }
            Write-Output "Installed plugin $($plugin.Id). It remains disabled until explicitly enabled."
            return
        }
        'inspect' {
            if ($tail.Count -lt 1 -or -not (Test-AtelierId $tail[0])) { throw 'Usage: atelier plugin inspect <id>' }
            $pluginPath = Join-Path $paths.Plugins $tail[0]
            $plugin = Get-AtelierPluginManifest $pluginPath
            if ($plugin.Id -cne $tail[0]) { throw 'Plugin directory and manifest IDs do not match.' }
            $status = if ((Get-AtelierEnabledPlugins) -ccontains $plugin.Id) { 'enabled' } else { 'disabled' }
            Write-Output "Plugin:       $($plugin.Id)"
            Write-Output "Name:         $($plugin.Name)"
            Write-Output "Version:      $($plugin.Version)"
            Write-Output "API version:  $($plugin.ApiVersion)"
            Write-Output "Status:       $status"
            if ($plugin.Description) { Write-Output "Description:  $($plugin.Description)" }
            if ($plugin.BashEntry) { Write-Output "Bash entry:   $($plugin.BashEntry)" }
            if ($plugin.PowerShellEntry) { Write-Output "PowerShell:   $($plugin.PowerShellEntry)" }
            return
        }
        'enable' {
            if ($tail.Count -lt 1 -or -not (Test-AtelierId $tail[0])) { throw 'Usage: atelier plugin enable <id>' }
            $plugin = Get-AtelierPluginManifest (Join-Path $paths.Plugins $tail[0])
            if ($plugin.Id -cne $tail[0]) { throw 'Plugin directory and manifest IDs do not match.' }
            Set-AtelierPluginEnabled -Id $plugin.Id -Enabled $true
            Write-Output "Enabled $($plugin.Id). Extensions run with your account permissions; inspect their source before running them."
            return
        }
        'disable' {
            if ($tail.Count -lt 1 -or -not (Test-AtelierId $tail[0])) { throw 'Usage: atelier plugin disable <id>' }
            $plugin = Get-AtelierPluginManifest (Join-Path $paths.Plugins $tail[0])
            if ($plugin.Id -cne $tail[0]) { throw 'Plugin directory and manifest IDs do not match.' }
            Set-AtelierPluginEnabled -Id $plugin.Id -Enabled $false
            Write-Output "Disabled $($plugin.Id)."
            return
        }
        'remove' {
            if ($tail.Count -lt 1 -or -not (Test-AtelierId $tail[0])) { throw 'Usage: atelier plugin remove <id>' }
            $plugin = Get-AtelierPluginManifest (Join-Path $paths.Plugins $tail[0])
            if ($plugin.Id -cne $tail[0]) { throw 'Plugin directory and manifest IDs do not match.' }
            if ((Get-AtelierEnabledPlugins) -ccontains $plugin.Id) { throw "Disable plugin '$($plugin.Id)' before removing it." }
            Remove-Item -LiteralPath $plugin.Directory -Recurse -Force -ErrorAction Stop
            Write-Output "Removed plugin $($plugin.Id)."
            return
        }
        'run' {
            if ($tail.Count -lt 1 -or -not (Test-AtelierId $tail[0])) { throw 'Usage: atelier plugin run <id> [arguments...]' }
            $id = [string]$tail[0]
            $plugin = Get-AtelierPluginManifest (Join-Path $paths.Plugins $id)
            if ($plugin.Id -cne $id) { throw 'Plugin directory and manifest IDs do not match.' }
            if ((Get-AtelierEnabledPlugins) -cnotcontains $id) { throw "Plugin '$id' is disabled; enable it first." }
            if (-not $plugin.PowerShellEntry) { throw "Plugin '$id' does not provide a PowerShell entry point." }
            $entry = Join-Path $plugin.Directory $plugin.PowerShellEntry
            $oldValues = @{}
            $activePresetForPlugin = ''
            $activePresetForPlugin = Get-AtelierActiveId
            $environment = @{
                ATELIER_PLUGIN_ID = $plugin.Id
                ATELIER_PLUGIN_VERSION = $plugin.Version
                ATELIER_PLUGIN_API_VERSION = $plugin.ApiVersion
                ATELIER_PLUGIN_DIR = $plugin.Directory
                ATELIER_PLUGIN_CONFIG = $paths.Config
                ATELIER_PLUGIN_ROOT = $script:AtelierRoot
                ATELIER_ACTIVE_PRESET = $activePresetForPlugin
            }
            foreach ($key in $environment.Keys) { $oldValues[$key] = [Environment]::GetEnvironmentVariable($key, 'Process'); [Environment]::SetEnvironmentVariable($key, [string]$environment[$key], 'Process') }
            try {
                $engineName = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
                $engine = Join-Path $PSHOME $engineName
                if (-not (Test-Path -LiteralPath $engine -PathType Leaf)) { $engine = (Get-Process -Id $PID -ErrorAction Stop).Path }
                if ([string]::IsNullOrWhiteSpace($engine)) { throw 'Unable to locate the current PowerShell executable.' }
                $pluginArguments = @()
                if ($tail.Count -gt 1) { $pluginArguments = @($tail[1..($tail.Count - 1)]) }
                & $engine -NoProfile -NonInteractive -File $entry @pluginArguments
                if ($LASTEXITCODE -ne 0) { throw "Plugin '$id' exited with code $LASTEXITCODE." }
            } finally {
                foreach ($key in $environment.Keys) { [Environment]::SetEnvironmentVariable($key, $oldValues[$key], 'Process') }
            }
            return
        }
        default { throw 'Usage: atelier plugin list|install|inspect|enable|disable|run|remove' }
    }
}

function Invoke-AtelierCommand {
    param([string[]]$Arguments)
    $command = if ($Arguments.Count -gt 0) { $Arguments[0].ToLowerInvariant() } else { 'help' }
    $tail = @()
    if ($Arguments.Count -gt 1) { $tail = $Arguments[1..($Arguments.Count - 1)] }
    $paths = Get-AtelierPaths

    switch ($command) {
        'version' { Write-Output "Atelier $script:AtelierVersion · PowerShell edition"; return }
        'help' {
            @'
Atelier · PowerShell edition

atelier list
atelier use                  (pick by number)
atelier use <preset|number>
atelier show
atelier preview <preset>
atelier info <preset>
atelier validate <file>
atelier import <file> [id]
atelier export <preset> <file>
atelier library list|search|collections|info|tags|tag-add|tag-remove|collection
atelier set <key> <value>
atelier reset [key]
atelier doctor
atelier plugin list|install|inspect|enable|disable|run|remove
atelier restore

Use windows/install.ps1 to install the native command and PowerShell prompt integration.
'@ | Write-Output
            return
        }
        'list' {
            $active = ''
            $active = Get-AtelierActiveId
            # On a terminal, list is the picker; redirected output is as before.
            if (-not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected) {
                Invoke-AtelierCommand -Arguments @('use')
                return
            }
            foreach ($id in Get-AtelierPresetIds) {
                $presetPath = Get-AtelierPresetPath $id
                $data = Read-AtelierPreset $presetPath
                $marker = if ($id -eq $active) { '*' } else { ' ' }
                $source = if ($presetPath.StartsWith($paths.Presets, [StringComparison]::OrdinalIgnoreCase)) { 'Personal' } else { 'Built-in' }
                Write-Output ('{0} {1,-18} {2} [{3}]' -f $marker, $id, $data.name, $source)
            }
            return
        }
        'validate' {
            if ($tail.Count -lt 1) { throw 'Usage: atelier validate <file>' }
            if (Test-AtelierPreset $tail[0]) { Write-Output "OK: $($tail[0])"; return }
            throw 'Preset validation failed.'
        }
        'info' {
            if ($tail.Count -lt 1) { throw 'Usage: atelier info <preset>' }
            $tail = @(Resolve-AtelierChoice $tail[0])
            $path = Get-AtelierPresetPath $tail[0]
            if (-not (Test-AtelierPreset $path)) { throw "Preset failed validation: $($tail[0])" }
            $data = Read-AtelierPreset $path
            Write-Output "Preset:  $($tail[0])"
            Write-Output "Name:    $($data.name)"
            Write-Output "Source:  $path"
            Write-Output "Colors:  16 ANSI colours"
            Write-Output ('Contrast: {0:N2}:1' -f (Get-AtelierContrast $data.foreground $data.background))
            return
        }
        'preview' {
            if ($tail.Count -lt 1) { throw 'Usage: atelier preview <preset>' }
            $tail = @(Resolve-AtelierChoice $tail[0])
            $data = Get-AtelierEffectivePreset $tail[0]
            $escape = [char]27
            Write-Output "Preset: $($data.name) · $($tail[0])"
            Write-Output "Background $($data.background) · Foreground $($data.foreground)"
            $colors = @($data.palette -split '\s+')
            for ($index = 0; $index -lt 16; $index++) {
                $swatch = ('{0,2}  {1}' -f $index, $colors[$index])
                $rgb = Get-AtelierRgb $colors[$index]
                $line = '{0}[48;2;{1};{2};{3}m  {4}  {0}[0m' -f $escape, $rgb[0], $rgb[1], $rgb[2], $swatch
                [Console]::WriteLine($line)
            }
            return
        }
        'use' {
            if ($tail.Count -lt 1) {
                if ([Console]::IsInputRedirected) { throw 'Usage: atelier use <preset|number>' }
                $picked = Select-AtelierPreset
                if (-not $picked) { return }
                $tail = @($picked)
            }
            else { $tail = @(Resolve-AtelierChoice $tail[0]) }
            $data = Get-AtelierEffectivePreset $tail[0]
            Set-AtelierActiveId -Id $tail[0]
            Write-AtelierEscapes $data
            Write-Output "`nApplied $($data.name)."
            return
        }
        'show' {
            $id = Get-AtelierActiveId
            if (-not $id) { throw 'No active preset. Use: atelier use <preset>' }
            $data = Get-AtelierEffectivePreset $id
            Write-Output "preset=$id"
            foreach ($key in $data.Keys) { Write-Output "$key=$($data[$key])" }
            return
        }
        'set' {
            if ($tail.Count -lt 2) { throw 'Usage: atelier set <key> <value>' }
            $id = Get-AtelierActiveId
            if (-not $id) { throw 'Choose a preset first.' }
            $key = [string]$tail[0]; $value = [string]($tail[1..($tail.Count - 1)] -join ' ')
            if ($key -cnotin $script:AtelierKnownKeys -or $key -in @('tags', 'collection') -or -not (Test-AtelierValue $key $value)) { throw "Invalid setting for $key; use the library command for metadata" }
            $effective = Get-AtelierEffectivePreset $id
            $effective[$key] = $value
            if (-not (Test-AtelierPresetData -Data $effective)) { throw 'Change would make the effective preset unreadable.' }
            $override = Join-Path $paths.Overrides "$id.conf"
            $overrideItem = Get-Item -LiteralPath $override -Force -ErrorAction SilentlyContinue
            if ($overrideItem -and ($overrideItem.PSIsContainer -or ($overrideItem.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
                throw "Override must be a regular file, not a directory or link: $override"
            }
            $current = [ordered]@{}
            if ($overrideItem) { $current = Read-AtelierPreset $override }
            $current[$key] = $value
            $lines = foreach ($entry in $current.Keys) { "$entry=$($current[$entry])" }
            $temporary = Join-Path $paths.Overrides ('.override-' + [Guid]::NewGuid().ToString('N') + '.tmp')
            try {
                [IO.File]::WriteAllText($temporary, (($lines -join [Environment]::NewLine) + [Environment]::NewLine), [Text.UTF8Encoding]::new($false))
                if ($overrideItem) { [IO.File]::Replace($temporary, $override, [NullString]::Value) }
                else { [IO.File]::Move($temporary, $override) }
            } finally {
                Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
            }
            Write-AtelierEscapes (Get-AtelierEffectivePreset $id)
            Write-Output "Updated $key for $id."
            return
        }
        'reset' {
            $id = Get-AtelierActiveId
            if (-not $id) { throw 'Choose a preset first.' }
            $override = Join-Path $paths.Overrides "$id.conf"
            if (Test-Path -LiteralPath $override) {
                if ($tail.Count -gt 0) {
                    $current = Read-AtelierPreset $override
                    $current.Remove([string]$tail[0])
                    if ($current.Count -eq 0) { Remove-Item -LiteralPath $override -Force }
                    else {
                        $lines = foreach ($key in $current.Keys) { "$key=$($current[$key])" }
                        [IO.File]::WriteAllLines($override, [string[]]$lines, [System.Text.UTF8Encoding]::new($false))
                    }
                } else { Remove-Item -LiteralPath $override -Force }
            }
            Write-AtelierEscapes (Get-AtelierEffectivePreset $id)
            Write-Output 'Overrides reset.'
            return
        }
        'export' {
            if ($tail.Count -lt 2) { throw 'Usage: atelier export <preset> <file>' }
            $path = Get-AtelierPresetPath $tail[0]
            if (Test-Path -LiteralPath $tail[1]) { throw "Destination already exists: $($tail[1])" }
            $data = Get-AtelierEffectivePreset $tail[0]
            $lines = foreach ($key in $data.Keys) { "$key=$($data[$key])" }
            $destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($tail[1])
            $parent = Split-Path -Parent $destination
            if (-not (Test-Path -LiteralPath $parent -PathType Container)) { throw "Directory does not exist: $parent" }
            $temporary = Join-Path $parent ('.atelier-export-' + [Guid]::NewGuid().ToString('N'))
            try {
                [IO.File]::WriteAllLines($temporary, [string[]]$lines, [System.Text.UTF8Encoding]::new($false))
                [IO.File]::Move($temporary, $destination)
            } finally {
                Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
            }
            Write-Output "Exported $($tail[0]) to $($tail[1])"
            return
        }
        'import' {
            if ($tail.Count -lt 1) { throw 'Usage: atelier import <file> [id]' }
            $source = (Resolve-Path -LiteralPath $tail[0] -ErrorAction Stop).Path
            if (-not (Test-AtelierPreset $source)) { throw 'Preset validation failed.' }
            $id = if ($tail.Count -gt 1) { [string]$tail[1] } else { [IO.Path]::GetFileNameWithoutExtension($source) }
            if (-not (Test-AtelierId $id)) { throw "Invalid preset ID: $id" }
            $destination = Join-Path $paths.Presets "$id.preset"
            if ((Test-Path -LiteralPath $destination) -or (Test-Path -LiteralPath (Join-Path $paths.BuiltinPresets "$id.preset"))) { throw "Preset already exists: $id" }
            [IO.File]::Copy($source, $destination, $false)
            Write-Output "Imported personal preset: $id"
            return
        }
        'library' { Invoke-AtelierLibraryCommand -Arguments $tail; return }
        'plugin' { Invoke-AtelierPluginCommand -Arguments $tail; return }
        'doctor' {
            Write-Output 'Atelier environment diagnostics'
            Write-Output "PowerShell: $($PSVersionTable.PSVersion)"
            Write-Output "Platform:   $([Environment]::OSVersion.Platform)"
            Write-Output "Config:     $($paths.Config)"
            Write-Output "Presets:    $((Get-AtelierPresetIds).Count)"
            Write-Output "Extensions: $((Get-ChildItem -LiteralPath $paths.Plugins -Directory -ErrorAction SilentlyContinue | Measure-Object).Count)"
            Write-Output "Terminal:   $(if ($env:WT_SESSION) { 'Windows Terminal' } elseif ($env:TERM_PROGRAM) { $env:TERM_PROGRAM } else { 'unknown' })"
            $configurationFailures = 0
            try {
                $activeId = Get-AtelierActiveId
                if ($activeId) { Write-Output "[ok] Active preset: $activeId" }
            } catch {
                Write-Output "[error] Active selection — $($_.Exception.Message)"
                $configurationFailures++
            }
            foreach ($id in Get-AtelierPresetIds) {
                try {
                    $null = Get-AtelierEffectivePreset $id
                    Write-Output "[ok] Effective preset: $id"
                } catch {
                    Write-Output "[error] Effective preset: $id — $($_.Exception.Message)"
                    $configurationFailures++
                }
            }
            if ($configurationFailures -gt 0) { throw "$configurationFailures effective preset configuration(s) need attention." }
            return
        }
        'restore' {
            $escape = [char]27
            [Console]::Write("$escape]104$escape\$escape]110$escape\$escape]111$escape\$escape]112$escape\$escape[0 q")
            foreach ($selection in @($paths.Active, $paths.LegacyActive)) {
                if (Test-Path -LiteralPath $selection) { Remove-Item -LiteralPath $selection -Force }
            }
            Write-Output 'Terminal colours reset. Personal presets and overrides were kept.'
            return
        }
        default { throw "Unknown command '$command'. Run: atelier help" }
    }
}

Export-ModuleMember -Function Invoke-AtelierCommand, Get-AtelierPaths, Read-AtelierPreset, Test-AtelierPreset, Test-AtelierValue, Get-AtelierPresetIds, Get-AtelierPromptLine, Install-AtelierPromptIntegration, Get-AtelierPresetPath, Get-AtelierEffectivePreset
