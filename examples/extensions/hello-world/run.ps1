$name = if ($args.Count -gt 0) { [string]$args[0] } else { 'Atelier' }
Write-Output "Hello, $name. Extension $env:ATELIER_PLUGIN_ID is running on API $env:ATELIER_PLUGIN_API_VERSION."
Write-Output ("Arguments: " + ($args -join ' '))
if ($env:ATELIER_ACTIVE_PRESET) { Write-Output "Active preset: $env:ATELIER_ACTIVE_PRESET" }
