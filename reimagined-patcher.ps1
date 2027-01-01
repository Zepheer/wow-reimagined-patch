param(
    # Set when this script re-launches itself after updating, so it cannot loop.
    [switch]$NoSelfUpdate
)

# WoW Reimagined client updater. Separate from the current realm's patcher.
# Reads version.txt from GitHub and keeps these current, each checked by SHA-256
# before it is put in place:
#   0. itself
#   1. the game patches listed in the manifest (Data\patch-4.MPQ, patch-5.MPQ)
#   2. the server addons (Interface\AddOns\...)
# It also removes what the copied client brought along and this realm must not
# have: the current realm's patcher, and the addons that need bots.
#
# Exit codes:
#   0  nothing to do       10  something was updated
#   1  setup problem        2  network      3  verification or write failed
#
# An unreachable server or an addon problem never stops the game. Only the game
# patches can return a hard error. Keep this file plain ASCII (PowerShell 5.1).

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # the progress bar makes downloads very slow

$VersionUrl  = 'https://raw.githubusercontent.com/Zepheer/wow-reimagined-patch/main/version.txt'
$ReleaseUrl  = 'https://github.com/Zepheer/wow-reimagined-patch/releases/download'
$FolderName  = 'wow reimagined'
$OldPatcher  = @('WoWPatcher.bat', 'patcher.ps1')
$BotAddons   = @('BotPanel', 'DungeonClear')

$Me        = $MyInvocation.MyCommand.Path
$Root      = Split-Path -Parent $Me
$DataDir   = Join-Path $Root 'Data'
$CacheDir  = Join-Path $Root 'Cache'
$AddOnsDir = Join-Path (Join-Path $Root 'Interface') 'AddOns'
$Marker    = Join-Path $AddOnsDir '.reimagined-addons.sha'
$OldMarker = Join-Path $AddOnsDir '.patcher-addons.sha'

$changed = $false

function Say([string]$m) { Write-Host "  $m" }
function Get-Sha([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() }
function Remove-Quiet([string]$p) {
    if ($p -and (Test-Path -LiteralPath $p)) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue }
}
function New-TempName([string]$prefix) { $prefix + '.' + [guid]::NewGuid().ToString('N') + '.part' }

# Old Windows defaults to TLS 1.0, which GitHub refuses.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

Write-Host ''
Write-Host '  WoW Reimagined: checking for updates...'
Write-Host ''

# --- right folder? Must come before anything is removed or written -------
if ((Split-Path -Leaf $Root) -ne $FolderName) {
    Say "ERROR: this patcher only runs in a folder named '$FolderName'."
    Say "This folder is '$Root'. Nothing was changed."
    exit 1
}
if (-not (Test-Path -LiteralPath $DataDir)) { Say "ERROR: no Data folder here. Is this the WoW folder?"; exit 1 }

# --- remove what the copied client brought along -------------------------
$leftovers = @()
foreach ($f in $OldPatcher) { $leftovers += (Join-Path $Root $f) }
foreach ($a in $BotAddons)  { $leftovers += (Join-Path $AddOnsDir $a) }
$leftovers += $OldMarker
foreach ($p in $leftovers) {
    if (Test-Path -LiteralPath $p) {
        try {
            Remove-Item -LiteralPath $p -Recurse -Force
            Say "Removed $(Split-Path -Leaf $p) (not used on this realm)."
            $changed = $true
        } catch { Say "Could not remove $(Split-Path -Leaf $p). Close WoW and try again." }
    }
}

# --- fetch the manifest --------------------------------------------------
try {
    $raw = (Invoke-WebRequest -Uri $VersionUrl -UseBasicParsing -TimeoutSec 20).Content
} catch {
    Say "Could not reach the update server. Starting the game with your current files."
    Say "($($_.Exception.Message))"
    if ($changed) { exit 10 }
    exit 0
}

$cfg = @{}
foreach ($line in $raw -split "`n") {
    $line = $line.Trim()
    if ($line -eq '' -or $line.StartsWith('#')) { continue }
    $kv = $line -split '=', 2
    if ($kv.Count -eq 2) { $cfg[$kv[0].Trim()] = $kv[1].Trim() }
}
foreach ($k in 'version', 'patches') {
    if (-not $cfg[$k]) { Say "ERROR: version.txt has no '$k' entry."; exit 1 }
}
# Files come from the release that this manifest describes, never from "latest",
# so a manifest and its files cannot be out of step during a publish.
$BaseUrl = "$ReleaseUrl/v$($cfg['version'])"

# --- 0. this script ------------------------------------------------------
if (-not $NoSelfUpdate -and $cfg['patcher_sha256']) {
    $stmp = $null
    try {
        $wantSelf = $cfg['patcher_sha256'].ToLower()
        if ($wantSelf -ne (Get-Sha $Me)) {
            Say "Updating the patcher itself..."
            # Staged beside the script so the swap is a rename and cannot half-happen.
            $stmp = Join-Path $Root (New-TempName 'reimagined-patcher')
            Invoke-WebRequest -Uri "$BaseUrl/reimagined-patcher.ps1" -OutFile $stmp -UseBasicParsing -TimeoutSec 120
            if ((Get-Sha $stmp) -ne $wantSelf) {
                Say "The new patcher did not match its checksum. Keeping the current one."
                Remove-Quiet $stmp
            } else {
                Move-Item -LiteralPath $stmp -Destination $Me -Force
                Say "Patcher updated. Running the new version."
                # The path holds a space, and Start-Process does not add quotes itself.
                $exe  = (Get-Process -Id $PID).Path
                $proc = Start-Process -FilePath $exe -PassThru -Wait -NoNewWindow -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Me`" -NoSelfUpdate"
                $rc = $proc.ExitCode
                if ($rc -eq 0) { $rc = 10 }
                exit $rc
            }
        }
    } catch {
        Say "Could not update the patcher. Continuing with the current one."
        Say "($($_.Exception.Message))"
        Remove-Quiet $stmp
    }
}

# --- 1. the game patches -------------------------------------------------
$patched = $false
foreach ($name in ($cfg['patches'] -split ',')) {
    $name = $name.Trim()
    if ($name -notmatch '^patch-[4-9]\.MPQ$') { Say "ERROR: version.txt names an unexpected file '$name'."; exit 1 }
    $expected = $cfg["sha256_$name"]
    if (-not $expected) { Say "ERROR: version.txt has no checksum for $name."; exit 1 }
    $expected = $expected.ToLower()

    $local = Join-Path $DataDir $name
    if ((Test-Path -LiteralPath $local) -and ((Get-Sha $local) -eq $expected)) {
        Say "$name is up to date."
        continue
    }

    Say "Downloading $name..."
    # Staged inside Data, so the swap is a rename on the same drive.
    $tmp = Join-Path $DataDir (New-TempName $name)
    try {
        Invoke-WebRequest -Uri "$BaseUrl/$name" -OutFile $tmp -UseBasicParsing -TimeoutSec 600
    } catch {
        Say "Download failed: $($_.Exception.Message)"
        Remove-Quiet $tmp
        exit 2
    }
    if ((Get-Sha $tmp) -ne $expected) {
        Say "ERROR: $name did not match its checksum. Your old file was kept."
        Remove-Quiet $tmp
        exit 3
    }
    try {
        Move-Item -LiteralPath $tmp -Destination $local -Force
    } catch {
        Say "ERROR: could not write $name. Close World of Warcraft and try again."
        Remove-Quiet $tmp
        exit 3
    }
    Say "$name updated."
    $changed = $true
    $patched = $true

    # Cleared after each patch, so a failure on the next one cannot skip it.
    # Without this the client keeps showing old item and spell tooltips.
    $wdb = Join-Path $CacheDir 'WDB'
    if (Test-Path -LiteralPath $wdb) {
        try { Remove-Item -LiteralPath $wdb -Recurse -Force; Say "Cleared the client cache." }
        catch { Say "Could not clear Cache\WDB. Close WoW and run this again if tooltips look wrong." }
    }
}
if ($patched -and $cfg['notes']) { Say $cfg['notes'] }

# --- 2. the addons. Everything here warns and carries on -----------------
if ($cfg['addons_sha256']) {
    $atmp = $null; $stage = $null
    try {
        $want = $cfg['addons_sha256'].ToLower()
        $have = ''
        if (Test-Path -LiteralPath $Marker) { $have = "$(Get-Content -LiteralPath $Marker | Select-Object -First 1)".Trim().ToLower() }

        if ($have -eq $want) {
            Say "Your addons are up to date."
        } else {
            Say "Updating server addons..."
            $tempDir = [IO.Path]::GetTempPath()
            $atmp  = Join-Path $tempDir ('reimagined-addons.' + [guid]::NewGuid().ToString('N') + '.zip')
            $stage = Join-Path $tempDir ('reimagined-addons.' + [guid]::NewGuid().ToString('N'))
            Invoke-WebRequest -Uri "$BaseUrl/addons.zip" -OutFile $atmp -UseBasicParsing -TimeoutSec 600

            if ((Get-Sha $atmp) -ne $want) {
                Say "The addon download did not match its checksum. Your addons were not changed."
            } else {
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                [System.IO.Compression.ZipFile]::ExtractToDirectory($atmp, $stage)
                if (-not (Test-Path -LiteralPath $AddOnsDir)) { New-Item -ItemType Directory -Path $AddOnsDir -Force | Out-Null }

                # Only folders that came out of our own archive are replaced.
                $ok = 0; $failed = 0
                foreach ($src in (Get-ChildItem -LiteralPath $stage -Directory)) {
                    $dest = Join-Path $AddOnsDir $src.Name
                    try {
                        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
                        Copy-Item -LiteralPath $src.FullName -Destination $dest -Recurse -Force
                        $ok++
                    } catch {
                        $failed++
                        Say "Could not update addon '$($src.Name)'. Is WoW still running?"
                    }
                }
                if ($ok -gt 0) { $changed = $true }
                # Recorded only when every addon went in, so a failed one is tried again.
                if ($ok -gt 0 -and $failed -eq 0) {
                    Set-Content -LiteralPath $Marker -Value $want -Encoding ASCII
                    Say "Addons updated: $($cfg['addons_list'])"
                }
            }
        }
    } catch {
        Say "Addon update skipped: $($_.Exception.Message)"
    } finally {
        Remove-Quiet $stage
        Remove-Quiet $atmp
    }
}

Write-Host ''
if ($changed) { exit 10 }
exit 0
