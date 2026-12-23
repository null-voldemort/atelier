$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temporaryRoot -Force | Out-Null
$env:ATELIER_CONFIG_HOME = Join-Path $temporaryRoot 'config'
$originalLocalAppData = $env:LOCALAPPDATA
$env:LOCALAPPDATA = Join-Path $temporaryRoot 'localappdata'
$profilePath = $PROFILE.CurrentUserAllHosts
$profileExisted = Test-Path -LiteralPath $profilePath -PathType Leaf
$originalProfileBytes = if ($profileExisted) { [IO.File]::ReadAllBytes($profilePath) } else { $null }
$originalUserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$installer = Join-Path $projectRoot 'windows/install.ps1'
$appDirectory = Join-Path $env:LOCALAPPDATA 'Programs/Atelier'
$shim = Join-Path $appDirectory 'bin/atelier.cmd'
$sharedToolsDirectory = Join-Path $temporaryRoot 'shared-tools'
New-Item -ItemType Directory -Path $sharedToolsDirectory -Force | Out-Null
$originalPathParts = @($originalUserPath -split ';' | Where-Object { $_ })
$expectedPathWithShared = (@($originalPathParts) + $sharedToolsDirectory) -join ';'

try {
    Import-Module (Join-Path $projectRoot 'windows/Atelier.psm1') -Force

    $presetFiles = Get-ChildItem -LiteralPath (Join-Path $projectRoot 'presets') -Filter '*.preset' -File
    if ($presetFiles.Count -lt 1) { throw 'No built-in presets were found.' }
    foreach ($file in $presetFiles) {
        if (-not (Test-AtelierPreset $file.FullName)) { throw "Preset validation failed: $($file.Name)" }
    }

    if ((Get-AtelierPresetIds).Count -ne $presetFiles.Count) { throw 'Preset enumeration did not return all built-ins.' }

    $invalidPreset = Join-Path $temporaryRoot 'invalid.preset'
    @(
        'name=Invalid'
        'background=#111111'
        'foreground=#eeeeee'
        'background=#000000'
        'palette=#000000 #ff0000 #00ff00 #ffff00 #0000ff #ff00ff #00ffff #ffffff #555555 #ff5555 #55ff55 #ffff55 #5555ff #ff55ff #55ffff #eeeeee'
    ) | Set-Content -LiteralPath $invalidPreset -Encoding UTF8
    if (Test-AtelierPreset $invalidPreset) { throw 'Duplicate preset fields were accepted.' }

    Invoke-AtelierCommand -Arguments @('preview', 'nord') | Out-Null
    Invoke-AtelierCommand -Arguments @('use', 'nord') | Out-Null
    $paths = Get-AtelierPaths
    if (-not (Test-Path -LiteralPath $paths.Active -PathType Leaf)) { throw 'Active preset state was not written.' }
    $activeBackup = $paths.Active + '.test-backup'
    Move-Item -LiteralPath $paths.Active -Destination $activeBackup -Force
    New-Item -ItemType Directory -Path $paths.Active -Force | Out-Null
    $unsafeActiveRejected = $false
    try { Invoke-AtelierCommand -Arguments @('use', 'dracula') | Out-Null } catch { $unsafeActiveRejected = $true }
    if (-not $unsafeActiveRejected) { throw 'Native PowerShell wrote through an invalid active-selection directory.' }
    Remove-Item -LiteralPath $paths.Active -Recurse -Force
    Move-Item -LiteralPath $activeBackup -Destination $paths.Active -Force

    Invoke-AtelierCommand -Arguments @('set', 'prompt_symbol', '»') | Out-Null
    $override = Join-Path $paths.Overrides 'nord.conf'
    $overrideBackup = $override + '.test-backup'
    Move-Item -LiteralPath $override -Destination $overrideBackup -Force
    New-Item -ItemType Directory -Path $override -Force | Out-Null
    $unsafeOverrideRejected = $false
    try { Get-AtelierEffectivePreset 'nord' | Out-Null } catch { $unsafeOverrideRejected = $true }
    if (-not $unsafeOverrideRejected) { throw 'Native PowerShell ignored a directory at the override path.' }
    Remove-Item -LiteralPath $override -Recurse -Force
    Move-Item -LiteralPath $overrideBackup -Destination $override -Force
    if (-not (Select-String -LiteralPath $override -Pattern '^prompt_symbol=»$' -Quiet)) { throw 'Preset override was not stored.' }

    $effectiveBeforeRejectedChange = Get-AtelierEffectivePreset 'nord'
    $foregroundRejected = $false
    try { Invoke-AtelierCommand -Arguments @('set', 'foreground', '#111111') | Out-Null } catch { $foregroundRejected = $true }
    if (-not $foregroundRejected) { throw 'Native PowerShell accepted an unreadable effective foreground.' }
    $effectiveAfterRejectedChange = Get-AtelierEffectivePreset 'nord'
    if ($effectiveAfterRejectedChange.foreground -cne $effectiveBeforeRejectedChange.foreground) { throw 'Rejected foreground change modified the effective preset.' }
    $accentRejected = $false
    try { Invoke-AtelierCommand -Arguments @('set', 'name_color', '#111111') | Out-Null } catch { $accentRejected = $true }
    if (-not $accentRejected) { throw 'Native PowerShell accepted an unreadable prompt accent.' }
    $savedOverride = [IO.File]::ReadAllBytes($override)
    try {
        [IO.File]::WriteAllText($override, "foreground=#111111`n", [System.Text.UTF8Encoding]::new($false))
        $doctorRejected = $false
        try { Invoke-AtelierCommand -Arguments @('doctor') | Out-Null } catch { $doctorRejected = $true }
        if (-not $doctorRejected) { throw 'Native PowerShell diagnostics did not flag an unreadable effective override.' }
    } finally {
        [IO.File]::WriteAllBytes($override, $savedOverride)
    }

    $exported = Join-Path $temporaryRoot 'nord-copy.preset'
    Invoke-AtelierCommand -Arguments @('export', 'nord', $exported) | Out-Null
    if (-not (Test-AtelierPreset $exported)) { throw 'Exported preset failed validation.' }

    $importedId = 'windows-imported'
    Invoke-AtelierCommand -Arguments @('import', $exported, $importedId) | Out-Null
    if ($importedId -notin (Get-AtelierPresetIds)) { throw 'Imported preset was not found.' }

    Invoke-AtelierCommand -Arguments @('library', 'tags', $importedId, 'dark,blue,minimal') | Out-Null
    Invoke-AtelierCommand -Arguments @('library', 'collection', $importedId, 'workstation') | Out-Null
    $libraryPath = Get-AtelierPresetPath $importedId
    $libraryPreset = Read-AtelierPreset $libraryPath
    if ($libraryPreset.tags -cne 'dark,blue,minimal' -or $libraryPreset.collection -cne 'workstation') { throw 'Native library metadata was not stored.' }
    $librarySearch = Invoke-AtelierCommand -Arguments @('library', 'search', 'workstation') | Out-String
    if ($librarySearch -notmatch $importedId) { throw 'Native library search did not find collection metadata.' }
    $libraryFilter = Invoke-AtelierCommand -Arguments @('library', 'list', '--tag', 'minimal') | Out-String
    if ($libraryFilter -notmatch $importedId) { throw 'Native library tag filter did not find the preset.' }
    if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $paths.History $importedId) '000001.preset'))) { throw 'Native metadata edits did not create a revision.' }
    $builtInMetadataRejected = $false
    try { Invoke-AtelierCommand -Arguments @('library', 'collection', 'nord', 'favourite') | Out-Null } catch { $builtInMetadataRejected = $true }
    if (-not $builtInMetadataRejected) { throw 'Native library allowed metadata changes to a built-in preset.' }
    Invoke-AtelierCommand -Arguments @('library', 'tag-add', $importedId, 'compact') | Out-Null
    Invoke-AtelierCommand -Arguments @('library', 'tag-remove', $importedId, 'blue') | Out-Null
    $libraryPreset = Read-AtelierPreset $libraryPath
    if ($libraryPreset.tags -cne 'dark,minimal,compact') { throw 'Native library tag editing did not preserve the tag list.' }

    $pluginSource = Join-Path $temporaryRoot 'sample-plugin'
    New-Item -ItemType Directory -Path $pluginSource -Force | Out-Null
    @(
        'id=windows-sample'
        'name=Windows Sample'
        'version=1.0.0'
        'api_version=1'
        'description=Native PowerShell test extension'
        'entry_powershell=run.ps1'
    ) | Set-Content -LiteralPath (Join-Path $pluginSource 'plugin.ini') -Encoding UTF8
    @(
        'Write-Output "PLUGIN:${env:ATELIER_PLUGIN_ID}:${env:ATELIER_PLUGIN_API_VERSION}"'
        'Write-Output ("ARG:" + [string]::Join([char]32, $args))'
    ) | Set-Content -LiteralPath (Join-Path $pluginSource 'run.ps1') -Encoding UTF8
    Invoke-AtelierCommand -Arguments @('plugin', 'install', $pluginSource) | Out-Null
    $pluginList = Invoke-AtelierCommand -Arguments @('plugin', 'list') | Out-String
    if ($pluginList -notmatch 'windows-sample.*disabled') { throw 'New plugins must be disabled by default.' }
    $disabledRunRejected = $false
    try { Invoke-AtelierCommand -Arguments @('plugin', 'run', 'windows-sample') | Out-Null } catch { $disabledRunRejected = $true }
    if (-not $disabledRunRejected) { throw 'Disabled plugin was allowed to execute.' }
    Invoke-AtelierCommand -Arguments @('plugin', 'enable', 'windows-sample') | Out-Null
    $pluginOutput = Invoke-AtelierCommand -Arguments @('plugin', 'run', 'windows-sample', 'hello world') | Out-String
    if ($pluginOutput -notmatch 'PLUGIN:windows-sample:1' -or $pluginOutput -notmatch 'ARG:hello world') {
        throw 'Native PowerShell plugin did not receive its runtime context or arguments.'
    }
    $enabledRemovalRejected = $false
    try { Invoke-AtelierCommand -Arguments @('plugin', 'remove', 'windows-sample') | Out-Null } catch { $enabledRemovalRejected = $true }
    if (-not $enabledRemovalRejected) { throw 'Enabled plugin was allowed to be removed.' }
    Invoke-AtelierCommand -Arguments @('plugin', 'disable', 'windows-sample') | Out-Null
    Invoke-AtelierCommand -Arguments @('plugin', 'remove', 'windows-sample') | Out-Null

    $reported = Invoke-AtelierCommand -Arguments @('version') 2>&1 | Out-String
    if ($reported -notmatch '5\.0\.0') { throw 'PowerShell version command did not report the expected version.' }

    # Verify that reinstalling does not duplicate PATH entries or prompt blocks,
    # and that uninstall preserves later user edits to both locations.
    $profileDirectory = Split-Path -Parent $profilePath
    if (-not (Test-Path -LiteralPath $profileDirectory)) { New-Item -ItemType Directory -Path $profileDirectory -Force | Out-Null }
    $profileBeforeInstall = "Write-Output 'preserve-no-newline'"
    [IO.File]::WriteAllText($profilePath, $profileBeforeInstall, [System.Text.UTF8Encoding]::new($false))

    & $installer -InstallPromptIntegration
    if (-not (Test-Path -LiteralPath $shim -PathType Leaf)) { throw 'Native installer did not create the command shim.' }
    $shimOutput = & $shim list | Out-String
    if ($shimOutput -notmatch 'dracula') { throw 'Installed native command could not load its preset library.' }
    & $installer -InstallPromptIntegration
    $installedProfile = [IO.File]::ReadAllText($profilePath)
    if ([regex]::Matches($installedProfile, [regex]::Escape('# Atelier prompt integration begin')).Count -ne 1) {
        throw 'Repeated installation duplicated the managed prompt integration block.'
    }

    $userPathAfterInstall = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ((@($userPathAfterInstall -split ';' | Where-Object { $_ -ieq (Join-Path $appDirectory 'bin') })).Count -ne 1) {
        throw 'Repeated installation duplicated the Atelier PATH entry.'
    }
    [Environment]::SetEnvironmentVariable('Path', ($userPathAfterInstall + ';' + $sharedToolsDirectory), 'User')
    [IO.File]::AppendAllText($profilePath, "`r`nWrite-Output 'added-after-install'", [System.Text.UTF8Encoding]::new($false))

    & $installer -Uninstall
    if (Test-Path -LiteralPath $shim) { throw 'Native uninstaller did not remove the command shim.' }
    if (Test-Path -LiteralPath $appDirectory) { throw 'Native uninstaller did not remove its application directory.' }
    if ([Environment]::GetEnvironmentVariable('Path', 'User') -cne $expectedPathWithShared) {
        throw 'Native uninstaller did not remove only its own PATH entry.'
    }
    $restoredProfile = [IO.File]::ReadAllText($profilePath)
    $expectedProfile = $profileBeforeInstall + "`r`nWrite-Output 'added-after-install'"
    if ($restoredProfile -cne $expectedProfile) { throw 'Native uninstaller changed unrelated PowerShell profile content.' }

    # A profile file created only for the managed prompt block is removed on uninstall.
    if (Test-Path -LiteralPath $profilePath) { Remove-Item -LiteralPath $profilePath -Force }
    & $installer -InstallPromptIntegration
    if (-not (Test-Path -LiteralPath $profilePath -PathType Leaf)) { throw 'Prompt integration did not create a missing profile file.' }
    & $installer -Uninstall
    if (Test-Path -LiteralPath $profilePath) { throw 'Uninstaller left an empty profile file that it created.' }

    # Also cover the case where the original profile already ended with a newline.
    $profileWithNewline = "Write-Output 'preserve-trailing-newline'`r`n"
    [IO.File]::WriteAllText($profilePath, $profileWithNewline, [System.Text.UTF8Encoding]::new($false))
    & $installer -InstallPromptIntegration
    & $installer -Uninstall
    if ([IO.File]::ReadAllText($profilePath) -cne $profileWithNewline) {
        throw 'Native uninstaller changed the existing PowerShell profile line ending.'
    }
    if ([Environment]::GetEnvironmentVariable('Path', 'User') -cne $expectedPathWithShared) {
        throw 'Native uninstaller changed an unrelated PATH entry.'
    }

    # Preserve BOM-marked UTF-16 PowerShell profiles as well.
    $profileUtf16 = "Write-Output 'preserve-utf16'`r`n"
    $utf16Encoding = [System.Text.UnicodeEncoding]::new($false, $true)
    [IO.File]::WriteAllText($profilePath, $profileUtf16, $utf16Encoding)
    & $installer -InstallPromptIntegration
    & $installer -Uninstall
    $utf16Bytes = [IO.File]::ReadAllBytes($profilePath)
    if ($utf16Bytes.Length -lt 2 -or $utf16Bytes[0] -ne 0xFF -or $utf16Bytes[1] -ne 0xFE) {
        throw 'Native uninstaller did not preserve the PowerShell profile encoding.'
    }
    if ([IO.File]::ReadAllText($profilePath) -cne $profileUtf16) {
        throw 'Native uninstaller changed the UTF-16 PowerShell profile content.'
    }

    # The selection is shared with the Bash edition; old state/active files still load.
    Invoke-AtelierCommand -Arguments @('use', 'nord') | Out-Null
    $paths = Get-AtelierPaths
    if ($paths.Active -cne (Join-Path $paths.Config 'active')) { throw 'Active selection is not shared with the Bash edition.' }
    Move-Item -LiteralPath $paths.Active -Destination $paths.LegacyActive -Force
    if ((Invoke-AtelierCommand -Arguments @('show') | Select-Object -First 1) -cne 'preset=nord') { throw 'Legacy selection was not read.' }
    Invoke-AtelierCommand -Arguments @('use', 'nord') | Out-Null
    if (Test-Path -LiteralPath $paths.LegacyActive) { throw 'Legacy selection was not migrated.' }

    # Prompt colours and exit status.
    $savedNoColor = $env:NO_COLOR; $env:NO_COLOR = $null
    Invoke-AtelierCommand -Arguments @('set', 'prompt_layout', '{dir}{status}{sym}') | Out-Null
    $line = Get-AtelierPromptLine -Status 7
    if (-not $line.Contains([string][char]27 + '[38;2;')) { throw 'Prompt colours were not applied.' }
    if (-not $line.Contains('7')) { throw 'Prompt status token was empty.' }
    $env:NO_COLOR = $savedNoColor

    # Files shared with Bash must not start with a byte-order mark, and
    # relative export paths follow the PowerShell location.
    Push-Location -LiteralPath $temporaryRoot
    try {
        Invoke-AtelierCommand -Arguments @('export', 'nord', 'relative.preset') | Out-Null
        $relative = Join-Path $temporaryRoot 'relative.preset'
        if (-not (Test-Path -LiteralPath $relative)) { throw 'Relative export used the wrong directory.' }
        if ([IO.File]::ReadAllBytes($relative)[0] -eq 0xEF) { throw 'Export started with a byte-order mark.' }
    } finally { Pop-Location }

    # install.cmd must work when launched from PowerShell 7 (inherited module path).
    $command = Join-Path $projectRoot 'windows/install.cmd'
    & cmd.exe /c $command -InstallPromptIntegration
    if ($LASTEXITCODE -ne 0) { throw 'install.cmd failed.' }
    & cmd.exe /c $shim version
    if ($LASTEXITCODE -ne 0) { throw 'The installed command failed.' }
    & cmd.exe /c $command -Uninstall
    if ($LASTEXITCODE -ne 0) { throw 'install.cmd -Uninstall failed.' }

    Write-Output 'PowerShell native smoke tests passed.'
} finally {
    if (Test-Path -LiteralPath $shim) { & $installer -Uninstall }
    if ($profileExisted) {
        [IO.File]::WriteAllBytes($profilePath, $originalProfileBytes)
    } elseif (Test-Path -LiteralPath $profilePath) {
        Remove-Item -LiteralPath $profilePath -Force
    }
    [Environment]::SetEnvironmentVariable('Path', $originalUserPath, 'User')
    $env:LOCALAPPDATA = $originalLocalAppData
    Remove-Item -LiteralPath $temporaryRoot -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:ATELIER_CONFIG_HOME -ErrorAction SilentlyContinue
    Remove-Module Atelier -Force -ErrorAction SilentlyContinue
}
