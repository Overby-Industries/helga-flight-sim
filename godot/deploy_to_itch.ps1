# One-command release: rebuild the Windows release GDExtension, export the
# game with Godot, check that the exported build starts cleanly, then push it
# to itch.io via butler (only uploads what changed, generates patches for the
# itch.io app automatically). Mirrors aevoria-simulator's deploy_to_itch.ps1.
#
# The version is 1.0.<N>, where N is the build number itch.io gives the push.
# The exe carries it in its Windows file properties, baked in at export, so
# the script stamps the number this build WILL get (the live build's plus
# one) before exporting, and checks after the push that itch.io agreed.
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
#                                                          (leaves the version alone)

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

# Stamps "1.0.<N>" everywhere in the repo that quotes the version -- see
# sync_version.ps1 at the repo root for the exact file list.
function Sync-RepoVersion([int]$Number) {
    powershell -File (Join-Path $RepoRoot "sync_version.ps1") -BuildNumber $Number
    if ($LASTEXITCODE -ne 0) { throw "sync_version.ps1 failed with exit code $LASTEXITCODE" }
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

# ---- Stamp the number this build will get -----------------------------------
# Godot bakes the version into the exe's file properties at export, from
# export_presets.cfg, so it has to be there BEFORE the export -- syncing it
# after the push left every exe saying it was the build before it. itch.io
# numbers a channel's builds in order, so this one will be the live build's
# number plus one; the publish step checks that.
$stampedAhead = $false
# If anything fails before itch.io has the build, set the repo back to the
# number of whatever build is live, so it never claims one that isn't up.
trap {
    if ($script:stampedAhead) {
        $script:stampedAhead = $false
        $live = Get-LiveBuildId
        $number = if ($live) { [int]$live.version } else { $liveNumber }
        Write-Host "Not published -- setting the repo version back to the live build's, 1.0.$number."
        Sync-RepoVersion $number
    }
    break
}
if (-not $ExportOnly) {
    $liveBuild = Get-LiveBuildId
    if (-not $liveBuild) { throw "butler status shows no live windows build to number this one after." }
    $liveNumber = [int]$liveBuild.version
    $nextNumber = $liveNumber + 1
    Write-Host "The live build is 1.0.$liveNumber; stamping this one 1.0.$nextNumber..."
    $stampedAhead = $true
    Sync-RepoVersion $nextNumber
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
# Read again just before the push: if another build went up while this one
# was building, its stamp is wrong. This is also what the post-push poll
# below compares against -- `butler status` right after a push can still
# return the PREVIOUS build for a few seconds while itch.io finishes
# processing the new one ("Build is now processing, should be up in a bit"
# is not a formality).
$beforeBuild = Get-LiveBuildId
if (-not $beforeBuild -or $beforeBuild.id -ne $liveBuild.id) {
    throw "The live build changed (or butler status failed) while this one was building, so its stamp, 1.0.$nextNumber, may be wrong. Run the deploy again."
}

Write-Host "Pushing to itch.io ($ItchTarget)..."
& $ButlerExe push $BuildDir $ItchTarget
if ($LASTEXITCODE -ne 0) { throw "butler push failed with exit code $LASTEXITCODE" }
$stampedAhead = $false # itch.io has the build, so the stamp stays from here on

# Read back the number itch.io gave the build (the same number shown on the
# public itch.io page) rather than trusting the stamp, since butler is the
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
    throw "Timed out waiting for the new build to appear in butler status. The repo and exe are stamped 1.0.$nextNumber, the number it should get; once 'butler status $ItchGame' shows the build, if its number differs, run sync_version.ps1 -BuildNumber <that number>."
}
if ($build.state -ne "completed") {
    Write-Host "Warning: new build $($build.id) is still in state '$($build.state)', not 'completed' -- proceeding anyway since the version number itself won't change further."
}
$buildNumber = [int]$build.version
if ($buildNumber -eq $nextNumber) {
    Write-Host "Done. Live version: 1.0.$buildNumber, the version the exe carries -- check status with: $ButlerExe status $ItchGame"
} else {
    Write-Host "Warning: itch.io gave this build #$buildNumber, not #$nextNumber, so its exe says 1.0.$nextNumber. Syncing the repo to 1.0.$buildNumber; the next deploy will match again."
    Sync-RepoVersion $buildNumber
    Write-Host "Done. Live version: 1.0.$buildNumber -- check status with: $ButlerExe status $ItchGame"
}
