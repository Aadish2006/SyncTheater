$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$BuildDir = Join-Path $Root "build-win"

Write-Host "=== SyncTheater Windows Host Build (Phase N4) ===" -ForegroundColor Cyan

cmake -S $Root -B $BuildDir -A x64
cmake --build $BuildDir --config Release --parallel

Write-Host "`nRunning sync_win_core_tests..." -ForegroundColor Cyan
ctest --test-dir $BuildDir -C Release --output-on-failure

$ExePath = Join-Path $BuildDir "Release\SyncTheaterWinHost.exe"
Write-Host "`nBuilt executable: $ExePath" -ForegroundColor Green
Write-Host "Note: Allow UDP port 9000 (Inbound & Outbound) in Windows Defender Firewall when prompted." -ForegroundColor Yellow
