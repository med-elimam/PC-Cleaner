# Builds the Microsoft Store package. Needs the Windows SDK (makeappx and makepri). Microsoft signs it after review.
param(
    [string]$Version = '1.0.6', [string]$Title = 'PC Cleaner by Mohamed Elimam',
    [string]$Name = 'Test.PCCleaner', [string]$Publisher = 'CN=PC Cleaner Test', [string]$Author = 'Mohamed Elimam'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$top = Split-Path (Split-Path $PSScriptRoot); $pkg = "$top\obj\store"; # A test package can never be mistaken for the one that goes to the Store.
$out = "$top\dist\" + $(if ($Name -like 'Test.*') { 'TEST-ONLY.msix' } else { 'PC-Cleaner-Store.msix' })
[void](New-Item -ItemType Directory -Force "$pkg\Assets", "$pkg\lang")
& "$top\build.ps1" -Version $Version -Out "$pkg\PC Cleaner.exe"; Copy-Item "$pkg\PC Cleaner.exe" "$pkg\PC Cleaner Watch.exe" -Force
Copy-Item "$top\src\App.ps1", "$top\src\Engine.ps1", "$top\src\MainWindow.xaml" $pkg -Force; Copy-Item "$top\src\lang\*.json" "$pkg\lang" -Force

$xml = [IO.File]::ReadAllText("$PSScriptRoot\AppxManifest.xml")
foreach ($v in @{ NAME=$Name; PUBLISHER=$Publisher; VERSION=$Version; TITLE=$Title; AUTHOR=$Author }.GetEnumerator()) { $xml = $xml.Replace("{$($v.Key)}", [Security.SecurityElement]::Escape($v.Value)) }
[IO.File]::WriteAllText("$pkg\AppxManifest.xml", $xml)

# The icon in every size the Store and the Start menu ask for.
$icon = [Drawing.Image]::FromFile("$top\assets\icon.png")
function New-Logo([string]$File, [int]$W, [int]$H, [double]$Part) {
    $b = New-Object Drawing.Bitmap $W, $H; $g = [Drawing.Graphics]::FromImage($b); $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $n = [math]::Min($W, $H) * $Part; $g.DrawImage($icon, [single](($W - $n) / 2), [single](($H - $n) / 2), [single]$n, [single]$n)
    $b.Save("$pkg\Assets\$File.png", 'Png'); $g.Dispose(); $b.Dispose()
}
foreach ($s in 100, 200) {
    $k = $s / 100
    New-Logo "StoreLogo.scale-$s" (50*$k) (50*$k) 1; New-Logo "Square44x44Logo.scale-$s" (44*$k) (44*$k) 1; New-Logo "Square71x71Logo.scale-$s" (71*$k) (71*$k) 0.6
    New-Logo "Square150x150Logo.scale-$s" (150*$k) (150*$k) 0.5; New-Logo "Square310x310Logo.scale-$s" (310*$k) (310*$k) 0.5; New-Logo "Wide310x150Logo.scale-$s" (310*$k) (150*$k) 0.5
}
foreach ($n in 16, 24, 32, 48, 256) { New-Logo "Square44x44Logo.targetsize-${n}_altform-unplated" $n $n 1; New-Logo "Square44x44Logo.targetsize-$n" $n $n 1 }
$icon.Dispose()

$sdk = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\makeappx.exe" | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $sdk) { throw 'The Windows SDK is not installed.' }
& "$($sdk.DirectoryName)\makepri.exe" createconfig /cf "$top\obj\priconfig.xml" /dq en-US /o | Out-Null; if ($LASTEXITCODE) { throw 'makepri config' }
& "$($sdk.DirectoryName)\makepri.exe" new /pr $pkg /cf "$top\obj\priconfig.xml" /mn "$pkg\AppxManifest.xml" /of "$pkg\resources.pri" /o | Out-Null; if ($LASTEXITCODE) { throw 'makepri' }
& $sdk.FullName pack /d $pkg /p $out /o | Select-Object -Last 2; if ($LASTEXITCODE) { throw 'makeappx' }
Get-Item $out | Select-Object Name, Length
