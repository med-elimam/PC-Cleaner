# Interface. Start it from the desktop shortcut.
#   -Watch     used by the weekly check: opens only when the disk is nearly full
#   -Snapshot  developer check: saves a picture of every tab, then exits
param([switch]$Watch, [string]$Snapshot, [string]$SnapshotRoot, [string]$Lang = $AppLang)
if (-not $Lang) { $Lang = 'en' }

if ($Watch) {
    $d = New-Object IO.DriveInfo $env:SystemDrive
    if ($d.AvailableFreeSpace / $d.TotalSize -ge 0.15) { exit }
}
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, Microsoft.VisualBasic, System.Drawing
$enginePath = Join-Path $PSScriptRoot 'Engine.ps1'
. $enginePath -Lang $Lang
$taskName = 'PC Cleaner weekly check'

# Colours follow the Windows light/dark setting.
$dark = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue).AppsUseLightTheme -eq 0
if ($env:PCC_THEME) { $dark = $env:PCC_THEME -eq 'dark' }
$colors = if ($dark) {
    @{ Page='#14171C'; Side='#191D23'; Card='#1E232B'; Line='#2B313B'; Edge='#434C5A'; Ink='#E9ECF1'; Soft='#A3ADBB'; Hover='#262C35'; Pick='#22344F'; Accent='#2563EB'; Link='#7FB0FF'; Warn='#EA7A3C' }
} else {
    @{ Page='#F4F6F9'; Side='#FFFFFF'; Card='#FFFFFF'; Line='#E3E7ED'; Edge='#C3CAD4'; Ink='#161B22'; Soft='#54606F'; Hover='#F1F4F8'; Pick='#E4EDFD'; Accent='#2563EB'; Link='#1D4ED8'; Warn='#C2410C' }
}
$markup = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'MainWindow.xaml'))
$markup = [regex]::Replace($markup, '\[\[@(\w+)\]\]', { param($m) $colors[$m.Groups[1].Value] })
$markup = [regex]::Replace($markup, '\[\[([\w.]+)\]\]', { param($m) [Security.SecurityElement]::Escape((T $m.Groups[1].Value)) })
[xml]$xaml = $markup
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
$xaml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml'); if ($n) { $ui[$n] = $win.FindName($n) } }

# Fit the screen, whatever its size and zoom.
$area = [Windows.SystemParameters]::WorkArea
$win.MaxHeight = $area.Height; $win.MaxWidth = $area.Width
$win.Height = [math]::Min(780, $area.Height - 16); $win.Width = [math]::Min(1080, $area.Width - 16)
if ($area.Height -lt 800) { $win.FindName('LogRow').Height = New-Object Windows.GridLength 78 }
if ($AppExe) {
    $ico = [Drawing.Icon]::ExtractAssociatedIcon($AppExe)
    $win.Icon = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($ico.Handle, [Windows.Int32Rect]::Empty, [Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    $ui.Logo.Source = $win.Icon
}
function Set-TitleBar($w) { if ($dark) { $w.Add_SourceInitialized({ param($s, $e) [Native]::DarkTitle((New-Object Windows.Interop.WindowInteropHelper $s).Handle) }) } }
Set-TitleBar $win
$ui.Version.Text = "v$AppVersion"
$ui.Author.Add_Click({ Start-Process explorer.exe 'https://github.com/med-elimam/PC-Cleaner' })
$rtl = $win.FlowDirection -eq 'RightToLeft'
$langs = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'lang') -Filter *.json | ForEach-Object BaseName)
foreach ($l in $langs) { [void]$ui.Language.Items.Add((New-Object Windows.Controls.ComboBoxItem -Property @{ Tag=$l; Content=(Read-Lang $l)['lang.name'] })) }
$ui.Language.SelectedIndex = [array]::IndexOf($langs, $Lang)
# A new language needs a new window. The launcher opens it again without asking for permission.
$ui.Language.Add_SelectionChanged({
    $to = $ui.Language.SelectedItem.Tag; if ($to -eq $Lang) { return }
    if ($script:busy) { Write-Log (T 'wait'); $ui.Language.SelectedIndex = [array]::IndexOf($langs, $Lang); return }
    if ($SettingsDir) { [IO.File]::WriteAllText((Join-Path $SettingsDir 'Lang.txt'), $to) } else { [void](New-Item 'HKCU:\Software\PC Cleaner' -Force); Set-ItemProperty 'HKCU:\Software\PC Cleaner' Lang $to }
    $global:Relaunch = $true; $win.Close()
})

# The last column takes the space that is left.
foreach ($l in $ui.Full, $ui.Apps, $ui.Startup, $ui.Programs) {
    $l.Add_SizeChanged({ param($s, $e)
        $c = $s.View.Columns; $used = 16; for ($i = 0; $i -lt $c.Count - 1; $i++) { $used += $c[$i].ActualWidth }
        $c[$c.Count - 1].Width = [math]::Max(150, $s.ActualWidth - $used) })
}

function Format-Size([long]$b) { if ($b -ge 1GB) { T 'size.gb' ($b/1GB) } elseif ($b -ge 1MB) { T 'size.mb' ($b/1MB) } elseif ($b) { T 'size.small' } else { '-' } }
function Write-Log($t) { $ui.Log.AppendText("$t`r`n"); $ui.Log.ScrollToEnd() }
function Ask($text) { [Windows.MessageBox]::Show($win, $text, (T 'confirm'), 'YesNo', 'Warning', 'No', $(if ($rtl) { 'RtlReading,RightAlign' } else { 'None' })) -eq 'Yes' }
function Update-Bars {
    $d = New-Object IO.DriveInfo $env:SystemDrive; $script:free = $d.AvailableFreeSpace; $p = 100 * (1 - $d.AvailableFreeSpace / $d.TotalSize)
    $ui.Disk.Text = T 'disk' $env:SystemDrive.TrimEnd(':') (Format-Size $d.AvailableFreeSpace); $ui.DiskSub.Text = T 'of' (Format-Size $d.TotalSize); $ui.DiskBar.Value = $p
    $m = Get-Memory; $ui.Ram.Text = T 'ram' (Format-Size $m.Free); $ui.RamSub.Text = T 'of' (Format-Size $m.Total); $ui.RamBar.Value = $m.Percent
    $ui.DiskBar.Foreground = $win.Resources[$(if ($p -gt 85) { 'Warn' } else { 'Accent' })]; $ui.RamBar.Foreground = $win.Resources[$(if ($m.Percent -gt 85) { 'Warn' } else { 'Accent' })]
}
function Set-Rows($list, $data) { foreach ($r in $data) { $r.Size = Format-Size $r.Bytes }; $list.ItemsSource = [Row[]]@($data) }

# ---- Background work. 'main' runs one job at a time; 'full' is the long disk scan and runs beside it. ----
$jobs = @{}
$mainButtons = 'Go','Scan','Dl','Dk'
$ownButton = @{ trim='Trim'; close='Close'; save='StartSave' }   # these never wait for the cleaning scan
function Start-Work([string]$Slot, [string]$Code, $Arg, [scriptblock]$OnItem, [scriptblock]$OnDone) {
    if ($jobs[$Slot]) { Write-Log (T 'wait'); return }
    $q = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'; $ps = [PowerShell]::Create()
    [void]$ps.AddScript("param(`$engine,`$q,`$a,`$lang) . `$engine -Lang `$lang; `$log = { param(`$m) `$q.Enqueue(`$m) }; $Code").AddArgument($enginePath).AddArgument($q).AddArgument($Arg).AddArgument($Lang)
    $jobs[$Slot] = @{ Ps=$ps; Q=$q; Item=$OnItem; Done=$OnDone; Handle=$ps.BeginInvoke() }
    if ($ownButton[$Slot]) { $ui[$ownButton[$Slot]].IsEnabled = $false }
    if ($Slot -eq 'main') { $mainButtons | ForEach-Object { $ui[$_].IsEnabled = $false }; foreach ($r in $rows.Values) { $r.Check.IsEnabled = $false } }
}
$timer = New-Object Windows.Threading.DispatcherTimer -Property @{ Interval=[TimeSpan]::FromMilliseconds(250) }
$timer.Add_Tick({
    foreach ($slot in @($jobs.Keys)) {
        $j = $jobs[$slot]; if (-not $j) { continue }
        if ($slot -eq 'full') { $ui.Where.Text = T 'full.running' ([PcWalk]::Count) }
        $finished = $j.Handle.IsCompleted
        $o = $null; while ($j.Q.TryDequeue([ref]$o)) { & $j.Item $o }
        if (-not $finished) { continue }
        try { [void]$j.Ps.EndInvoke($j.Handle) } catch { Write-Log (T 'error' $_.Exception.Message) }
        $j.Ps.Dispose(); $jobs.Remove($slot)
        if ($ownButton[$slot]) { $ui[$ownButton[$slot]].IsEnabled = $true }
        if ($slot -eq 'main') { $script:busy = $false; $mainButtons | ForEach-Object { $ui[$_].IsEnabled = $true }; foreach ($r in $rows.Values) { $r.Check.IsEnabled = [bool]$r.Check.Tag }; Update-Bars; Update-Total }
        & $j.Done
    }
})

# ---- Cleaning ----
$rows = [ordered]@{}
function Update-Total {
    $sum = 0L; $n = 0
    foreach ($r in $rows.Values) { if ($r.Check.IsChecked) { $n++; $sum += $r.Bytes } }
    $ui.Total.Text = T 'total' $n (Format-Size $sum)
    $ui.Go.IsEnabled = ($n -gt 0 -and -not $jobs['main'])
}
foreach ($it in $script:Rules) {
    $title = T "rule.$($it.Id)"
    $g = New-Object Windows.Controls.DockPanel
    $size = New-Object Windows.Controls.TextBlock -Property @{ Text='...'; VerticalAlignment='Center'; Margin='12,0,0,0'; MaxWidth=260; TextWrapping='Wrap'; FontWeight='SemiBold' }
    [Windows.Controls.DockPanel]::SetDock($size, 'Right')
    $cb = New-Object Windows.Controls.CheckBox -Property @{ IsEnabled=$false; VerticalContentAlignment='Center' }
    $sp = New-Object Windows.Controls.StackPanel -Property @{ Margin='12,0,0,0' }
    [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text=$title; FontWeight='SemiBold' }))
    [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text=(T "rule.$($it.Id).desc"); FontSize=12.5; Foreground=$win.Resources['Soft']; TextWrapping='Wrap'; Margin='0,2,0,0' }))
    $cb.Content = $sp; [Windows.Automation.AutomationProperties]::SetName($cb, $title); [void]$g.Children.Add($size); [void]$g.Children.Add($cb)
    $row = New-Object Windows.Controls.Border -Property @{ BorderBrush=$win.Resources['Line']; BorderThickness='0,0,0,1'; Padding='4,10'; Child=$g; Visibility=$(if (Test-RulePresent $it.Id) { 'Visible' } else { 'Collapsed' }) }
    [void]$ui.List.Children.Add($row)
    $cb.Add_Click({ Update-Total })
    $rows[$it.Id] = [pscustomobject]@{ Row=$row; Check=$cb; Size=$size; Bytes=0L; Title=$title; On=$it.On }
}
if (-not (Test-DockerPresent)) { $ui.Dk.Visibility = 'Collapsed' }
# The Store edition may not change Windows settings or use administrator rights, so these open the page in Windows that does the job.
if ($script:Store) { $ui.WinFiles.Visibility = 'Visible'; $ui.WinStartup.Visibility = 'Visible'; $ui.StartSave.Visibility = 'Collapsed'; $ui.StartHint.Text = T 'startup.hint.store'; $ui.Weekly.ToolTip = T 'weekly.tip.store' }
$ui.WinFiles.Add_Click({ Write-Log (T 'windows.files.log'); Start-Process explorer.exe 'ms-settings:storagesense' })
$ui.WinStartup.Add_Click({ Start-Process explorer.exe 'ms-settings:startupapps' })
function Start-Scan {
    # The slow rule (old project packages) is measured separately so the rest is ready within seconds.
    Write-Log (T 'scan.start')
    foreach ($r in $rows.Values) { $r.Size.Text = '...'; $r.Check.IsChecked = $false; $r.Check.Tag = $false; $r.Bytes = 0L }
    $script:show = {
        param($x) $r = $rows[$x.Id]; $r.Bytes = $x.Bytes; if ($x.Needed) { $r.Row.Visibility = 'Visible' }; $r.Check.Tag = $x.Needed; $r.Check.IsChecked = ($x.Needed -and $r.On -and ($x.Id -ne 'ram' -or (Get-Memory).Percent -ge 85))
        $t = @(); if ($x.Bytes -ge 1MB) { $t += Format-Size $x.Bytes }; if ($x.Note) { $t += $x.Note }
        $r.Size.Text = if ($t.Count) { $t -join (T 'sep') } else { T 'scan.clean' }
        $r.Size.Foreground = $win.Resources[$(if ($t.Count) { 'Ink' } else { 'Soft' })]
        if (-not $jobs['main']) { $r.Check.IsEnabled = $x.Needed; Update-Total }
    }
    Start-Work 'main' 'foreach($i in $a){ $q.Enqueue((Invoke-ScanItem $i)) }' @($rows.Keys | Where-Object { $_ -ne 'projects' }) $script:show {
        Write-Log (T 'scan.end')
        if (-not $jobs['projects']) { Start-Work 'projects' '$q.Enqueue((Invoke-ScanItem "projects"))' $null $script:show { } }
        if ($SnapshotRoot) { Start-Full $SnapshotRoot } elseif ($Snapshot) { [void]$win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{ Save-Tabs }) }
    }
}
$ui.Scan.Add_Click({ Start-Scan })
$ui.Go.Add_Click({
    $ids = @($rows.Keys | Where-Object { $rows[$_].Check.IsChecked })
    $names = ($ids | ForEach-Object { "• $($rows[$_].Title)" }) -join "`n"
    if (-not (Ask (T 'clean.ask' $names))) { return }
    $script:before = $script:free; $script:busy = $true
    Start-Work 'main' 'Invoke-Clean $a $log' $ids { param($m) Write-Log $m } {
        $got = [long]$script:free - [long]$script:before; Write-Log $(if ($got -ge 1MB) { T 'clean.got' (Format-Size $got) } else { T 'clean.same' }); Start-Scan }
})

# ---- Full scan ----
$script:busy = $false; $script:root = $null; $script:trail = New-Object System.Collections.Stack
function Start-Full([string]$Path) {
    $ui.FullGo.IsEnabled = $false; $ui.Full.ItemsSource = $null; $script:root = $null; $script:trail.Clear()
    'Up','Big','Open','Bin' | ForEach-Object { $ui[$_].IsEnabled = $false }
    Start-Work 'full' 'if ($a[0].Length -eq 1 -and $a[1]) { $q.Enqueue((Get-DiskTree $a[0] $a[1] $log)) } else { $q.Enqueue([PcWalk]::Tree($a[0], 50MB)) }' @($Path, $AppExe) { param($n) if ($n -is [string]) { Write-Log $n } else { $script:root = $n } } {
        $ui.FullGo.IsEnabled = $true
        if ($script:root) { $ui.Big.IsEnabled = $true; Show-Node $script:root; Write-Log (T 'full.end') }
        if ($Snapshot) { [void]$win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{ Save-Tabs }) }
    }
}
function New-NodeRow($k, [bool]$full) {
    $r = New-Object Row; $r.Name = $(if ($full) { $k.Path } else { $k.Name }) + $(if ($k.IsDir) { ' \' }); $r.Path = $k.Path; $r.Bytes = $k.Size; $r.Info = Get-Hint $k.Path; $r.Tag = $k; $r
}
function Show-Node($n) {
    $script:node = $n; $ui.Up.IsEnabled = $script:trail.Count -gt 0
    $ui.Where.Text = "$([char]0x200E)$($n.Path)$([char]0x200E)  |  $(Format-Size $n.Size)"
    $data = @($n.Kids | ForEach-Object { New-NodeRow $_ $false })
    $rest = $n.Size - ($n.Kids | Measure-Object Size -Sum).Sum
    if ($rest -ge 1MB) { $r = New-Object Row; $r.Name = T 'full.rest'; $r.Bytes = $rest; $data += $r }
    Set-Rows $ui.Full $data
}
[IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | ForEach-Object { [void]$ui.Drive.Items.Add($_.Name.Substring(0, 2)) }
$ui.Drive.SelectedItem = $env:SystemDrive
$ui.FullGo.Add_Click({ if ($ui.Drive.SelectedItem) { Start-Full $ui.Drive.SelectedItem.Substring(0, 1) } })
$ui.Up.Add_Click({ if ($script:trail.Count) { Show-Node $script:trail.Pop() } })
$ui.Big.Add_Click({
    if ($script:node) { $script:trail.Push($script:node) }
    Set-Rows $ui.Full @([PcWalk]::BigFiles($script:root, 100) | ForEach-Object { New-NodeRow $_ $true })
    $ui.Where.Text = T 'full.top'; $ui.Up.IsEnabled = $true; $script:node = $null })
$ui.Full.Add_MouseDoubleClick({ $k = $ui.Full.SelectedItem; if ($k -and $k.Tag -and $k.Tag.IsDir) { $script:trail.Push($script:node); Show-Node $k.Tag } })
$ui.Full.Add_SelectionChanged({ $k = $ui.Full.SelectedItem; $ui.Open.IsEnabled = [bool]($k -and $k.Tag); $ui.Bin.IsEnabled = [bool]($k -and $k.Tag -and (Test-Movable $k.Path)) })
$ui.Open.Add_Click({ $k = $ui.Full.SelectedItem; if ($k) { Start-Process explorer.exe -ArgumentList "/select,`"$($k.Path)`"" } })
# Windows shows its own dialog, including a warning when an item is too big for the bin.
function Move-ToBin([string]$Path, [string]$Dialogs) {
    if (-not (Test-Movable $Path)) { throw (T 'protected') }
    $fs = [Microsoft.VisualBasic.FileIO.FileSystem]
    if ([IO.Directory]::Exists($Path)) { $fs::DeleteDirectory($Path, $Dialogs, 'SendToRecycleBin', 'ThrowException') } else { $fs::DeleteFile($Path, $Dialogs, 'SendToRecycleBin', 'ThrowException') }
}
$ui.Bin.Add_Click({
    $k = $ui.Full.SelectedItem; if (-not $k) { return }
    if (-not (Ask (T 'full.ask' "$([char]0x200E)$($k.Path)" $k.Size))) { return }
    try {
        Move-ToBin $k.Path 'AllDialogs'; Write-Log (T 'bin.done' $k.Path)
        $ui.Full.ItemsSource = [Row[]]@($ui.Full.ItemsSource | Where-Object { $_.Path -ne $k.Path })
        $st = New-Object System.Collections.Stack; $st.Push($script:root)
        while ($st.Count) { $n = $st.Pop(); if ($k.Path.StartsWith($n.Path.TrimEnd('\') + '\', 'OrdinalIgnoreCase')) { $n.Size -= $k.Bytes; $x = $n.Kids | Where-Object { $_.Path -eq $k.Path }; if ($x) { [void]$n.Kids.Remove($x) } else { $n.Kids | Where-Object IsDir | ForEach-Object { $st.Push($_) } } } }
        Update-Bars
    } catch { Write-Log (T 'bin.fail' $_.Exception.Message) }
})

# ---- Memory, startup, programs ----
# Lists are read in the background so the window never freezes.
$script:buf = @{}
function Load-List([string]$Slot, [string]$Command, $List) {
    if ($jobs[$Slot]) { return }
    $script:buf[$Slot] = New-Object System.Collections.ArrayList; $buf = $script:buf[$Slot]
    $add = { param($x) [void]$buf.Add($x) }.GetNewClosure()
    $set = ${function:Set-Rows}
    $end = { & $set $List $buf }.GetNewClosure()
    Start-Work $Slot "$Command | ForEach-Object { `$q.Enqueue(`$_) }" $null $add $end
}
function Show-Memory { Load-List 'mem' 'Get-MemoryApps' $ui.Apps; Update-Bars }
$ui.RamRefresh.Add_Click({ Show-Memory })
$ui.Trim.Add_Click({ Start-Work 'trim' '& $log (Invoke-TrimMemory)' $null { param($m) Write-Log $m } { Show-Memory } })
$ui.Close.Add_Click({
    $sel = @($ui.Apps.ItemsSource | Where-Object On); if (-not $sel.Count) { return }
    $open = @($sel | Where-Object Tag -eq 'window'); $back = @($sel | Where-Object Tag -eq 'background'); $msg = @()
    if ($open.Count) { $msg += T 'close.ask' (($open | ForEach-Object { "• $($_.Name)" }) -join "`n") }
    if ($back.Count) { $msg += T 'close.askback' (($back | ForEach-Object { "• $($_.Name)" }) -join "`n") }
    if (-not (Ask ($msg -join "`n`n"))) { return }
    Start-Work 'close' 'Close-Apps $a.Open $a.Back $log' @{ Open=@($open | ForEach-Object Path); Back=@($back | ForEach-Object Path) } { param($m) Write-Log $m } { Show-Memory }
})
function Show-Startup { Load-List 'start' 'Get-StartupEntries' $ui.Startup }
$ui.StartSave.Add_Click({
    $ch = @($ui.Startup.ItemsSource | Where-Object { $_.On -ne $_.Tag.Was }); if (-not $ch.Count) { Write-Log (T 'startup.same'); return }
    Start-Work 'save' 'Set-Startup $a $log' $ch { param($m) Write-Log $m } { Show-Startup }
})
$ui.Uninstall.Add_Click({
    $p = $ui.Programs.SelectedItem; if (-not $p) { Write-Log (T 'programs.pick'); return }
    if (-not (Ask (T 'programs.ask' $p.Name))) { return }
    try { Start-Process cmd.exe -ArgumentList "/d /s /c `"$($p.Tag)`"" -WindowStyle Hidden; Write-Log (T 'programs.done' $p.Name) } catch { Write-Log (T 'failed' $_.Exception.Message) }
})
$ui.Tabs.Add_SelectionChanged({ param($s, $e)
    if ($e.OriginalSource -ne $ui.Tabs) { return }
    switch ($ui.Tabs.SelectedIndex) { 2 { Show-Memory } 3 { Show-Startup } 4 { if (-not $ui.Programs.ItemsSource) { Load-List 'prog' 'Get-Programs' $ui.Programs } } } })

# ---- Weekly check ----
$ui.Weekly.IsEnabled = $false
$ui.Weekly.Add_Click({
    $ui.Weekly.IsEnabled = $false
    $code = 'try { $q.Enqueue((Set-WeeklyCheck $a[0] $a[1] $a[2])) } catch { $q.Enqueue($false); $q.Enqueue((T "weekly.fail" $_.Exception.Message)) }'
    Start-Work 'weekly' $code @([bool]$ui.Weekly.IsChecked, $taskName, $AppExe) { param($x) if ($x -is [bool]) { $ui.Weekly.IsChecked = -not $ui.Weekly.IsChecked } else { Write-Log $x } } { $ui.Weekly.IsEnabled = $true }
})
# ---- Downloads and Docker windows ----
function New-Popup($title, $text, $body, $button) {
    $w = New-Object Windows.Window -Property @{ Title=$title; Width=[math]::Min(820, $area.Width - 40); Height=[math]::Min(600, $area.Height - 40); Owner=$win; Icon=$win.Icon; FlowDirection=$win.FlowDirection; WindowStartupLocation='CenterOwner'; FontFamily='Segoe UI'; FontSize=14; Background=$win.Resources['Page']; Foreground=$win.Resources['Ink'] }
    $w.Resources.MergedDictionaries.Add($win.Resources); Set-TitleBar $w
    $dock = New-Object Windows.Controls.DockPanel -Property @{ Margin='16' }
    $head = New-Object Windows.Controls.TextBlock -Property @{ TextWrapping='Wrap'; Margin='0,0,0,10'; Text=$text }
    $btn = New-Object Windows.Controls.Button -Property @{ Content=$button; Style=$win.Resources['Main']; Margin='0,12,0,0'; HorizontalAlignment='Left' }
    [Windows.Controls.DockPanel]::SetDock($head, 'Top'); [Windows.Controls.DockPanel]::SetDock($btn, 'Bottom')
    [void]$dock.Children.Add($head); [void]$dock.Children.Add($btn); [void]$dock.Children.Add($body); $w.Content = $dock
    @{ Win=$w; Button=$btn }
}
$ui.Dl.Add_Click({
    $script:dl = @()
    Start-Work 'main' 'Get-OldDownloads | ForEach-Object { $q.Enqueue($_) }' $null { param($x) $script:dl += $x } {
        Write-Log (T 'dl.found' $script:dl.Count); if ($script:dl.Count) { Show-Downloads } }
})
function Show-Downloads {
    $lv = [Windows.Markup.XamlReader]::Parse('<ListView xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><ListView.View><GridView><GridViewColumn Width="40"><GridViewColumn.CellTemplate><DataTemplate><CheckBox IsChecked="{Binding On, Mode=TwoWay}"/></DataTemplate></GridViewColumn.CellTemplate></GridViewColumn><GridViewColumn Header="#1" Width="360" DisplayMemberBinding="{Binding Name}"/><GridViewColumn Header="#2" Width="120" DisplayMemberBinding="{Binding Size}"/><GridViewColumn Header="#3" Width="240" DisplayMemberBinding="{Binding Info}"/></GridView></ListView.View></ListView>'.Replace('#1', (T 'col.name')).Replace('#2', (T 'col.size')).Replace('#3', (T 'col.note')))
    Set-Rows $lv @($script:dl | Sort-Object Bytes -Descending)
    $p = New-Popup (T 'dl.title') (T 'dl.text') $lv (T 'dl.button')
    $p.Button.Add_Click({
        $sel = @($lv.ItemsSource | Where-Object On)
        if (-not $sel.Count -or -not (Ask (T 'dl.ask' $sel.Count))) { return }
        $ok = 0; foreach ($x in $sel) { try { Move-ToBin $x.Path $(if ($x.Bytes -ge 5GB) { 'AllDialogs' } else { 'OnlyErrorDialogs' }); $ok++ } catch { Write-Log (T 'bin.fail' $x.Name) } }
        Write-Log (T 'bin.count' $ok); $p.Win.Close(); Start-Scan
    })
    [void]$p.Win.ShowDialog()
}
$ui.Dk.Add_Click({
    $script:dk = $null; Write-Log (T 'docker.scan')
    Start-Work 'main' '$q.Enqueue((Get-DockerReport))' $null { param($x) $script:dk = $x } {
        if (-not $script:dk) { Write-Log (T 'docker.none'); return }
        $tb = New-Object Windows.Controls.TextBox -Property @{ Text=$script:dk; IsReadOnly=$true; FlowDirection='LeftToRight'; FontFamily='Consolas'; Padding='10'; Background=$win.Resources['Card']; Foreground=$win.Resources['Ink']; BorderBrush=$win.Resources['Line']; VerticalScrollBarVisibility='Auto'; HorizontalScrollBarVisibility='Auto' }
        $p = New-Popup (T 'docker.title') (T 'docker.text') $tb (T 'docker.button')
        $p.Button.Add_Click({
            if (-not (Ask (T 'docker.ask'))) { return }
            $p.Win.Close(); $script:busy = $true; Start-Work 'main' 'Remove-DockerDisk $log' $null { param($m) Write-Log $m } { }
        })
        [void]$p.Win.ShowDialog()
    }
})

function Save-Tabs {
    Show-Memory; Show-Startup; Load-List 'prog' 'Get-Programs' $ui.Programs
    while ($jobs.Count) { $win.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]{}); Start-Sleep -Milliseconds 50 }
    $c = $win.Content; $c.Background = $win.Background
    foreach ($i in 0..4) {
        $ui.Tabs.SelectedIndex = $i; $win.UpdateLayout(); $win.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]{})
        # Drawn at twice the size, so it stays sharp. Windows mirrors right-to-left content afterwards, so do the same.
        $b = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int](2 * $c.ActualWidth)), ([int](2 * $c.ActualHeight)), 192, 192, ([Windows.Media.PixelFormats]::Pbgra32)
        $b.Render($c); if ($rtl) { $b = New-Object Windows.Media.Imaging.TransformedBitmap $b, (New-Object Windows.Media.ScaleTransform -1, 1) }
        $e = New-Object Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($b))
        $s = [IO.File]::Create("$Snapshot$i.png"); $e.Save($s); $s.Close()
    }
    [IO.File]::WriteAllText("$Snapshot.log", $ui.Log.Text); $win.Close()
}
$win.Add_ContentRendered({
    if ($Splash) { $Splash.Close() }
    [void]$win.Activate(); Update-Bars; $timer.Start(); Start-Scan
    Start-Work 'weekly' '$q.Enqueue((Get-WeeklyCheck $a[0] $a[1]))' @($taskName, $AppExe) { param($x) $ui.Weekly.IsChecked = $x } { $ui.Weekly.IsEnabled = $true }
})
$win.Add_Closing({ param($s, $e) if ($script:busy -and -not (Ask (T 'closing'))) { $e.Cancel = $true } })
[void]$win.ShowDialog()
$timer.Stop()
foreach ($j in @($jobs.Values)) { if ($j) { [void]$j.Ps.BeginStop($null, $null) } }
