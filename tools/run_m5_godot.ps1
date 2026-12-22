param(
    [Parameter(Mandatory)][string]$Name,
    [string[]]$GodotArgs = @()
)
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
$Engine = Join-Path (Split-Path -Parent $Repo) 'godot4-living-room-slice/.tools/godot/Godot_v4.8-stable_win64_console.exe'
$Logs = Join-Path $Repo 'artifacts/verify/m5'
New-Item -ItemType Directory -Force -Path $Logs | Out-Null
$Arguments = @('--path', ('"' + (Join-Path $Repo 'app') + '"')) + $GodotArgs
$Run = Start-Process -FilePath $Engine -ArgumentList $Arguments -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Logs "$Name.stdout") -RedirectStandardError (Join-Path $Logs "$Name.stderr") -PassThru
if (-not $Run.WaitForExit(90000)) {
    $Run.Kill()
    throw "Godot timed out. See $Logs"
}
Get-Content (Join-Path $Logs "$Name.stdout") -Tail 15
Get-Content (Join-Path $Logs "$Name.stderr") -Tail 12
Write-Output "exit=$($Run.ExitCode) stderr_bytes=$((Get-Item (Join-Path $Logs "$Name.stderr")).Length)"
exit $Run.ExitCode
