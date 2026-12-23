[CmdletBinding()]
param(
    [switch]$Uninstall,
    [switch]$InstallPromptIntegration
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'This installer is for Windows PowerShell sessions.' }

$appDirectory = Join-Path $env:LOCALAPPDATA 'Programs/Atelier'
$binDirectory = Join-Path $appDirectory 'bin'
$shim = Join-Path $binDirectory 'atelier.cmd'
$stateFile = Join-Path $appDirectory 'install-state.json'
$profilePath = $PROFILE.CurrentUserAllHosts
$profileBegin = '# Atelier prompt integration begin'
$profileEnd = '# Atelier prompt integration end'

function ConvertTo-NormalizedPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $candidate = $Path.Trim().Trim('"')
    try { return [IO.Path]::GetFullPath($candidate).TrimEnd('\', '/') }
    catch { return $candidate.TrimEnd('\', '/') }
}

function Read-InstallState {
    if (-not (Test-Path -LiteralPath $stateFile -PathType Leaf)) { return @{} }
    try {
        $parsed = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json -ErrorAction Stop
        if ($parsed -is [System.Collections.IDictionary]) { return $parsed }
        return @{
            PathAdded = [bool]$parsed.PathAdded
            ProfileSeparatorAdded = [bool]$parsed.ProfileSeparatorAdded
            ProfileCreated = [bool]$parsed.ProfileCreated
            Profiles = @($parsed.Profiles | Where-Object { $_ })
        }
    } catch { return @{} }
}

function Get-ProfileTextEncoding {
    param([string]$Path)
    $encoding = [System.Text.UTF8Encoding]::new($false)
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $bytes = [IO.File]::ReadAllBytes($Path)
        if ($bytes.Length -ge 4 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE -and $bytes[2] -eq 0 -and $bytes[3] -eq 0) {
            $encoding = [System.Text.UTF32Encoding]::new($false, $true)
        } elseif ($bytes.Length -ge 4 -and $bytes[0] -eq 0 -and $bytes[1] -eq 0 -and $bytes[2] -eq 0xFE -and $bytes[3] -eq 0xFF) {
            $encoding = [System.Text.UTF32Encoding]::new($true, $true)
        } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
            $encoding = [System.Text.UnicodeEncoding]::new($false, $true)
        } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
            $encoding = [System.Text.UnicodeEncoding]::new($true, $true)
        } elseif ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            $encoding = [System.Text.UTF8Encoding]::new($true)
        }
    }
    return $encoding
}

function Write-ProfileTextPreservingEncoding {
    param([string]$Path, [string]$Content)
    [IO.File]::WriteAllText($Path, $Content, (Get-ProfileTextEncoding -Path $Path))
}

# The .NET environment API expands %VARIABLES% and rewrites PATH as a plain
# string, so read and write the registry value directly.
function Get-RawUserPath {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
    if (-not $key) { return '' }
    try { return [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
    finally { $key.Close() }
}

function Set-RawUserPath {
    param([AllowEmptyString()][string]$Value)
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    try {
        $kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
        if (@($key.GetValueNames()) -contains 'Path') { $kind = $key.GetValueKind('Path') }
        $key.SetValue('Path', $Value, $kind)
    } finally { $key.Close() }
    # Setting and clearing a throwaway variable tells open applications to reload.
    [Environment]::SetEnvironmentVariable('ATELIER_PATH_REFRESH', '1', 'User')
    [Environment]::SetEnvironmentVariable('ATELIER_PATH_REFRESH', $null, 'User')
}

# Windows PowerShell 5.1 and PowerShell 7 each read their own profile.
function Get-ProfileTargets {
    $targets = @($profilePath)
    $folder = Split-Path -Parent $profilePath
    $documents = Split-Path -Parent $folder
    $name = Split-Path -Leaf $folder
    if ($name -ceq 'PowerShell') {
        $targets += Join-Path (Join-Path $documents 'WindowsPowerShell') 'profile.ps1'
    } elseif ($name -ceq 'WindowsPowerShell' -and (Get-Command pwsh -ErrorAction SilentlyContinue)) {
        $targets += Join-Path (Join-Path $documents 'PowerShell') 'profile.ps1'
    }
    return $targets
}

# What an earlier install recorded about one profile file.
function Get-ProfileRecord {
    param($State, [string]$Path)
    foreach ($record in @($State.Profiles)) {
        if ($record -and $record.Path -ieq $Path) { return $record }
    }
    if ($Path -ieq $profilePath -and -not @($State.Profiles | Where-Object { $_ }).Count) {
        return @{ Path = $Path; SeparatorAdded = [bool]$State.ProfileSeparatorAdded; Created = [bool]$State.ProfileCreated }
    }
    return @{ Path = $Path; SeparatorAdded = $false; Created = $false }
}

function Remove-ProfileBlock {
    param($Record)
    $path = [string]$Record.Path
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $content = [IO.File]::ReadAllText($path)
    $pattern = '(?ms)^' + [regex]::Escape($profileBegin) + '\r?\n.*?^' + [regex]::Escape($profileEnd) + '(?=\r?\n|$)'
    if ([bool]$Record.SeparatorAdded) { $pattern = '(?ms)\r?\n' + $pattern }
    $cleaned = [regex]::Replace($content, $pattern, '')
    if ([bool]$Record.Created -and [string]::IsNullOrEmpty($cleaned)) {
        Remove-Item -LiteralPath $path -Force
    } elseif ($cleaned -cne $content) {
        Write-ProfileTextPreservingEncoding -Path $path -Content $cleaned
    }
}

function Add-ProfileBlock {
    param([string]$Path, $Record)
    $directory = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $directory)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
    $exists = Test-Path -LiteralPath $Path -PathType Leaf
    $existing = if ($exists) { [IO.File]::ReadAllText($Path) } else { '' }
    if ($existing -match [regex]::Escape($profileBegin)) { return $Record }

    $separator = ''
    if ($existing.Length -gt 0 -and -not ($existing.EndsWith("`n") -or $existing.EndsWith("`r"))) {
        $separator = [Environment]::NewLine
    }
    $module = $appDirectory.Replace("'", "''") + '/Atelier.psm1'
    # Guarded, so removing Atelier by hand stays silent.
    $block = $separator + $profileBegin + "`r`nif (Test-Path -LiteralPath '$module') {`r`n    Import-Module '$module'`r`n    Install-AtelierPromptIntegration`r`n}`r`n" + $profileEnd
    # Windows PowerShell 5.1 needs a BOM to read a non-ASCII user folder correctly.
    $encoding = Get-ProfileTextEncoding -Path $Path
    if (-not $exists) { $encoding = [System.Text.UTF8Encoding]::new($true) }
    [IO.File]::AppendAllText($Path, $block, $encoding)
    return @{ Path = $Path; SeparatorAdded = ($separator.Length -gt 0); Created = (-not $exists -or [bool]$Record.Created) }
}

# Ask before changing a security setting; never fail the install over it.
function Confirm-PromptPolicy {
    try {
        # Ignore the Process scope: it only reflects how this installer was started.
        $policy = 'Restricted'
        $source = ''
        foreach ($scope in @('MachinePolicy', 'UserPolicy', 'CurrentUser', 'LocalMachine')) {
            $value = [string](Get-ExecutionPolicy -Scope $scope)
            if ($value -ne 'Undefined') { $policy = $value; $source = $scope; break }
        }
        if ($policy -notin @('Restricted', 'AllSigned')) { return }
        if ($source -in @('MachinePolicy', 'UserPolicy')) {
            Write-Warning "Your organisation's policy ($policy) stops the prompt from loading. The atelier command still works."
            return
        }
        Write-Output 'Windows currently blocks PowerShell from loading the Atelier prompt.'
        $answer = ''
        if ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
            $answer = Read-Host 'Allow local scripts for your account only (RemoteSigned)? [y/N]'
        }
        if ($answer -match '^(y|yes)$') {
            # Reports an override by this installer's own Process scope as an error.
            try { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force } catch { Write-Verbose $_.Exception.Message }
            if ([string](Get-ExecutionPolicy -Scope CurrentUser) -eq 'RemoteSigned') { Write-Output 'Allowed.'; return }
        }
        Write-Warning 'The prompt will not load until you run: Set-ExecutionPolicy -Scope CurrentUser RemoteSigned'
    } catch {
        Write-Warning "Could not check the execution policy: $($_.Exception.Message)"
    }
}

if ($Uninstall) {
    $state = Read-InstallState
    $pathWasAdded = [bool]$state.PathAdded

    if ($pathWasAdded) {
        $userPath = Get-RawUserPath
        $pathParts = @($userPath -split ';' | Where-Object { $_ })
        $normalizedBin = ConvertTo-NormalizedPath $binDirectory
        $removedOurEntry = $false
        $remainingPath = @(
            foreach ($entry in $pathParts) {
                if (-not $removedOurEntry -and (ConvertTo-NormalizedPath $entry) -ieq $normalizedBin) {
                    $removedOurEntry = $true
                    continue
                }
                $entry
            }
        )
        if ($removedOurEntry) {
            Set-RawUserPath ($remainingPath -join ';')
        }
    }

    $records = @($state.Profiles | Where-Object { $_ })
    if (-not $records.Count) { $records = @(Get-ProfileRecord -State $state -Path $profilePath) }
    foreach ($record in $records) { Remove-ProfileBlock -Record $record }

    Remove-Item -LiteralPath $appDirectory -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output 'Atelier was uninstalled. Personal settings and presets were kept.'
    return
}

$sourceRoot = Split-Path -Parent $PSScriptRoot
$sourceModule = Join-Path $PSScriptRoot 'Atelier.psm1'
$sourceLauncher = Join-Path $PSScriptRoot 'atelier.ps1'
$sourcePresets = Join-Path $sourceRoot 'presets'
if (-not (Test-Path -LiteralPath $sourceModule -PathType Leaf) -or -not (Test-Path -LiteralPath $sourceLauncher -PathType Leaf) -or -not (Test-Path -LiteralPath $sourcePresets -PathType Container)) {
    throw 'The Atelier Windows package is incomplete.'
}

$previousState = Read-InstallState
New-Item -ItemType Directory -Path $binDirectory -Force | Out-Null
Copy-Item -LiteralPath $sourceModule -Destination (Join-Path $appDirectory 'Atelier.psm1') -Force
Copy-Item -LiteralPath $sourceLauncher -Destination (Join-Path $appDirectory 'atelier.ps1') -Force
if (Test-Path -LiteralPath (Join-Path $appDirectory 'presets')) {
    Remove-Item -LiteralPath (Join-Path $appDirectory 'presets') -Recurse -Force
}
Copy-Item -LiteralPath $sourcePresets -Destination $appDirectory -Recurse -Force

foreach ($installed in @('Atelier.psm1', 'atelier.ps1')) {
    try { Unblock-File -LiteralPath (Join-Path $appDirectory $installed) -ErrorAction Stop } catch { Write-Verbose $_.Exception.Message }
}

$engine = (Get-Process -Id $PID).Path
# %~dp0 keeps the user's folder name out of this ASCII file.
$shimContent = "@echo off`r`nsetlocal`r`nset `"PSModulePath=`"`r`n`"$engine`" -NoLogo -NoProfile -ExecutionPolicy Bypass -File `"%~dp0..\atelier.ps1`" %*`r`n"
Set-Content -LiteralPath $shim -Value $shimContent -Encoding ASCII

$userPath = Get-RawUserPath
$pathParts = @($userPath -split ';' | Where-Object { $_ })
$normalizedBin = ConvertTo-NormalizedPath $binDirectory
$pathExists = @($pathParts | Where-Object { (ConvertTo-NormalizedPath $_) -ieq $normalizedBin }).Count -gt 0
$pathWasAdded = [bool]$previousState.PathAdded
if (-not $pathExists) {
    Set-RawUserPath ((@($pathParts) + $binDirectory) -join ';')
    $pathWasAdded = $true
}

$records = @($previousState.Profiles | Where-Object { $_ })
if ($InstallPromptIntegration) {
    $records = @(
        foreach ($target in Get-ProfileTargets) {
            Add-ProfileBlock -Path $target -Record (Get-ProfileRecord -State $previousState -Path $target)
        }
    )
}
$primary = @{ SeparatorAdded = [bool]$previousState.ProfileSeparatorAdded; Created = [bool]$previousState.ProfileCreated }
foreach ($record in $records) { if ($record.Path -ieq $profilePath) { $primary = $record } }

@{
    PathAdded = $pathWasAdded
    ProfileSeparatorAdded = [bool]$primary.SeparatorAdded
    ProfileCreated = [bool]$primary.Created
    Profiles = $records
} | ConvertTo-Json -Compress -Depth 4 | Set-Content -LiteralPath $stateFile -Encoding UTF8

Write-Output 'Atelier is installed.'
if ($InstallPromptIntegration) { Confirm-PromptPolicy }
Write-Output ''
Write-Output 'Next: open a NEW PowerShell window and type:  atelier use nord'
if (-not $InstallPromptIntegration) {
    Write-Output 'Run install.cmd -InstallPromptIntegration to enable the Atelier PowerShell prompt.'
}
