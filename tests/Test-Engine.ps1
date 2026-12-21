# Checks what the engine would choose, using sample folders under obj\. Deletes nothing and closes nothing.
$ErrorActionPreference = 'Stop'
$top = Split-Path $PSScriptRoot; $src = "$top\src"; $script:failed = 0
function Check([string]$Name, $Ok) { if ($Ok) { "  ok    $Name" } else { $script:failed++; "  FAIL  $Name" } }
$work = "$top\obj\sample"; $homeDir = "$work\home"; $tmp = "$work\tmp"; [void](New-Item -ItemType Directory -Force $homeDir, $tmp)
function New-Sample([string]$Path, [int]$Days) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path)); [IO.File]::WriteAllText($Path, '0123456789')
    $t = (Get-Date).AddDays(-$Days); [IO.File]::SetCreationTime($Path, $t); [IO.File]::SetLastWriteTime($Path, $t)
}
. "$src\Engine.ps1" -HomeDir $homeDir -TempDir $tmp

'Language files'
$en = Read-Lang 'en'; $code = (Get-ChildItem $src -File | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
function Get-Slots([string]$s) { (@([regex]::Matches($s, '\{\d') | ForEach-Object Value) | Sort-Object) -join ',' }
foreach ($f in Get-ChildItem "$src\lang\*.json") {
    $x = Read-Lang $f.BaseName
    Check "$($f.Name): same keys as English" (-not (Compare-Object @($en.Keys) @($x.Keys)))
    $bad = @($en.Keys | Where-Object { (Get-Slots $en[$_]) -ne (Get-Slots $x[$_]) })
    Check "$($f.Name): same placeholders as English $($bad -join ' ')" (-not $bad.Count)
}
$used = @([regex]::Matches($code, "\bT ['""]([a-z]+(?:\.[a-z]+)*)['""]|\[\[([a-z]+(?:\.[a-z]+)*)\]\]") | ForEach-Object { $_.Groups[1].Value + $_.Groups[2].Value } | Sort-Object -Unique)
$missing = @($used | Where-Object { $_ -ne 'key' -and -not $en.ContainsKey($_) }); Check "every text used exists $($missing -join ' ')" (-not $missing.Count)
$missing = @($script:Rules | Where-Object { -not $en.ContainsKey("rule.$($_.Id)") -or -not $en.ContainsKey("rule.$($_.Id).desc") }); Check 'every cleaning rule has text' (-not $missing.Count)

'Protected places'
foreach ($p in 'C:\Windows\notepad.exe', "$homeDir\AppData\Local\x", "$homeDir\Documents", "$homeDir\.ssh\id", "$homeDir\..\other\x") { Check "stays protected: $($p.Replace($work, '...'))" (-not (Test-Movable $p)) }
Check 'a file in Documents may be moved to the bin' (Test-Movable "$homeDir\Documents\a.txt")
Check 'Windows itself cannot be closed' (-not (Get-Process -Name svchost, winlogon, csrss, explorer -ErrorAction SilentlyContinue | Where-Object { Test-Closable $_ }))
Check 'the program cannot close itself' (-not (Test-Closable (Get-Process -Id $PID)))

'Only what this computer has'
Check 'rules for missing software are hidden' (-not ('editors', 'codex', 'models', 'avd' | Where-Object { Test-RulePresent $_ }))
Check 'general rules are shown' ((Test-RulePresent 'temp') -and (Test-RulePresent 'browser'))
New-Sample "$homeDir\AppData\Local\npm-cache\_cacache\f" 1; Check 'a rule appears when its software exists' (Test-RulePresent 'dev')

'What each rule selects'
New-Sample "$tmp\old.txt" 30; New-Sample "$tmp\new.txt" 1; New-Sample "$tmp\sub\old.log" 30
$got = @(Get-RulePaths 'temp' | Sort-Object); Check 'temporary files: old ones only' (($got -join '|') -eq "$tmp\old.txt|$tmp\sub\old.log")
Check 'their size is measured' ((Invoke-ScanItem 'temp').Bytes -eq 20)
$local = "$homeDir\AppData\Local"; $want = @()
foreach ($b in @('chrome', 'Google\Chrome\User Data\Default', 'Cache', 'Login Data'), @('vivaldi', 'Vivaldi\User Data\Default', 'Cache', 'Login Data'), @('firefox', 'Mozilla\Firefox\Profiles\a.default', 'cache2', 'logins.json')) {
    New-Sample "$local\$($b[1])\$($b[2])\f" 1; New-Sample "$local\$($b[1])\$($b[3])" 1
    if (-not (Test-Running $b[0])) { $want += "$local\$($b[1])\$($b[2])" }
}
Check 'browsers: cache only, never passwords' (-not (Compare-Object $want @(Get-RulePaths 'browser')))
$codeDir = "$homeDir\code"
New-Sample "$codeDir\old\package.json" 90; New-Sample "$codeDir\old\index.js" 90; New-Sample "$codeDir\old\node_modules\m\i.js" 90
New-Sample "$codeDir\live\package.json" 2; New-Sample "$codeDir\live\node_modules\m\i.js" 90; New-Sample "$codeDir\plain\bin\tool.exe" 90
Check 'projects: packages of the inactive project only' ((@(Get-RulePaths 'projects') -join '|') -eq "$codeDir\old\node_modules")

if ($script:failed) { "`n$script:failed failed" } else { "`nAll passed" }
exit $script:failed
