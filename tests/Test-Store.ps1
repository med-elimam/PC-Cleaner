# Installs the Store package with a throwaway certificate and uses it. Runs only on the build server.
if (-not $env:GITHUB_ACTIONS) { throw 'This test runs only on GitHub Actions.' }
$ErrorActionPreference = 'Stop'
$top = Split-Path $PSScriptRoot; $script:failed = 0; $pictures = "$top\obj\store-window"; [void](New-Item -ItemType Directory -Force $pictures)
function Check([string]$Name, $Ok) { if ($Ok) { "  ok    $Name" } else { $script:failed++; "  FAIL  $Name" } }
. "$top\src\Engine.ps1"; $en = $script:Text.Clone(); $ar = Read-Lang 'ar'

'Install'
$cert = New-SelfSignedCertificate -Type Custom -Subject 'CN=PC Cleaner Test' -KeyUsage DigitalSignature -FriendlyName test -CertStoreLocation Cert:\CurrentUser\My -TextExtension '2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}'
[void](Export-Certificate -Cert $cert -FilePath "$top\obj\test.cer"); [void](Import-Certificate -FilePath "$top\obj\test.cer" -CertStoreLocation Cert:\LocalMachine\TrustedPeople)
Copy-Item "$top\dist\TEST-ONLY.msix" "$top\obj\test.msix" -Force
$tool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\signtool.exe" | Select-Object -Last 1
& $tool.FullName sign /fd SHA256 /sha1 $cert.Thumbprint "$top\obj\test.msix" | Out-Null; Check 'test signature' ($LASTEXITCODE -eq 0)
Add-AppxPackage "$top\obj\test.msix"; $p = Get-AppxPackage Test.PCCleaner; Check "installed: $($p.PackageFullName)" $p

'Window'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
$auto = [Windows.Automation.AutomationElement]
function Find-Named([string]$Name, [int]$Seconds = 40, $From = $auto::RootElement) {
    $by = New-Object Windows.Automation.PropertyCondition $auto::NameProperty, $Name
    for ($n = 0; $n -lt $Seconds; $n++) { $e = $From.FindFirst('Descendants', $by); if ($e) { return $e }; Start-Sleep 1 }
}
function Save-Screen([string]$Name) {
    $s = [Windows.Forms.SystemInformation]::VirtualScreen; $b = New-Object Drawing.Bitmap $s.Width, $s.Height; $g = [Drawing.Graphics]::FromImage($b)
    $g.CopyFromScreen($s.Location, [Drawing.Point]::Empty, $s.Size); $b.Save("$pictures\$Name.png"); $g.Dispose(); $b.Dispose()
}
# A click on the screen, as a person would do it.
Add-Type -Namespace Test -Name Mouse -MemberDefinition '[DllImport("user32")] public static extern bool SetCursorPos(int x, int y); [DllImport("user32")] public static extern void mouse_event(int f, int x, int y, int d, int e);'
function Invoke-Button($e) { $r = $e.Current.BoundingRectangle; [void][Test.Mouse]::SetCursorPos($r.X + $r.Width / 2, $r.Y + $r.Height / 2); Start-Sleep -Milliseconds 300; [Test.Mouse]::mouse_event(2, 0, 0, 0, 0); [Test.Mouse]::mouse_event(4, 0, 0, 0, 0); Start-Sleep 1 }
$old = "$env:TEMP\pc-cleaner-store-test.txt"; [IO.File]::WriteAllBytes($old, (New-Object byte[] 5MB))
[IO.File]::SetCreationTime($old, (Get-Date).AddDays(-30)); [IO.File]::SetLastWriteTime($old, (Get-Date).AddDays(-30))
# Also a file and a whole folder in AppData, which the package may touch only if Windows lets it reach the real ones.
$dump = "$env:LOCALAPPDATA\CrashDumps\pcc-test.dmp"; $npm = "$env:LOCALAPPDATA\npm-cache\_cacache\pcc-test"; foreach ($f in $dump, "$npm\a.bin") { [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($f)); [IO.File]::WriteAllBytes($f, (New-Object byte[] 5MB)) }
Start-Process explorer.exe "shell:AppsFolder\$($p.PackageFamilyName)!App"
$go = Find-Named $en['clean.go']; Check 'opens in English' $go
for ($i = 0; $i -lt 40 -and -not $go.Current.IsEnabled; $i++) { Start-Sleep 1 }; Save-Screen 'english'
Check 'items that need an administrator are left out' (-not (Find-Named $en['rule.wintemp'] 1) -and -not (Find-Named $en['rule.hiber'] 1))
Check 'temporary files are listed' (Find-Named $en['rule.temp'] 1)

'Cleaning the real files'
Invoke-Button $go; $yes = Find-Named 'Yes' 10; Save-Screen 'question'; Check 'asks before deleting' $yes; if ($yes) { Invoke-Button $yes }
for ($i = 0; $i -lt 40 -and [IO.File]::Exists($old); $i++) { Start-Sleep 1 }
Check 'an old temporary file is really gone' (-not [IO.File]::Exists($old))
for ($i = 0; $i -lt 40 -and -not $go.Current.IsEnabled; $i++) { Start-Sleep 1 }; Save-Screen 'cleaned'
Check 'a crash report in AppData is really gone' (-not [IO.File]::Exists($dump))
Check 'a cache folder in AppData is really gone' (-not [IO.Directory]::Exists($npm))

'Language and settings'
$box = Find-Named 'Language' 5; $box.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand(); Start-Sleep 1
(Find-Named $ar['lang.name'] 5 $box).GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
Check 'opens again in Arabic' (Find-Named $ar['clean.go']); Start-Sleep 5; Save-Screen 'arabic'

'Weekly check'
$week = Find-Named $ar['weekly'] 20
$tick = { $by = New-Object Windows.Automation.PropertyCondition $auto::ControlTypeProperty, ([Windows.Automation.ControlType]::CheckBox); @($auto::RootElement.FindFirst('Children', (New-Object Windows.Automation.PropertyCondition $auto::NameProperty, 'PC Cleaner')).FindAll('Descendants', $by)) }
$boxes = & $tick; $w = $boxes | Where-Object { $_.Current.Name -eq $ar['weekly'] -or $_.FindFirst('Descendants', (New-Object Windows.Automation.PropertyCondition $auto::NameProperty, $ar['weekly'])) } | Select-Object -First 1
Check 'the weekly box is there' $w
if ($w) { Invoke-Button $w; Start-Sleep 4; Save-Screen 'weekly'; Check 'the weekly check can be turned on' ("$($w.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Current.ToggleState)" -eq 'On') }

'Startup list'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; if (-not (Test-Path $run)) { [void](New-Item $run -Force) }; Set-ItemProperty $run 'pcc-test' 'notepad.exe'
Invoke-Button (Find-Named $ar['tab.startup'] 5); $c = Find-Named 'pcc-test' 15; Start-Sleep 1
$c = (& $tick) | Where-Object { $_.Current.Name -eq 'pcc-test' } | Select-Object -First 1; Check 'the test program is listed' $c
Save-Screen 'startup'; $save = Find-Named $ar['startup.save'] 1   # a hidden button is still found, but it is off the screen
Check 'it is shown for reading only' ($c -and -not $c.Current.IsEnabled -and (-not $save -or $save.Current.IsOffscreen))
function Test-Settings([string]$Button) {
    Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 1; Invoke-Button (Find-Named $Button 5)
    for ($n = 0; $n -lt 20; $n++) { if (Get-Process SystemSettings -ErrorAction SilentlyContinue) { Start-Sleep 3; return $true }; Start-Sleep 1 }
}
Check 'its button opens Windows settings' (Test-Settings $ar['windows.startup']); Save-Screen 'settings-startup'
Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 1; Invoke-Button (Find-Named $ar['tab.clean'] 5)
Check 'Windows files opens Windows settings' (Test-Settings $ar['windows.files']); Save-Screen 'settings-storage'
Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force

'Speed'
# On the second disk of the build server: small enough to finish. Checks the total and the skipped folder.
$sw = [Diagnostics.Stopwatch]::StartNew(); $a = [PcWalk]::Tree($top, 1); $b = [PcWalk]::Tree($top, 1, "$top\src"); $s = [PcWalk]::Tree("$top\src", 1)
Check ('a skipped folder is left out ({0:N0} files)' -f [PcWalk]::Count) ($a.Size - $b.Size -eq $s.Size -and $s.Size -gt 0)

'Remove'
Get-Process 'PC Cleaner' -ErrorAction SilentlyContinue | ForEach-Object { [void]$_.CloseMainWindow() }; Start-Sleep 3
Remove-AppxPackage $p.PackageFullName; Check 'removed' (-not (Get-AppxPackage Test.PCCleaner))
Check 'nothing is left behind' (-not (Test-Path 'HKCU:\Software\PC Cleaner') -and -not (Test-Path "$env:LOCALAPPDATA\Packages\$($p.PackageFamilyName)\LocalState"))
[Environment]::Exit($script:failed)
