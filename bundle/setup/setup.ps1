# Free Envy: optional conveniences for the unpacked folder. The player works without this script.
#
#   Setup.cmd                      asks two questions: shortcuts, "Open with"
#   setup.ps1 -Shortcuts           shortcuts on the desktop and in the Start menu, no questions
#   setup.ps1 -Associate           adds Free Envy to "Open with" for music and video (current user only)
#   setup.ps1 -Uninstall           removes exactly what this script made
#   setup.ps1 -DryRun ...          prints what would be done and writes nothing
#   -ShortcutDir <folder>          put the shortcut there instead of the desktop and the Start menu
#
# No administrator rights. Registry writes go to HKCU\Software\Classes only. Windows defaults are
# not taken over: the script adds an entry to "Open with", the choice stays with the user.
param(
    [switch]$Shortcuts,
    [switch]$Associate,
    [switch]$Uninstall,
    [switch]$DryRun,
    [string]$ShortcutDir = ''
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Exe = Join-Path $Root 'mpv.exe'
$Icon = Join-Path $Root 'installer\mpv-icon.ico'
$Record = Join-Path $PSScriptRoot 'installed.json'
$ProgId = 'FreeEnvy.Media'
$Classes = 'HKCU:\Software\Classes'
$Ext = @('mp3','flac','wav','m4a','aac','ogg','opus','wma','ape','wv','aiff','alac','dsf','mka',
         'mkv','mp4','avi','mov','webm','m4v','ts','m2ts','wmv','flv','mpg','mpeg')
$RU = (Get-UICulture).Name -like 'ru*'
function T([string]$ru, [string]$en) { if ($RU) { $ru } else { $en } }
function Say([string]$s) { Write-Output $s }

if (-not (Test-Path $Exe)) { Say (T "Не найден mpv.exe рядом со скриптом: $Exe" "mpv.exe not found next to the script: $Exe"); exit 1 }

function Get-Record {
    if (Test-Path $Record) { return (Get-Content $Record -Raw -Encoding UTF8 | ConvertFrom-Json) }
    return [pscustomobject]@{ shortcuts = @(); associated = $false }
}
function Save-Record($r) {
    if ($DryRun) { return }
    $r | ConvertTo-Json | Out-File -FilePath $Record -Encoding utf8
}

function Get-ShortcutTargets {
    if ($ShortcutDir -ne '') { return @((Join-Path $ShortcutDir 'Free Envy.lnk')) }
    return @((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Free Envy.lnk'),
             (Join-Path ([Environment]::GetFolderPath('Programs')) 'Free Envy.lnk'))
}

function Add-Shortcuts {
    $r = Get-Record
    $made = @($r.shortcuts)
    foreach ($lnk in Get-ShortcutTargets) {
        if ($DryRun) { Say ("WOULD create shortcut: " + $lnk); continue }
        $dir = Split-Path -Parent $lnk
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $ws = New-Object -ComObject WScript.Shell
        $s = $ws.CreateShortcut($lnk)
        $s.TargetPath = $Exe
        $s.WorkingDirectory = $Root
        if (Test-Path $Icon) { $s.IconLocation = $Icon }
        $s.Description = 'Free Envy'
        $s.Save()
        if ($made -notcontains $lnk) { $made += $lnk }
        Say ((T "Ярлык: " "Shortcut: ") + $lnk)
    }
    $r.shortcuts = $made
    Save-Record $r
}

function Add-Association {
    $cmd = '"' + $Exe + '" "%1"'
    if ($DryRun) {
        Say ("WOULD write: $Classes\$ProgId (open command: $cmd)")
        Say ("WOULD add $ProgId to OpenWithProgids of " + $Ext.Count + " extensions: ." + ($Ext -join ' .'))
        return
    }
    New-Item -Force -Path "$Classes\$ProgId\shell\open\command" | Out-Null
    Set-ItemProperty -Path "$Classes\$ProgId" -Name '(Default)' -Value 'Free Envy'
    Set-ItemProperty -Path "$Classes\$ProgId\shell\open\command" -Name '(Default)' -Value $cmd
    if (Test-Path $Icon) {
        New-Item -Force -Path "$Classes\$ProgId\DefaultIcon" | Out-Null
        Set-ItemProperty -Path "$Classes\$ProgId\DefaultIcon" -Name '(Default)' -Value $Icon
    }
    foreach ($e in $Ext) {
        $k = "$Classes\.$e\OpenWithProgids"
        if (-not (Test-Path $k)) { New-Item -Force -Path $k | Out-Null }
        New-ItemProperty -Path $k -Name $ProgId -PropertyType String -Value '' -Force | Out-Null
    }
    $r = Get-Record
    $r.associated = $true
    Save-Record $r
    Say (T "Free Envy добавлен в «Открыть с помощью» для музыки и видео. Умолчания Windows не тронуты." `
           "Free Envy is now in 'Open with' for music and video. Windows defaults are untouched.")
}

function Remove-All {
    $r = Get-Record
    $targets = @($r.shortcuts)
    if ($ShortcutDir -ne '') { $targets = @(Get-ShortcutTargets) }
    foreach ($lnk in $targets) {
        if (Test-Path $lnk) {
            if ($DryRun) { Say ("WOULD remove shortcut: " + $lnk) }
            else { Remove-Item -LiteralPath $lnk -Force; Say ((T "Ярлык убран: " "Shortcut removed: ") + $lnk) }
        }
    }
    if ($r.associated) {
        if ($DryRun) { Say ("WOULD remove: $Classes\$ProgId and its OpenWithProgids entries") }
        else {
            foreach ($e in $Ext) {
                $k = "$Classes\.$e\OpenWithProgids"
                if (Test-Path $k) { Remove-ItemProperty -Path $k -Name $ProgId -ErrorAction SilentlyContinue }
            }
            if (Test-Path "$Classes\$ProgId") { Remove-Item -Path "$Classes\$ProgId" -Recurse -Force }
            Say (T "Запись «Открыть с помощью» убрана." "The 'Open with' entry is removed.")
        }
    }
    if (-not $DryRun -and (Test-Path $Record)) { Remove-Item -LiteralPath $Record -Force }
    Say (T "Готово. Саму папку плеера можно просто удалить." "Done. The player folder itself can simply be deleted.")
}

if ($Uninstall) { Remove-All; exit 0 }

if (-not $Shortcuts -and -not $Associate) {
    # no switches: the two questions of Setup.cmd
    Say 'Free Envy'
    Say (T "Плеер уже готов: mpv.exe в этой папке. Ниже два удобства по желанию." `
           "The player is ready as it is: mpv.exe in this folder. Two optional conveniences follow.")
    $a = Read-Host (T "Сделать ярлык на рабочем столе и в меню Пуск? [Y/n]" "Make a shortcut on the desktop and in the Start menu? [Y/n]")
    if ($a -notmatch '^[nNнН]') { $Shortcuts = $true }
    $b = Read-Host (T "Добавить в «Открыть с помощью» для музыки и видео? [y/N]" "Add to 'Open with' for music and video? [y/N]")
    if ($b -match '^[yYдД]') { $Associate = $true }
}
if ($Shortcuts) { Add-Shortcuts }
if ($Associate) { Add-Association }
if ($DryRun) { Say 'DRY RUN: nothing was written' }
exit 0
