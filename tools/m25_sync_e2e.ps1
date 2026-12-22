param([Parameter(Mandatory)][string]$Godot)
$ErrorActionPreference = 'Stop'
& python (Join-Path $PSScriptRoot 'm25_sync_e2e.py') $Godot
exit $LASTEXITCODE
