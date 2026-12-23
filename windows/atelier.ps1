$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Atelier.psm1') -Force
try {
    Invoke-AtelierCommand -Arguments @($args)
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} catch {
    [Console]::Error.WriteLine("atelier: $($_.Exception.Message)")
    exit 1
}
