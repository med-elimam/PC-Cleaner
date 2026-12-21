# Draws the icon and builds the single-file program. Needs nothing beyond Windows itself.
#   -Level highestAvailable  administrators are asked for permission once, at start (default)
#   -Level asInvoker         no permission prompt, handy while developing
param([string]$Version = '1.0.0', [string]$Out, [string]$Level = 'highestAvailable')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$src = Join-Path $PSScriptRoot 'src'
$d = Join-Path $PSScriptRoot 'obj'; $bin = Join-Path $PSScriptRoot 'dist'
[void](New-Item -ItemType Directory -Force $d, $bin)

function New-IconPng([int]$n) {
    $b = New-Object Drawing.Bitmap $n, $n; $g = [Drawing.Graphics]::FromImage($b); $g.SmoothingMode = 'AntiAlias'; $k = $n / 256.0
    $r = 56 * $k; $p = New-Object Drawing.Drawing2D.GraphicsPath; $m = $n - 1
    $p.AddArc(0, 0, $r*2, $r*2, 180, 90); $p.AddArc($m-$r*2, 0, $r*2, $r*2, 270, 90); $p.AddArc($m-$r*2, $m-$r*2, $r*2, $r*2, 0, 90); $p.AddArc(0, $m-$r*2, $r*2, $r*2, 90, 90); $p.CloseFigure()
    $g.FillPath((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(37,99,235))), $p)
    # a gauge that is mostly free, with a tick inside
    $back = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(110,255,255,255)), (24*$k); $g.DrawEllipse($back, 48*$k, 48*$k, 160*$k, 160*$k)
    $pen = New-Object Drawing.Pen ([Drawing.Color]::White), (24*$k); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
    $g.DrawArc($pen, 48*$k, 48*$k, 160*$k, 160*$k, -90, 250)
    $g.DrawLines($pen, [Drawing.PointF[]]@((New-Object Drawing.PointF (96*$k), (130*$k)), (New-Object Drawing.PointF (120*$k), (154*$k)), (New-Object Drawing.PointF (164*$k), (106*$k))))
    $s = New-Object IO.MemoryStream; $b.Save($s, 'Png'); $g.Dispose(); $b.Dispose(); ,$s.ToArray()
}
$sizes = 16, 24, 32, 48, 64, 128, 256; $png = @($sizes | ForEach-Object { ,(New-IconPng $_) })
$w = New-Object IO.BinaryWriter ([IO.File]::Create("$d\icon.ico")); $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count); $at = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) { $z = [byte]($sizes[$i] % 256); $w.Write($z); $w.Write($z); $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$png[$i].Length); $w.Write([uint32]$at); $at += $png[$i].Length }
foreach ($x in $png) { $w.Write([byte[]]$x) }; $w.Close(); [IO.File]::WriteAllBytes("$PSScriptRoot\assets\icon.png", $png[-1])

@'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3"><security><requestedPrivileges><requestedExecutionLevel level="LEVEL" uiAccess="false"/></requestedPrivileges></security></trustInfo>
  <application xmlns="urn:schemas-microsoft-com:asm.v3"><windowsSettings><dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true</dpiAware></windowsSettings></application>
</assembly>
'@.Replace('LEVEL', $Level) | Set-Content "$d\app.manifest" -Encoding UTF8

"using System.Reflection; [assembly: AssemblyTitle(`"PC Cleaner`")] [assembly: AssemblyProduct(`"PC Cleaner`")] [assembly: AssemblyCompany(`"Mohamed Elimam`")] [assembly: AssemblyCopyright(`"MIT License`")] [assembly: AssemblyVersion(`"$Version.0`")]" |
    Set-Content "$d\Info.cs" -Encoding UTF8

if (-not $Out) { $Out = Join-Path $bin 'PC-Cleaner-Setup.exe' }
$parts = @('App.ps1', 'Engine.ps1', 'MainWindow.xaml' | ForEach-Object { "/res:$src\$_,$_" }) + @(Get-ChildItem "$src\lang\*.json" | ForEach-Object { "/res:$($_.FullName),lang/$($_.Name)" })
$sma = [PSObject].Assembly.Location
& "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 "/out:$Out" "/win32icon:$d\icon.ico" "/win32manifest:$d\app.manifest" `
    "/r:$sma" /r:System.Core.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:Microsoft.CSharp.dll $parts "$src\Launcher.cs" "$src\Scan.cs" "$src\Mft.cs" "$d\Info.cs"
if ($LASTEXITCODE) { throw 'build failed' }
Get-Item $Out | Select-Object Name, Length, @{ n='SHA256'; e={ (Get-FileHash $_.FullName).Hash } }
