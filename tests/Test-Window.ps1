# Opens the window in every language and theme, saves a picture of each page, and fails on any error.
param([string]$Out, [string]$Scan = 'C')   # C: a real disk scan. Give a folder to scan only that.
$top = Split-Path $PSScriptRoot; if (-not $Out) { $Out = "$top\obj\window" }
[void](New-Item -ItemType Directory -Force $Out); $failed = 0
foreach ($lang in (Get-ChildItem "$top\src\lang\*.json").BaseName) {
    foreach ($theme in 'light', 'dark') {
        $name = "$lang-$theme"; $dir = "$top\obj\run-$name"; [void](New-Item -ItemType Directory -Force $dir)
        Copy-Item "$top\dist\PC-Cleaner-Setup.exe" "$dir\run.exe" -Force
        $env:PCC_LANG = $lang; $env:PCC_THEME = $theme
        $p = Start-Process "$dir\run.exe" -ArgumentList "-Snapshot `"$Out\$name-`" `"$Scan`"" -PassThru
        if (-not $p.WaitForExit(120000)) { $p.Kill(); "  FAIL  $name did not finish"; $failed++; continue }
        $errors = @(Get-Content "$Out\$name-.errors" -ErrorAction SilentlyContinue | Where-Object { $_ }); $pictures = @(Get-ChildItem "$Out\$name-*.png").Count
        if ($errors.Count -or $pictures -ne 5) { "  FAIL  $name, pictures: $pictures"; $errors; $failed++ } else { "  ok    $name" }
    }
}
Get-Content "$Out\en-light-.log" -ErrorAction SilentlyContinue
exit $failed
