# One-command release: rebuild the Windows release GDExtension, export the
# game with Godot, check that the exported build starts cleanly, then push it
# to itch.io via butler (only uploads what changed, generates patches for the
# itch.io app automatically). Mirrors aevoria-simulator's deploy_to_itch.ps1.
#
# Requires:
#   - Godot 4.7.2 (the console .exe). Set the GODOT_EXE environment variable
#     if it isn't at the default location below.
#   - The 4.7.2 export templates: in Godot, Editor > Manage Export Templates >
#     Download and Install.
#   - Python with SCons, and a C++ compiler. The script rebuilds the release
#     DLL every time (a no-op if nothing changed), so a stale one never ships.
#   - butler installed and logged in (`butler login`) -- already done on
#     this machine, credentials live at ~/.config/itch/butler_creds.
#
# Usage: powershell -File deploy_to_itch.ps1               build, check, publish
#        powershell -File deploy_to_itch.ps1 -ExportOnly   stop before publishing

param(
    [switch]$ExportOnly
)

$ErrorActionPreference = "Stop"

$GodotVersion = "4.7.2.stable"
$GodotExe = if ($env:GODOT_EXE) { $env:GODOT_EXE } else {
    Join-Path $env:USERPROFILE "Downloads\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"
}
$ButlerExe = Join-Path $env:LOCALAPPDATA "butler\butler.exe"
$ItchGame = "overby-industries/project-helga-ssto-44-starlifter-ii-flight-simulator"
$ItchTarget = "${ItchGame}:windows"
$RepoRoot = Split-Path $PSScriptRoot -Parent
$BuildDir = Join-Path $PSScriptRoot "builds\windows-release"
$BuildExe = Join-Path $BuildDir "HelgaFlightSim.exe"

# butler writes progress and errors to stderr, which Windows PowerShell turns
# into terminating errors under "Stop". Check its exit code instead.
function Invoke-ButlerStatus {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = & $ButlerExe status $ItchGame --json 2>$null
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
    }
    if ($code -ne 0) { return $null }
    return $output
}

function Get-LiveBuildId {
    $statusJson = Invoke-ButlerStatus | Select-String '"type":"result"'
    if (-not $statusJson) { return $null }
    $status = ($statusJson | Select-Object -Last 1).ToString() | ConvertFrom-Json
    return ($status.value.channels | Where-Object { $_.name -eq "windows" }).head
}

# ---- Fail early, with the fix, if anything is missing ----------------------
if (-not (Test-Path $GodotExe)) {
    throw "Godot not found at '$GodotExe'. Install Godot 4.7.2 or set the GODOT_EXE environment variable."
}
$actualVersion = ((& $GodotExe --version) | Select-Object -Last 1).Trim()
if (-not $actualVersion.StartsWith($GodotVersion)) {
    throw "Expected Godot $GodotVersion, but '$GodotExe' is $actualVersion."
}
$TemplateExe = Join-Path $env:APPDATA "Godot\export_templates\$GodotVersion\windows_release_x86_64.exe"
if (-not (Test-Path $TemplateExe)) {
    throw "Godot $GodotVersion export templates are not installed. In Godot: Editor > Manage Export Templates > Download and Install."
}
if (-not $ExportOnly) {
    if (-not (Test-Path $ButlerExe)) { throw "butler not found at '$ButlerExe'." }
    if (-not (Invoke-ButlerStatus)) {
        throw "butler can't read '$ItchGame'. Check the itch.io account name, or run 'butler login'."
    }
}

# ---- Build and export -------------------------------------------------------
Write-Host "Building the release GDExtension..."
Push-Location $RepoRoot
try {
    python -m SCons platform=windows target=template_release
    if ($LASTEXITCODE -ne 0) { throw "SCons release build failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
}

Write-Host "Exporting release build with Godot $actualVersion..."
New-Item -ItemType Directory -Force $BuildDir | Out-Null
# --path is required explicitly -- Godot has no project-discovery fallback,
# so this only "worked" before by accident of whatever directory the caller
# happened to already be in. $PSScriptRoot is this script's own directory
# (godot/), which is always the project root regardless of where the script
# is invoked from.
& $GodotExe --headless --path $PSScriptRoot --export-release "Windows Desktop" $BuildExe
if ($LASTEXITCODE -ne 0) { throw "Godot export failed with exit code $LASTEXITCODE" }
if (-not (Test-Path $BuildExe)) { throw "Export reported success, but '$BuildExe' is missing." }
if (-not (Test-Path (Join-Path $BuildDir "libhelgaflightsim.windows.template_release.x86_64.dll"))) {
    throw "The export is missing the release GDExtension DLL."
}

Copy-Item (Join-Path $PSScriptRoot "packaging\Create Desktop Shortcut.bat") $BuildDir -Force

# ---- Smoke test: start the exported game and read its log -------------------
Write-Host "Checking that the exported build starts cleanly..."
$SmokeLog = Join-Path $env:TEMP "helga-export-smoke-test.log"
if (Test-Path $SmokeLog) { Remove-Item $SmokeLog -Force }
# --fixed-fps runs frames back to back, so 600 frames is 10 s of game time.
# --smoke-test (see main_menu.gd) jumps straight into the flight scene.
$game = Start-Process -FilePath $BuildExe -PassThru -ArgumentList @(
    "--headless", "--log-file", "`"$SmokeLog`"", "--fixed-fps", "60", "--quit-after", "600", "--", "--smoke-test")
$null = $game.Handle # Windows PowerShell only reports ExitCode if the handle was opened
if (-not $game.WaitForExit(120000)) {
    $game.Kill()
    throw "The exported game did not exit within 2 minutes."
}
if ($game.ExitCode -ne 0) { throw "The exported game exited with code $($game.ExitCode) (crash?). Log: $SmokeLog" }
if (-not (Test-Path $SmokeLog)) { throw "The exported game wrote no log at '$SmokeLog'." }
$problems = Select-String -Path $SmokeLog -Pattern "SCRIPT ERROR", "^ERROR:", "Parse Error"
if ($problems) {
    $problems | Select-Object -First 10 | ForEach-Object { Write-Host "  $($_.Line)" }
    throw "The exported game logged errors; not publishing. Full log: $SmokeLog"
}
if (-not (Select-String -Path $SmokeLog -SimpleMatch "Smoke test: running res://scenes/main.tscn")) {
    throw "The exported game never reached the flight scene; not publishing. Full log: $SmokeLog"
}

if ($ExportOnly) {
    Write-Host "Export checked and ready in $BuildDir (not published)."
    exit 0
}

# ---- Publish ----------------------------------------------------------------
# Recorded BEFORE the push, so the post-push poll below has something to
# compare against -- `butler status` right after a push can still return the
# PREVIOUS build for a few seconds while itch.io finishes processing the new
# one ("Build is now processing, should be up in a bit" is not a formality).
$beforeBuild = Get-LiveBuildId

Write-Host "Pushing to itch.io ($ItchTarget)..."
& $ButlerExe push $BuildDir $ItchTarget
if ($LASTEXITCODE -ne 0) { throw "butler push failed with exit code $LASTEXITCODE" }

# Pull the build number butler just assigned (the same number shown on the
# public itch.io page) and stamp it as "1.0.<N>" everywhere else in the repo
# that quotes a version -- see sync_version.ps1 at the repo root for the
# exact file list. This intentionally reads it back from `butler status`
# rather than trusting a locally-incremented counter, since butler is the
# actual source of truth for "what build is live." Polls until the head
# build id actually changes (or times out), rather than trusting the first
# response.
Write-Host "Waiting for itch.io to finish processing the new build..."
$build = $null
for ($i = 0; $i -lt 60; $i++) {
    $build = Get-LiveBuildId
    if ($build -and (-not $beforeBuild -or $build.id -ne $beforeBuild.id)) { break }
    Start-Sleep -Seconds 5
}
if (-not $build -or ($beforeBuild -and $build.id -eq $beforeBuild.id)) {
    throw "Timed out waiting for the new build to appear in butler status -- version numbers NOT synced. Re-run sync_version.ps1 by hand once 'butler status $ItchGame' shows the new build."
}
if ($build.state -ne "completed") {
    Write-Host "Warning: new build $($build.id) is still in state '$($build.state)', not 'completed' -- proceeding anyway since the version number itself won't change further."
}
$buildNumber = $build.version
Write-Host "Syncing repo version numbers to build #$buildNumber..."
powershell -File (Join-Path $PSScriptRoot "..\sync_version.ps1") -BuildNumber $buildNumber
if ($LASTEXITCODE -ne 0) { throw "sync_version.ps1 failed with exit code $LASTEXITCODE" }

Write-Host "Done. Live version: 1.0.$buildNumber -- check status with: $ButlerExe status $ItchGame"
