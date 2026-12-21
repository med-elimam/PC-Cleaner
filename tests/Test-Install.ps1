# Installs the built program, uses its administrator parts, and removes it again.
# Changes the computer, so it runs only on the build server.
if (-not $env:GITHUB_ACTIONS) { throw 'This test runs only on GitHub Actions.' }
$ErrorActionPreference = 'Stop'
$top = Split-Path $PSScriptRoot; $script:failed = 0
function Check([string]$Name, $Ok) { if ($Ok) { "  ok    $Name" } else { $script:failed++; "  FAIL  $Name" } }
function Invoke-Exe([string]$File, [string]$Arguments) { $p = Start-Process $File -ArgumentList $Arguments -PassThru; if (-not $p.WaitForExit(60000)) { $p.Kill(); throw "timeout: $Arguments" }; $p.ExitCode }

$dir = "$env:ProgramFiles\PC Cleaner"; $exe = "$dir\PC Cleaner.exe"; $key = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PC Cleaner'
$lnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'PC Cleaner.lnk'; $task = 'PC Cleaner weekly check'

'Install'
# As if a browser had downloaded it. The variable stands in for the user choosing Run.
Set-Content "$top\dist\PC-Cleaner-Setup.exe" -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3"; $env:SEE_MASK_NOZONECHECKS = '1'
Check 'installer ends normally' ((Invoke-Exe "$top\dist\PC-Cleaner-Setup.exe" '/quiet') -eq 0)
Check 'program is in Program Files' (Test-Path $exe)
Check 'the internet mark is not passed on' (-not (Get-Item $exe -Stream Zone.Identifier -ErrorAction SilentlyContinue)); $env:SEE_MASK_NOZONECHECKS = $null
Remove-Item "$top\dist\PC-Cleaner-Setup.exe" -Stream Zone.Identifier
Check 'Start menu shortcut' (Test-Path $lnk)
Check 'listed in Settings > Apps' ((Get-ItemProperty $key).UninstallString -eq "`"$exe`" /uninstall")

'Fast disk scan'
. "$top\src\Engine.ps1"
$said = New-Object System.Collections.ArrayList
$tree = Get-DiskTree 'C' $exe { param($m) [void]$said.Add($m) }
"        $($said -join ' | ')"
$d = New-Object IO.DriveInfo 'C'; $used = $d.TotalSize - $d.TotalFreeSpace
Check 'the disk index was read' ($said.Count -eq 1 -and $said[0] -like 'Fast scan:*')
Check ('its total matches Windows: {0:N1} and {1:N1} GB' -f ($tree.Size / 1GB), ($used / 1GB)) ([math]::Abs($tree.Size - $used) -le 0.1 * $used + 1GB)
$win = $tree.Kids | Where-Object Name -eq 'Windows'; $fonts = [PcWalk]::Tree("$env:SystemRoot\WinSxS", 50MB).Size
Check 'the Windows folder is in the tree' ($win -and $win.IsDir -and $win.Path -eq 'C:\Windows')
Check ('WinSxS found by both ways ({0:N1} GB)' -f ($fonts / 1GB)) ($win.Kids | Where-Object Name -eq 'WinSxS')

'Administrator steps'
Check 'Windows temporary files' ((Invoke-ScanItem 'wintemp').Bytes -ge 0)
$said.Clear(); Invoke-Clean @('wintemp') { param($m) [void]$said.Add($m) }; Check "$said" ("$said" -eq (T 'admin.done'))

'Weekly check'
[void](Set-WeeklyCheck $true $task $exe); $t = Get-ScheduledTask -TaskName $task
Check 'task registered' ($t.Actions[0].Execute -eq $exe -and $t.Actions[0].Arguments -eq '-Watch')
[void](Set-WeeklyCheck $false $task $exe); Check 'task removed' (-not (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue))
[void](Set-WeeklyCheck $true $task $exe)

"Changing the language in the open window"
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$auto = [Windows.Automation.AutomationElement]
function Find-Named($From, [string]$Name, [int]$Seconds = 40) {
    $by = New-Object Windows.Automation.PropertyCondition $auto::NameProperty, $Name
    for ($n = 0; $n -lt $Seconds; $n++) { $e = $From.FindFirst('Descendants', $by); if ($e) { return $e }; Start-Sleep 1 }
}
$ar = Read-Lang 'ar'; [void](Start-Process $exe)
$box = Find-Named $auto::RootElement 'Language'; Check 'the installed program opens in English' ($box -and (Find-Named $auto::RootElement (T 'clean.go') 5))
$box.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand(); Start-Sleep 1
$item = Find-Named $box $ar['lang.name'] 5; $item.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
Check 'it opens again in Arabic' (Find-Named $auto::RootElement $ar['clean.go'])
Check 'still one program, without a new start' (@(Get-Process 'PC Cleaner').Count -eq 1)

'Opening it again and again'
$first = (Get-Process 'PC Cleaner').Id
$again = 1..4 | ForEach-Object { Start-Process $exe -PassThru }; $again | ForEach-Object { [void]$_.WaitForExit(15000) }
Check 'extra starts end by themselves' (-not ($again | Where-Object { -not $_.HasExited }))
Check 'the first window stays' ((Get-Process 'PC Cleaner').Id -eq $first)
Check 'the installer replaces an open copy' ((Invoke-Exe "$top\dist\PC-Cleaner-Setup.exe" '/quiet') -eq 0 -and -not (Get-Process 'PC Cleaner' -ErrorAction SilentlyContinue))
[void](Start-Process $exe); [void](Find-Named $auto::RootElement $ar['clean.go'])

'Uninstall'
Check 'uninstaller ends normally' ((Invoke-Exe $exe '/uninstall /quiet') -eq 0)
for ($i = 0; $i -lt 20 -and (Test-Path $dir); $i++) { Start-Sleep 1 }
Check 'folder removed' (-not (Test-Path $dir))
Check 'shortcut removed' (-not (Test-Path $lnk))
Check 'no longer listed' (-not (Test-Path $key))
Check 'weekly task removed' (-not (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue))
exit $script:failed
