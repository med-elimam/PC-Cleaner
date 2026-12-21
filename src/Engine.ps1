# Engine: scanning and cleaning. No UI here.
param([string]$HomeDir = $env:USERPROFILE, [string]$TempDir = $env:TEMP, [string]$Lang = 'en')

if (-not ('PcWalk' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'Scan.cs') -ReferencedAssemblies System.Core }

# Text lives in lang\*.json. English fills any gap in another language.
function Read-Lang([string]$Name) {
    $t = @{}; $f = Join-Path $PSScriptRoot "lang\$Name.json"
    if ($Name -match '^[a-z]{2}(-[A-Za-z]{2,4})?$' -and [IO.File]::Exists($f)) { foreach ($p in ([IO.File]::ReadAllText($f) | ConvertFrom-Json).PSObject.Properties) { $t[$p.Name] = [string]$p.Value } }
    $t
}
$script:Text = Read-Lang 'en'
if ($Lang -ne 'en') { $x = Read-Lang $Lang; foreach ($k in $x.Keys) { $script:Text[$k] = $x[$k] } }
function T([string]$Key) { $s = $script:Text[$Key]; if ($null -eq $s) { $Key } elseif ($args.Count) { $s -f $args } else { $s } }

$script:H = $HomeDir.TrimEnd('\')
$script:TempDir = (Get-Item -LiteralPath $TempDir).FullName.TrimEnd('\')
$script:Local = "$script:H\AppData\Local"
$script:Roaming = "$script:H\AppData\Roaming"
$script:DockerDisk = "$script:Local\Docker\wsl\disk\docker_data.vhdx"

# Every cleaning rule lives here. On = ticked by default. To cover a new program, add a line here, a case in Get-RulePaths, and its text in lang\*.json.
$script:Rules = @(
    @{ Id='ram';      On=$true }
    @{ Id='temp';     On=$true }
    @{ Id='wintemp';  On=$true }
    @{ Id='browser';  On=$true }
    @{ Id='apps';     On=$true }
    @{ Id='editors';  On=$true }
    @{ Id='dev';      On=$true }
    @{ Id='codex';    On=$true }
    @{ Id='dumps';    On=$true }
    @{ Id='projects'; On=$false }
    @{ Id='models';   On=$false }
    @{ Id='avd';      On=$false }
    @{ Id='hiber';    On=$false }
    @{ Id='recycle';  On=$false }
)

# The Microsoft Store edition has no administrator steps, so items that need them are left out.
$script:Store = [IO.File]::Exists((Join-Path $PSScriptRoot 'AppxManifest.xml'))
if ($script:Store) { $script:Rules = @($script:Rules | Where-Object { $_.Id -notin 'wintemp', 'hiber' }) }

$script:Downloads = "$script:H\Downloads"
if ($script:H -eq $env:USERPROFILE) {   # the user may have moved Downloads to another place
    $x = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
    if ($x -and [IO.Directory]::Exists([Environment]::ExpandEnvironmentVariables($x))) { $script:Downloads = [Environment]::ExpandEnvironmentVariables($x).TrimEnd('\') }
}

$script:IsAdmin = (New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

function Get-Size([string]$Path) {
    switch ([PcWalk]::Kind($Path)) { 2 { [PcWalk]::Size($Path) } 1 { [PcWalk]::FileSize($Path) } default { 0L } }
}

# Deletes only strictly inside a known root, by exact name. rd does not follow junctions.
function Remove-Safe([string]$Path, [string]$Root) {
    $base = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    $full = $Path.TrimEnd('\')
    if ($full -match '[/"%]' -or $full -match '\\\.{1,2}(\\|$)' -or -not $full.StartsWith($base, 'OrdinalIgnoreCase') -or $full.Length -le $base.Length) { throw "Blocked path: $full" }
    switch ([PcWalk]::Kind($full)) {
        0 { return $true }
        1 { return [PcWalk]::DeleteFile($full) }
        2 { & "$env:SystemRoot\System32\cmd.exe" /d /c rd /s /q "\\?\$full" 2>$null | Out-Null; return ([PcWalk]::Kind($full) -eq 0) }
    }
}
function Test-Running($Names) { [bool](Get-Process -Name $Names -ErrorAction SilentlyContinue) }

# Editors: folders VS Code-style editors marked obsolete, plus abandoned half-installed ones.
function Get-OldExtensions {
    foreach ($json in (Get-ChildItem -Path "$script:H\.*\extensions\extensions.json" -File -Force -ErrorAction SilentlyContinue)) {
        $dir = $json.DirectoryName; $app = (Split-Path (Split-Path $dir) -Leaf).TrimStart('.')
        $proc = if ($app -eq 'vscode') { 'Code' } else { $app }
        if (Test-Running "$proc*") { $script:Skipped += $app; continue }
        $reg = @(); try { $reg = @((Get-Content -LiteralPath $json.FullName -Raw -Encoding UTF8 | ConvertFrom-Json) | ForEach-Object { $_.relativeLocation }) } catch {}
        if (-not $reg.Count) { continue }
        $obs = @(); try { $obs = @((Get-Content -LiteralPath "$dir\.obsolete" -Raw -ErrorAction Stop | ConvertFrom-Json).PSObject.Properties.Name) } catch {}
        [PcWalk]::List($dir) | Where-Object { $_.IsDir -and $_.Name -notin $reg -and ($_.Name -in $obs -or $_.Name -match '^\.[0-9a-f]{8}-[0-9a-f-]{27}$') } | ForEach-Object Path
    }
}
function Get-CodexBuildDirs {
    $root = "$script:H\.codex\visualizations"; $limit = (Get-Date).AddDays(-14)
    foreach ($day in (Get-ChildItem -Path "$root\*\*\*" -Directory -ErrorAction SilentlyContinue)) {
        $date = [datetime]::MinValue
        if ([datetime]::TryParseExact($day.FullName.Substring($root.Length + 1), 'yyyy\\MM\\dd', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$date) -and $date -lt $limit) {
            [PcWalk]::BuildDirs($day.FullName, $limit, $false)
        }
    }
}

# Rules for software this computer does not have are not shown at all.
function Test-RulePresent([string]$Id) {
    $roots = switch ($Id) {
        'editors'  { "$script:H\.*\extensions\extensions.json" }
        'dev'      { "$script:Local\npm-cache","$script:Local\pip\cache","$script:Local\Yarn\Cache","$script:H\.gradle\caches" }
        'codex'    { "$script:H\.codex\visualizations" }
        'models'   { "$script:H\.ollama\models","$script:H\.lmstudio\models","$script:H\.cache\lm-studio\models","$script:H\.cache\huggingface\hub" }
        'avd'      { "$script:H\.android\avd\*" }
        'projects' { return $false }   # shown once the scan finds something
        'hiber'    { return $false }
        default    { return $true }
    }
    [bool](Test-Path -Path $roots | Where-Object { $_ })
}
function Test-DockerPresent { [IO.File]::Exists($script:DockerDisk) -or [bool](Get-Command docker -CommandType Application -ErrorAction SilentlyContinue) }

# What each rule would delete. Same list is used for measuring and for deleting.
function Get-RulePaths([string]$Id) {
    $script:Skipped = @()
    switch ($Id) {
        'temp'    { [PcWalk]::Old($script:TempDir, (Get-Date).AddDays(-7)) | ForEach-Object Path }
        'browser' {
            foreach ($b in @(@('msedge','Microsoft\Edge','Edge'), @('chrome','Google\Chrome','Chrome'), @('brave','BraveSoftware\Brave-Browser','Brave'), @('vivaldi','Vivaldi','Vivaldi'))) {
                $ud = "$script:Local\$($b[1])\User Data"; if (-not [IO.Directory]::Exists($ud)) { continue }
                if (Test-Running $b[0]) { $script:Skipped += $b[2]; continue }
                foreach ($p in [PcWalk]::List($ud)) { if ($p.IsDir) { foreach ($c in 'Cache','Code Cache','GPUCache') { if ([IO.Directory]::Exists("$($p.Path)\$c")) { "$($p.Path)\$c" } } } }
            }
            $ff = @([PcWalk]::List("$script:Local\Mozilla\Firefox\Profiles") | ForEach-Object { "$($_.Path)\cache2" } | Where-Object { [IO.Directory]::Exists($_) })
            if ($ff.Count) { if (Test-Running 'firefox') { $script:Skipped += 'Firefox' } else { $ff } } }
        'apps'    {
            foreach ($a in [PcWalk]::List($script:Roaming)) {
                if (-not $a.IsDir -or $a.Link -or -not [IO.File]::Exists("$($a.Path)\Local State")) { continue }
                $found = @('Cache','Code Cache','GPUCache','CachedData','CachedExtensionVSIXs' | ForEach-Object { "$($a.Path)\$_" } | Where-Object { [IO.Directory]::Exists($_) })
                if (-not $found.Count) { continue }
                if (Test-Running "$($a.Name)*") { $script:Skipped += $a.Name; continue }
                $found
            } }
        'editors' { Get-OldExtensions }
        'dev'     { "$script:Local\npm-cache\_cacache","$script:Local\pip\cache","$script:Local\Yarn\Cache","$script:H\.gradle\caches" | Where-Object { [IO.Directory]::Exists($_) } }
        'codex'   { Get-CodexBuildDirs }
        'dumps'   { [PcWalk]::List("$script:Local\CrashDumps") | Where-Object { -not $_.IsDir } | ForEach-Object Path }
        'projects'{ [PcWalk]::BuildDirs($script:H, (Get-Date).AddDays(-60), $true) }
        'models'  { "$script:H\.ollama\models","$script:H\.lmstudio\models","$script:H\.cache\lm-studio\models","$script:H\.cache\huggingface\hub" | Where-Object { [IO.Directory]::Exists($_) } }
        'avd'     { if (Test-Running 'qemu-system*','emulator*') { $script:Skipped += (T 'emulator') } else { [PcWalk]::List("$script:H\.android\avd") | ForEach-Object Path } }
    }
}

# Returns: Bytes, Needed, Note
function Invoke-ScanItem([string]$Id) {
    $bytes = 0L; $note = ''; $needed = $false
    switch ($Id) {
        'ram'     { $m = Get-Memory; $needed = $true; $note = T 'mem.used' $m.Percent }
        'wintemp' { $bytes = (Get-Size "$env:SystemRoot\Temp") + (Get-Size "$env:SystemRoot\SoftwareDistribution\Download") }
        'hiber'   { $f = (New-Object IO.DirectoryInfo "$env:SystemDrive\").GetFiles('hiberfil.sys') | Select-Object -First 1; if ($f) { $bytes = $f.Length } }
        'recycle' { $n = (New-Object -ComObject Shell.Application).NameSpace(10); foreach ($i in @($n.Items())) { $bytes += [long]$i.ExtendedProperty('Size') } }
        default   {
            $paths = [string[]]@(Get-RulePaths $Id); if ($paths.Count) { $bytes = [PcWalk]::SizeMany($paths) }
            if ($script:Skipped.Count) { $note = T 'open' (($script:Skipped | Select-Object -Unique) -join (T 'sep')) }
        }
    }
    if ($bytes -ge 1MB) { $needed = $true }
    [pscustomobject]@{ Id = $Id; Bytes = $bytes; Needed = $needed; Note = $note }
}

function Invoke-Clean([string[]]$Ids, [scriptblock]$Log) {
    $admin = New-Object System.Collections.Generic.List[string]
    foreach ($id in $Ids) {
        $title = T "rule.$id"
        try {
            switch ($id) {
                'ram'     { & $Log (Invoke-TrimMemory) }
                'recycle' { Clear-RecycleBin -Force -ErrorAction Stop; & $Log "${title}: $(T 'item.empty')" }
                'wintemp' {
                    $admin.Add("`$l=(Get-Date).AddDays(-7); Get-ChildItem -LiteralPath '$env:SystemRoot\Temp' -File -Force -ErrorAction SilentlyContinue | Where-Object LastWriteTime -lt `$l | Remove-Item -Force -ErrorAction SilentlyContinue")
                    $admin.Add("Stop-Service wuauserv,bits -Force -ErrorAction SilentlyContinue; cmd /d /c 'for /d %i in (%SystemRoot%\SoftwareDistribution\Download\*) do @rd /s /q ""%i""' 2>`$null | Out-Null; Start-Service bits,wuauserv -ErrorAction SilentlyContinue")
                    $admin.Add('Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue | Out-Null') }
                'hiber'   { $admin.Add('powercfg /hibernate off; if($LASTEXITCODE){throw "powercfg"}') }
                default   {
                    if ($id -eq 'models') { Get-Process -Name 'ollama app','ollama','LM Studio' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2 }
                    $root = if ($id -eq 'temp') { $script:TempDir } else { $script:H }
                    $bad = 0; $n = 0
                    foreach ($p in @(Get-RulePaths $id)) { $n++; $ok = $false; try { $ok = Remove-Safe $p $root } catch {}; if (-not $ok) { $bad++ } }
                    $msg = "${title}: " + $(if ($n) { T 'item.done' } else { T 'item.nothing' })
                    if ($bad) { $msg += (T 'sep') + (T 'item.busy' $bad) }
                    if ($script:Skipped.Count) { $msg += (T 'sep') + (T 'item.open' (($script:Skipped | Select-Object -Unique) -join (T 'sep'))) }
                    & $Log $msg
                }
            }
        } catch { & $Log "${title}: $(T 'failed' $_.Exception.Message)" }
    }
    if ($admin.Count) { & $Log (Invoke-Admin $admin) }
}

# Runs administrator steps. Asks for permission only if the program does not already have it.
function Invoke-Admin([string[]]$Steps) {
    if ($script:Store) { return (T 'admin.denied') }
    $body = "`$ErrorActionPreference='Stop'; `$ProgressPreference='SilentlyContinue'; `$f=0; " + (($Steps | ForEach-Object { "try{ $_ }catch{`$f++}" }) -join '; ') + '; exit $f'
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($body))
    $verb = @{}; if (-not $script:IsAdmin) { $verb.Verb = 'RunAs' }
    try {
        $p = Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList '-NoProfile','-EncodedCommand',$enc @verb -WindowStyle Hidden -Wait -PassThru
        if ($p.ExitCode) { T 'admin.fail' $p.ExitCode $Steps.Count } else { T 'admin.done' }
    } catch { T 'admin.denied' }
}

# ---- Memory ----
function Get-Memory {
    $t, $f = [PcWalk]::Memory()
    [pscustomobject]@{ Total = $t; Free = $f; Percent = 100 * (1 - $f / $t) }
}
function Invoke-TrimMemory {
    $a = (Get-Memory).Free; [void][PcWalk]::TrimMemory(); Start-Sleep 3; $g = (Get-Memory).Free - $a
    if ($g -gt 50MB) { T 'mem.freed' ($g/1GB) } else { T 'mem.none' }
}
# Windows itself, this program, and shared parts that other programs depend on are never closed.
function Test-Closable($Process) {
    if ($Process.Id -eq $PID -or $Process.Name -in 'PC Cleaner','msedgewebview2') { return $false }
    $file = try { $Process.MainModule.FileName } catch { $null }
    [bool]$file -and -not $file.StartsWith("$env:SystemRoot\", 'OrdinalIgnoreCase')
}
function Get-MemoryApps {
    $me = (Get-Process -Id $PID).SessionId
    Get-Process | Where-Object { $_.SessionId -eq $me } | Group-Object ProcessName | ForEach-Object {
        $b = ($_.Group | Measure-Object PrivateMemorySize64 -Sum).Sum
        $win = @($_.Group | Where-Object { $_.MainWindowHandle -ne 0 -and $_.Id -ne $PID })
        if ($b -ge 50MB) {
            $d = try { $_.Group[0].MainModule.FileVersionInfo.FileDescription } catch { '' }
            $r = New-Object Row; $r.Name = if ($d) { $d } else { $_.Name }; $r.Path = $_.Name; $r.Bytes = $b
            $r.CanPick = -not @($_.Group | Where-Object { -not (Test-Closable $_) }).Count; $r.Tag = if ($win.Count) { 'window' } else { 'background' }
            $r.Info = if (-not $r.CanPick) { T 'mem.system' } elseif ($win.Count) { T 'mem.count' $_.Count } else { T 'mem.background' }
            $r
        }
    } | Sort-Object Bytes -Descending
}
# Programs with a window: polite close, like clicking X, so they can still ask to save work. Never forces.
# Programs without a window cannot be asked, so the ones the user picked and confirmed are ended.
function Close-Apps([string[]]$Names, [string[]]$Background, [scriptblock]$Log) {
    $me = (Get-Process -Id $PID).SessionId
    foreach ($n in $Background) {
        $all = @(Get-Process -Name $n -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $me })
        if (@($all | Where-Object { $_.MainWindowHandle -ne 0 }).Count) { & $Log (T 'close.open' $n); continue }   # a window was opened meanwhile
        $all | Where-Object { Test-Closable $_ } | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 500
        $left = @(Get-Process -Name $n -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $me }).Count
        & $Log $(if ($left) { T 'close.back' $n } else { T 'close.stopped' $n })
    }
    if (-not $Names) { return }
    foreach ($n in $Names) {
        Get-Process -Name $n -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | ForEach-Object { [void]$_.CloseMainWindow() }
    }
    Start-Sleep 4
    foreach ($n in $Names) {
        $left = @(Get-Process -Name $n -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }).Count
        & $Log $(if ($left) { T 'close.open' $n } else { T 'close.done' $n })
    }
}

# ---- Startup (same switch Task Manager uses: odd first byte = disabled) ----
function Get-StartupEntries {
    $cv = 'Software\Microsoft\Windows\CurrentVersion'
    $out = @()
    foreach ($d in @(@('HKCU', "$cv\Run", 'Run'), @('HKLM', "$cv\Run", 'Run'), @('HKLM', 'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'Run32'))) {
        $k = Get-Item -LiteralPath "$($d[0]):\$($d[1])" -ErrorAction SilentlyContinue
        if ($k) { foreach ($n in $k.GetValueNames()) { if ($n) { $out += ,@($n, $d[0], $d[2], [string]$k.GetValue($n)) } } }
    }
    foreach ($s in @(@('HKCU', 'Startup'), @('HKLM', 'CommonStartup'))) {
        Get-ChildItem -LiteralPath ([Environment]::GetFolderPath($s[1])) -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini' | ForEach-Object { $out += ,@($_.Name, $s[0], 'StartupFolder', $_.FullName) }
    }
    foreach ($e in $out) {
        $key = "$($e[1]):\$cv\Explorer\StartupApproved\$($e[2])"
        $v = Get-Item -LiteralPath $key -ErrorAction SilentlyContinue; $b = if ($v) { $v.GetValue($e[0]) }
        $r = New-Object Row; $r.Name = $e[0]; $r.Info = $e[3]; $r.On = -not ($b -and ($b[0] -band 1)); $r.CanPick = -not ($script:Store -and $e[1] -eq 'HKLM')
        $r.Tag = @{ Key = $key; Hive = $e[1]; Was = $r.On }; $r
    }
}
function Set-Startup($Rows, [scriptblock]$Log) {
    $admin = @()
    foreach ($r in $Rows) {
        $v = if ($r.On) { 2 } else { 3 }; $k = $r.Tag.Key
        $cmd = "if(!(Test-Path '$k')){New-Item '$k' -Force|Out-Null}; Set-ItemProperty -LiteralPath '$k' -Name '$($r.Name -replace "'","''")' -Type Binary -Value ([byte[]]($v,0,0,0,0,0,0,0,0,0,0,0)) -ErrorAction Stop"
        if ($r.Tag.Hive -eq 'HKLM') { $admin += $cmd } else { & ([scriptblock]::Create($cmd)) }
        & $Log $(if ($r.On) { T 'startup.on' $r.Name } else { T 'startup.off' $r.Name })
    }
    if ($admin.Count) { & $Log (Invoke-Admin $admin) }
}

# ---- Weekly check ----
# The Store edition uses the startup task from its package, because Windows removes that together with the program.
function Wait-Windows($Operation, [type]$Type) {
    $m = [WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
    $t = $m.MakeGenericMethod($Type).Invoke($null, @($Operation)); if (-not $t.Wait(20000)) { throw 'timeout' }; $t.Result
}
function Get-StoreTask {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    [void][Windows.ApplicationModel.StartupTask, Windows.ApplicationModel, ContentType = WindowsRuntime]
    Wait-Windows ([Windows.ApplicationModel.StartupTask]::GetAsync('WeeklyCheck')) ([Windows.ApplicationModel.StartupTask])
}
function Get-WeeklyCheck([string]$Name, [string]$Exe) {
    if ($script:Store) { try { return [bool]("$((Get-StoreTask).State)" -like 'Enabled*') } catch { return $false } }
    $t = Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue; [bool]($t -and $t.Actions[0].Execute -eq $Exe)
}
function Set-WeeklyCheck([bool]$On, [string]$Name, [string]$Exe) {
    if ($script:Store) {
        $t = Get-StoreTask; if (-not $On) { $t.Disable(); return (T 'weekly.off') }
        $state = Wait-Windows ($t.RequestEnableAsync()) ([Windows.ApplicationModel.StartupTaskState])
        if ("$state" -notlike 'Enabled*') { throw (T 'weekly.blocked') }
        return (T 'weekly.on.store')
    }
    if (-not $On) { Unregister-ScheduledTask -TaskName $Name -Confirm:$false -ErrorAction Stop; return (T 'weekly.off') }
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Saturday -At '18:00'
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $user = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel $(if ($script:IsAdmin) { 'Highest' } else { 'Limited' })
    [void](Register-ScheduledTask -TaskName $Name -Action (New-ScheduledTaskAction -Execute $Exe -Argument '-Watch') -Trigger $trigger -Settings $settings -Principal $user -Force -ErrorAction Stop)
    T 'weekly.on'
}

# ---- Installed programs ----
function Get-Programs {
    Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -and $_.UninstallString -and -not $_.SystemComponent -and -not $_.ParentKeyName } | Sort-Object DisplayName -Unique | ForEach-Object {
            $r = New-Object Row; $r.Name = $_.DisplayName; $r.Bytes = [long]$_.EstimatedSize * 1KB; $r.Info = [string]$_.Publisher
            $r.Tag = $_.UninstallString -replace '(?i)(msiexec(\.exe)?"?\s+)/I', '$1/X'; $r
        } | Sort-Object Bytes -Descending
}

# ---- Full scan ----
function Get-Hint([string]$Path) {
    switch -Regex ($Path) {
        'docker_data\.vhdx$'                 { T 'hint.docker'; break }
        '\\ext4\.vhdx$'                      { T 'hint.wsl'; break }
        '(?i)\\(pagefile|swapfile|hiberfil)\.sys$' { T 'hint.system'; break }
        '(?i)^[A-Z]:\\(Windows|System Volume Information|Recovery|\$[^\\]+)(\\|$)'             { T 'hint.windows'; break }
        '(?i)^[A-Z]:\\Program Files'             { T 'hint.programs'; break }
        '(?i)^[A-Z]:\\ProgramData'               { T 'hint.programdata'; break }
        '(?i)iphone|mobilesync'              { T 'hint.phone'; break }
        '(?i)\\AppData(\\|$)'                { T 'hint.appdata'; break }
        '(?i)\\node_modules(\\|$)'           { T 'hint.node'; break }
        '(?i)\.(exe|msi)$'                   { T 'hint.exe'; break }
        '(?i)\.(zip|rar|7z|iso)$'            { T 'hint.zip'; break }
        '(?i)\.(mp4|mkv|mov|avi)$'           { T 'hint.video'; break }
        default { '' }
    }
}
# Fast way: read the disk index (needs permission, NTFS only). If refused or doubtful, open folders one by one.
function Get-DiskTree([string]$Drive, [string]$AppExe, [scriptblock]$Log) {
    $info = New-Object IO.DriveInfo $Drive; $root = "${Drive}:\"
    if ($info.DriveFormat -eq 'NTFS' -and -not $script:Store) {
        $out = Join-Path $script:TempDir "pc-cleaner-$([guid]::NewGuid().ToString('N')).tsv"
        try {
            $verb = @{}; if (-not $script:IsAdmin) { $verb.Verb = 'RunAs' }; $sw = [Diagnostics.Stopwatch]::StartNew()
            $p = Start-Process $AppExe -ArgumentList "/mft $Drive `"$out`"" @verb -WindowStyle Hidden -Wait -PassThru
            if ($p.ExitCode -eq 0) {
                $t = [PcWalk]::Load($out, $root); $used = $info.TotalSize - $info.TotalFreeSpace
                # Trust it only if it agrees with the space Windows reports as used.
                if ($t -and [math]::Abs($t.Size - $used) -le 0.1 * $used + 1GB) { & $Log (T 'full.fast' ([PcWalk]::Count) $sw.Elapsed.TotalSeconds); return $t }
                & $Log (T 'full.mismatch')
            } else { & $Log (T 'full.nofast' ((Get-Content -LiteralPath $out -ErrorAction SilentlyContinue) -join ' ')) }
        } catch { & $Log (T 'full.denied') }
        finally { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue }
    }
    if ($script:Store -and $env:SystemRoot.StartsWith($root, 'OrdinalIgnoreCase')) {
        # Nothing in the Windows folder can be cleaned from here, so its size is worked out instead of opening all its files.
        $t = [PcWalk]::Tree($root, 50MB, $env:SystemRoot); $rest = $info.TotalSize - $info.TotalFreeSpace - $t.Size
        if ($rest -gt 0) {
            $w = New-Object Node; $w.Name = T 'full.windows'; $w.Path = $env:SystemRoot; $w.Size = $rest; $t.Size += $rest
            $i = 0; while ($i -lt $t.Kids.Count -and $t.Kids[$i].Size -gt $rest) { $i++ }; $t.Kids.Insert($i, $w)
        }
        return $t
    }
    [PcWalk]::Tree($root, 50MB)
}
# Only personal files may be moved to the bin from the full scan.
function Test-Movable([string]$Path) {
    $p = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($p -ne $Path.TrimEnd('\')) { return $false }
    if (-not $p.StartsWith("$script:H\", 'OrdinalIgnoreCase')) { return $false }
    $parts = $p.Substring($script:H.Length + 1).Split('\')
    if ($parts[0] -in 'AppData','PC-Cleaner','NTUSER.DAT' -or $parts[0].StartsWith('.')) { return $false }
    if ($parts.Count -eq 1 -and $parts[0] -in 'Desktop','Documents','Downloads','Pictures','Videos','Music','OneDrive','Favorites','Contacts','Links','Searches','Saved Games') { return $false }
    $true
}
function Get-OldDownloads {
    $limit = (Get-Date).AddDays(-30)
    foreach ($e in [PcWalk]::List($script:Downloads)) {
        if ($e.Link -or $e.Written -gt $limit) { continue }
        $s = if ($e.IsDir) { [PcWalk]::Size($e.Path) } else { $e.Size }
        if ($s -ge 5MB) {
            $r = New-Object Row; $r.Name = $e.Name; $r.Path = $e.Path; $r.Bytes = $s; $r.CanPick = $true
            $r.Info = $e.Written.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) + '  ' + (Get-Hint $e.Path); $r.On = (-not $e.IsDir -and $e.Name -match '\.(exe|msi)$'); $r
        }
    }
}

# ---- Docker ----
function Get-DockerReport {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { return $null }
    $null = docker version --format '{{.Server.Version}}' 2>$null
    if ($LASTEXITCODE) { return $null }
    $c = @(docker ps -a --size --format '{{.Names}}  |  {{.Image}}  |  {{.Status}}  |  {{.Size}}')
    $i = @(docker images --format '{{.Repository}}:{{.Tag}}  |  {{.Size}}  |  {{.CreatedSince}}')
    $v = @(docker system df -v --format '{{range .Volumes}}{{.Name}}  |  {{.Size}}{{println}}{{end}}' | Where-Object { $_ })
    if ($LASTEXITCODE) { return $null }
    (@("CONTAINERS ($($c.Count))") + $c + '' + "VOLUMES - DATA ($($v.Count))" + $v + '' + "IMAGES ($($i.Count))" + $i) -join "`r`n"
}
# Saves every Docker volume (databases) as a .tgz and checks the file count. Throws on any problem.
function Backup-DockerVolumes([scriptblock]$Log) {
    $dir = "$script:H\PC-Cleaner\Docker-Backup\$(Get-Date -Format 'yyyy-MM-dd_HHmm')"
    $vols = @(docker volume ls -q); if ($LASTEXITCODE) { throw 'docker' }
    if (-not $vols.Count) { return }
    [void](New-Item -ItemType Directory -Force $dir)
    $img = if (@(docker images --format '{{.Repository}}:{{.Tag}}') -contains 'postgres:17-alpine') { 'postgres:17-alpine' } else { 'alpine' }
    foreach ($v in $vols) {
        docker run --rm --network none --entrypoint tar -v "${v}:/d:ro" -v "${dir}:/b" $img czf "/b/$v.tgz" -C /d . 2>$null | Out-Null
        if ($LASTEXITCODE) { throw "backup $v" }
        $a = docker run --rm --network none --entrypoint sh -v "${v}:/d:ro" $img -c 'find /d | wc -l'
        $b = docker run --rm --network none --entrypoint sh -v "${dir}:/b:ro" $img -c "tar tzf /b/$v.tgz | wc -l"
        if (-not $a -or "$a".Trim() -ne "$b".Trim()) { throw "verify $v" }
    }
    & $Log (T 'docker.saved' $vols.Count $dir)
}
function Remove-DockerDisk([scriptblock]$Log) {
    try { Backup-DockerVolumes $Log } catch { & $Log (T 'docker.cancel' $_.Exception.Message); return }
    $null = docker desktop stop 2>$null
    Get-Process -Name 'Docker Desktop','com.docker.backend' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    wsl.exe --terminate docker-desktop 2>$null | Out-Null
    Start-Sleep -Seconds 5
    if (Remove-Safe $script:DockerDisk (Split-Path $script:DockerDisk)) { & $Log (T 'docker.done') }
    else { & $Log (T 'docker.busy') }
}
