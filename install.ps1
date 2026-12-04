# Free Envy: put the preset into an mpv you already have.
#
#   powershell -ExecutionPolicy Bypass -File install.ps1 -Target "D:\Apps\mpv"
#   ... -Preset full        the whole portable_config of this repository (RTX 5090 / 8K, neural graphs)
#   ... -Preset light       (default) the universal config of the light package: any PC, no neural stack
#   ... -Restore            put back the portable_config that was there before the last install
#   ... -DryRun             print what would be done and write nothing
#
# Before anything is written, the existing portable_config is copied to
# portable_config.backup-<date-time> next to it. Nothing outside -Target is touched.
param(
    [string]$Target = '',
    [ValidateSet('light', 'full')][string]$Preset = 'light',
    [switch]$Restore,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$Repo = $PSScriptRoot
$RU = (Get-UICulture).Name -like 'ru*'
function T([string]$ru, [string]$en) { if ($RU) { $ru } else { $en } }
function Say([string]$s) { Write-Output $s }

if ($Target -eq '') { $Target = Read-Host (T "Папка, где лежит mpv.exe" "The folder with mpv.exe") }
$Target = $Target.Trim('"')
if (-not (Test-Path (Join-Path $Target 'mpv.exe'))) {
    Say ((T "В этой папке нет mpv.exe: " "No mpv.exe in this folder: ") + $Target)
    exit 1
}
$Cfg = Join-Path $Target 'portable_config'

if ($Restore) {
    $last = Get-ChildItem -LiteralPath $Target -Directory -Filter 'portable_config.backup-*' | Sort-Object Name | Select-Object -Last 1
    if (-not $last) { Say (T "Копий для отката нет." "There is no backup to restore."); exit 1 }
    if ($DryRun) { Say ("WOULD restore " + $last.FullName + " -> " + $Cfg); exit 0 }
    if (Test-Path $Cfg) { Remove-Item -LiteralPath $Cfg -Recurse -Force }
    Copy-Item -LiteralPath $last.FullName -Destination $Cfg -Recurse
    Say ((T "Возвращён прежний конфиг из " "The previous config is back from ") + $last.Name)
    exit 0
}

# what the light preset consists of (the same set the light package ships)
$LightFiles = @(
    'scripts\music.lua', 'scripts\gui.lua', 'scripts\console.lua', 'scripts\smart-modes.lua',
    'scripts\nls.lua', 'scripts\help.lua', 'lib\fe_common.lua',
    'shaders\aero-stage.glsl', 'shaders\nls-scope.glsl', 'shaders\nls-superview.glsl',
    'art\no-cover.png', 'tools\fe_library.py'
)
$LightDirs = @('fonts', 'licenses')
$LightOpts = @{ 'music.conf' = "lang=auto`n"; 'gui.conf' = "lang=auto`npanel=no`n"; 'help.conf' = "lang=auto`n"; 'smart-modes.conf' = "lang=auto`n" }

$stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
if (Test-Path $Cfg) {
    $bak = Join-Path $Target ("portable_config.backup-" + $stamp)
    if ($DryRun) { Say ("WOULD back up " + $Cfg + " -> " + $bak) }
    else {
        Copy-Item -LiteralPath $Cfg -Destination $bak -Recurse
        Say ((T "Копия прежнего конфига: " "Backup of the previous config: ") + $bak)
    }
}

function Put([string]$src, [string]$rel) {
    $dst = Join-Path $Cfg $rel
    if ($DryRun) { Say ("WOULD copy " + $rel); return }
    $dir = Split-Path -Parent $dst
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    Copy-Item -LiteralPath $src -Destination $dst -Force
}

if ($Preset -eq 'full') {
    Get-ChildItem -LiteralPath (Join-Path $Repo 'portable_config') -Recurse -File | ForEach-Object {
        Put $_.FullName $_.FullName.Substring((Join-Path $Repo 'portable_config').Length + 1)
    }
} else {
    foreach ($f in $LightFiles) { Put (Join-Path $Repo ("portable_config\" + $f)) $f }
    foreach ($d in $LightDirs) {
        Get-ChildItem -LiteralPath (Join-Path $Repo ("portable_config\" + $d)) -Recurse -File | ForEach-Object {
            Put $_.FullName ($d + '\' + $_.FullName.Substring((Join-Path $Repo ("portable_config\" + $d)).Length + 1))
        }
    }
    Put (Join-Path $Repo 'bundle\mpv.conf') 'mpv.conf'
    Put (Join-Path $Repo 'bundle\input.conf') 'input.conf'
    foreach ($k in $LightOpts.Keys) {
        if ($DryRun) { Say ("WOULD write script-opts\" + $k); continue }
        $p = Join-Path $Cfg ("script-opts\" + $k)
        $dir = Split-Path -Parent $p
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::WriteAllText($p, $LightOpts[$k], (New-Object Text.UTF8Encoding($false)))
    }
    # the light preset has no neural graphs and no clock lock: what an older copy of the preset left behind would misfire
    foreach ($old in @('scripts\gpu-clock-lock.lua', 'scripts\panel.lua', 'scripts\auto-hdr.lua')) {
        $p = Join-Path $Cfg $old
        if (Test-Path $p) {
            if ($DryRun) { Say ("WOULD remove " + $old + " (kept in the backup)") }
            else { Remove-Item -LiteralPath $p -Force; Say ((T "Убран (остался в копии): " "Removed (kept in the backup): ") + $old) }
        }
    }
}
if ($DryRun) { Say 'DRY RUN: nothing was written'; exit 0 }
Say ((T "Готово. Пресет: " "Done. Preset: ") + $Preset + (T ". Откат: install.ps1 -Target ... -Restore" ". To undo: install.ps1 -Target ... -Restore"))
exit 0
