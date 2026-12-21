using System; using System.Diagnostics; using System.Drawing; using System.IO; using System.Linq; using System.Reflection;
using System.Management.Automation; using System.Management.Automation.Runspaces; using System.Text; using System.Text.RegularExpressions; using System.Threading; using System.Windows.Forms;
using Microsoft.Win32; using System.Runtime.InteropServices;

// One file: installs itself on first run, then hosts the interface in its own process.
static class Launcher {
  // With administrator rights the program lives in Program Files, where other programs cannot alter it.
  static readonly bool Admin = new System.Security.Principal.WindowsPrincipal(System.Security.Principal.WindowsIdentity.GetCurrent()).IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator);
  static readonly string UserDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "PC-Cleaner");
  static readonly string Dir = Admin ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "PC Cleaner") : UserDir;
  static readonly string Exe = Path.Combine(Dir, "PC Cleaner.exe");
  // The Microsoft Store edition: Windows installs it, its files are read-only, and it never asks for administrator rights.
  static readonly string Here = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
  static readonly bool Store = File.Exists(Path.Combine(Here, "AppxManifest.xml"));
  // Its settings live in its own folder, which Windows removes together with the program.
  [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern int GetCurrentPackageFamilyName(ref int n, StringBuilder s);
  static readonly string Settings = Store ? SettingsFolder() : null;
  static string SettingsFolder() {
    int n = 256; var s = new StringBuilder(n); if (GetCurrentPackageFamilyName(ref n, s) != 0) return null;
    return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Packages", s.ToString(), "LocalState");
  }
  static string Setting(string name) { try { return File.ReadAllText(Path.Combine(Settings, name + ".txt")).Trim(); } catch { return null; } }
  static readonly string Version = Assembly.GetExecutingAssembly().GetName().Version.ToString(3);
  const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\PC Cleaner";

  [STAThread]
  static int Main(string[] a) {
    // Administrator helper: read the disk index, write the result, exit.
    if (a.Length == 3 && a[0] == "/mft" && a[1].Length == 1 && char.IsLetter(a[1][0])) {
      try { Mft.Scan(a[1][0], 50L << 20, a[2]); return 0; }
      catch (Exception e) { File.WriteAllText(a[2], "ERROR\t" + e.GetBaseException().Message); return 1; }
    }
    // Weekly check: open only when less than 15% is free.
    // In the Store edition Windows starts "PC Cleaner Watch.exe" at sign-in, and it looks at the disk once a week.
    if (Store && Path.GetFileNameWithoutExtension(Assembly.GetExecutingAssembly().Location).EndsWith("Watch")) {
      long last; long.TryParse(Setting("LastCheck"), out last); if (Settings == null || DateTime.UtcNow.Ticks - last < TimeSpan.FromDays(7).Ticks) return 0;
      File.WriteAllText(Path.Combine(Settings, "LastCheck.txt"), DateTime.UtcNow.Ticks.ToString());
      var disk = new DriveInfo(Environment.GetEnvironmentVariable("SystemDrive")); if ((double)disk.AvailableFreeSpace / disk.TotalSize < 0.15) Process.Start(Path.Combine(Here, "PC Cleaner.exe"));
      return 0;
    }
    if (a.Contains("-Watch")) { var d = new DriveInfo(Environment.GetEnvironmentVariable("SystemDrive")); if ((double)d.AvailableFreeSpace / d.TotalSize >= 0.15) return 0; }

    bool ar = Lang() == "ar";
    try {
      // /quiet: no questions and no window, for scripts and package managers.
      bool quiet = a.Contains("/quiet"), test = a.Length >= 2 && a[0] == "-Snapshot"; string me = Assembly.GetExecutingAssembly().Location;
      if (!test && !Store && !Admin && CanElevate()) return StartOnce(me, a, ar);
      if (a.Contains("/uninstall") && !Store) {
        string ask = ar ? "إزالة PC Cleaner من هذا الحاسوب؟" : "Remove PC Cleaner from this computer?";
        if (!quiet && MessageBox.Show(ask, "PC Cleaner", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2, Rtl(ar)) != DialogResult.Yes) return 0;
        Uninstall(); return 0;
      }
      if (!test && !Store && !String.Equals(me, Exe, StringComparison.OrdinalIgnoreCase)) {
        Install(me, ar); if (!quiet) Process.Start(Exe); return 0;
      }
      bool first = true; Mutex one = null;
      if (!test) { if (IsOpen()) { Front(); return 0; } one = new Mutex(true, "PC-Cleaner-single", out first); if (!first) { Front(); return 0; } }
      string dir = test || Store ? Here : Dir; if (!Store) Extract(dir);
      var splash = test ? null : Splash(ar);
      Environment.SetEnvironmentVariable("PSExecutionPolicyPreference", "Bypass");   // this process only
      var iss = InitialSessionState.CreateDefault(); iss.ApartmentState = ApartmentState.STA; iss.ThreadOptions = PSThreadOptions.UseCurrentThread;
      using (var rs = RunspaceFactory.CreateRunspace(iss)) {
        rs.Open(); Runspace.DefaultRunspace = rs; rs.SessionStateProxy.SetVariable("global:AppExe", me); rs.SessionStateProxy.SetVariable("global:Splash", splash); rs.SessionStateProxy.SetVariable("global:IsAdmin", Admin); rs.SessionStateProxy.SetVariable("global:AppVersion", Version); rs.SessionStateProxy.SetVariable("global:SettingsDir", Settings);
        while (true) using (var ps = PowerShell.Create()) {
          rs.SessionStateProxy.SetVariable("global:AppLang", Lang()); rs.SessionStateProxy.SetVariable("global:Relaunch", false);
          ps.Runspace = rs; ps.AddCommand(Path.Combine(dir, "App.ps1"));
          if (test) { ps.AddParameter("Snapshot", a[1]); if (a.Length > 2) ps.AddParameter("SnapshotRoot", a[2]); }
          try { ps.Invoke(); } finally { if (test) File.WriteAllLines(a[1] + ".errors", ps.Streams.Error.Select(e => e + " " + e.InvocationInfo.PositionMessage)); }
          if (true.Equals(rs.SessionStateProxy.GetVariable("Relaunch"))) continue;   // the language was changed
          GC.KeepAlive(one); Environment.Exit(0);   // also ends any scan still running
        }
      }
    } catch (Exception e) { if (a.Contains("/quiet")) return 1; MessageBox.Show(e.GetBaseException().Message, "PC Cleaner", MessageBoxButtons.OK, MessageBoxIcon.Error); return 1; }
  }

  // ---- One permission prompt ----
  // The program starts without permission, so extra clicks end here instead of each opening its own prompt.
  static int StartOnce(string me, string[] a, bool ar) {
    // Where the program lives once it has permission. Exe is the place without it.
    string exe = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "PC Cleaner", "PC Cleaner.exe");
    bool remove = a.Contains("/uninstall"), setup = !remove && !Same(me, exe);
    if (!remove && !setup && IsOpen()) { Front(); return 0; }
    int code = 0; bool mine; var gate = new Mutex(true, "PC-Cleaner-start", out mine); if (!mine) return 0;   // another click is already waiting for permission
    using (var splash = a.Contains("/quiet") ? null : Splash(ar)) {
      var known = a.Where(x => x == "/uninstall" || x == "/quiet" || x == "-Watch");
      try {
        using (var p = Process.Start(new ProcessStartInfo(setup || remove ? me : exe, string.Join(" ", known)) { UseShellExecute = true, Verb = "runas" })) {
          if (splash != null) splash.TopMost = false;
          // Stay until the window is open, so late clicks find it.
          if (remove || a.Contains("/quiet")) { p.WaitForExit(); code = p.ExitCode; } else for (int i = 0; i < 300 && !IsOpen(); i++) { Application.DoEvents(); Thread.Sleep(100); if (!setup && p.HasExited) break; }
        }
      } catch (System.ComponentModel.Win32Exception e) { if (e.NativeErrorCode != 1223) throw; code = 1223; }   // the user chose No
    }
    GC.KeepAlive(gate); return code;
  }
  static bool Same(string x, string y) {
    if (String.Equals(x, y, StringComparison.OrdinalIgnoreCase)) return true;
    return File.Exists(y) && new FileInfo(x).Length == new FileInfo(y).Length && File.ReadAllBytes(x).SequenceEqual(File.ReadAllBytes(y));
  }
  static bool IsOpen() {
    try { Mutex m; if (!Mutex.TryOpenExisting("PC-Cleaner-single", out m)) return false; m.Dispose(); return true; }
    catch (UnauthorizedAccessException) { return true; }   // it exists, with administrator rights
  }
  [DllImport("user32")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32")] static extern bool ShowWindowAsync(IntPtr h, int c);
  [DllImport("user32")] static extern bool IsIconic(IntPtr h);
  static void Front() { foreach (var p in Process.GetProcessesByName("PC Cleaner")) { var h = p.MainWindowHandle; if (h != IntPtr.Zero) { if (IsIconic(h)) ShowWindowAsync(h, 9); SetForegroundWindow(h); } } }
  [DllImport("advapi32")] static extern bool GetTokenInformation(IntPtr token, int kind, out int value, int size, out int used);
  // True for an administrator whose programs start with normal rights. Standard accounts are not asked at start.
  static bool CanElevate() { int kind, n; using (var u = System.Security.Principal.WindowsIdentity.GetCurrent()) return GetTokenInformation(u.Token, 18, out kind, 4, out n) && kind == 3; }

  // The saved choice, else Arabic when it is one of the languages set up in Windows, else English.
  static string Lang() {
    string v = Environment.GetEnvironmentVariable("PCC_LANG");   // used by the developer check
    if (v == null && Store) v = Setting("Lang");
    using (var k = Registry.CurrentUser.OpenSubKey(@"Software\PC Cleaner")) if (v == null && k != null) v = k.GetValue("Lang") as string;
    if (v != null && Regex.IsMatch(v, "^[a-z]{2}(-[A-Za-z]{2,4})?$")) return v;
    using (var k = Registry.CurrentUser.OpenSubKey(@"Control Panel\International\User Profile")) {
      var set = k == null ? null : k.GetValue("Languages") as string[];
      return (set ?? new[] { System.Globalization.CultureInfo.CurrentUICulture.Name }).Any(x => x.StartsWith("ar")) ? "ar" : "en";
    }
  }
  static MessageBoxOptions Rtl(bool ar) { return ar ? MessageBoxOptions.RtlReading | MessageBoxOptions.RightAlign : 0; }

  // App.ps1, Engine.ps1, MainWindow.xaml and lang/*.json are stored inside the program.
  static string[] Parts() { return Assembly.GetExecutingAssembly().GetManifestResourceNames(); }
  static void Extract(string dir) {
    Directory.CreateDirectory(Path.Combine(dir, "lang"));
    foreach (var n in Parts()) using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream(n)) using (var f = File.Create(Path.Combine(dir, n.Replace('/', '\\')))) s.CopyTo(f);
  }
  static void Install(string me, bool ar) {
    Directory.CreateDirectory(Dir);
    bool closed = CloseOthers();
    // Written as new content: a plain copy keeps the browser's "from the internet" mark, and Windows would ask again at every start.
    byte[] program = File.ReadAllBytes(me); if (File.Exists(Exe) && closed) Remove(Exe);
    // Windows or an antivirus may hold the file for a moment after the program closes.
    for (int i = 0; ; i++) {
      try { if (closed) { File.WriteAllBytes(Exe, program); break; } } catch (IOException) { } catch (UnauthorizedAccessException) { }
      if (!closed || i >= 40) throw new IOException(ar ? "البرنامج ما زال مفتوحًا. أغلقه ثم افتح ملف التثبيت مرة أخرى." : "PC Cleaner is still open. Close it, then open the installer again.");
      Thread.Sleep(250);
    }
    // Left by previous versions. Docker backups stay where they are.
    foreach (var old in new[] { "Scan.cs", "Mft.cs", "MftScan.ps1" }) Remove(Path.Combine(UserDir, old));
    if (Admin) foreach (var old in new[] { "App.ps1", "Engine.ps1", "PC Cleaner.exe" }) Remove(Path.Combine(UserDir, old));
    dynamic sh = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
    foreach (var folder in new[] { Environment.SpecialFolder.DesktopDirectory, Environment.SpecialFolder.Programs }) {
      dynamic l = sh.CreateShortcut(Path.Combine(Environment.GetFolderPath(folder), "PC Cleaner.lnk"));
      l.TargetPath = Exe; l.Arguments = ""; l.WorkingDirectory = Dir; l.IconLocation = Exe + ",0"; l.Save();
    }
    // Listed under Settings > Apps, like any other program.
    using (var k = (Admin ? Registry.LocalMachine : Registry.CurrentUser).CreateSubKey(UninstallKey)) {
      k.SetValue("DisplayName", "PC Cleaner"); k.SetValue("DisplayVersion", Version); k.SetValue("Publisher", "Mohamed Elimam"); k.SetValue("DisplayIcon", Exe);
      k.SetValue("InstallLocation", Dir); k.SetValue("URLInfoAbout", "https://github.com/med-elimam/PC-Cleaner"); k.SetValue("EstimatedSize", (int)(new FileInfo(Exe).Length / 1024));
      k.SetValue("UninstallString", "\"" + Exe + "\" /uninstall"); k.SetValue("QuietUninstallString", "\"" + Exe + "\" /uninstall /quiet"); k.SetValue("NoModify", 1); k.SetValue("NoRepair", 1);
    }
  }
  // Asks again while it waits, because a program that is just opening has no window to close yet.
  static bool CloseOthers() {
    bool all = true;
    foreach (var p in Process.GetProcessesByName("PC Cleaner")) if (p.Id != Process.GetCurrentProcess().Id) {
      int i = 0; while (i++ < 30 && !p.HasExited) { p.Refresh(); p.CloseMainWindow(); p.WaitForExit(500); }
      all &= p.HasExited;
    }
    return all;
  }
  // Removes only what Install and Extract created. Docker backups stay.
  static void Uninstall() {
    CloseOthers();
    foreach (var folder in new[] { Environment.SpecialFolder.DesktopDirectory, Environment.SpecialFolder.Programs }) Remove(Path.Combine(Environment.GetFolderPath(folder), "PC Cleaner.lnk"));
    using (var p = Process.Start(new ProcessStartInfo("schtasks.exe", "/delete /tn \"PC Cleaner weekly check\" /f") { UseShellExecute = false, CreateNoWindow = true })) p.WaitForExit(10000);
    (Admin ? Registry.LocalMachine : Registry.CurrentUser).DeleteSubKeyTree(UninstallKey, false); Registry.CurrentUser.DeleteSubKeyTree(@"Software\PC Cleaner", false);
    foreach (var n in Parts()) Remove(Path.Combine(Dir, n.Replace('/', '\\')));
    // The program cannot delete itself while it runs. rd without /s removes a folder only if it is empty.
    string cmd = "/d /c ping -n 3 127.0.0.1 >nul & del /f /q \"" + Exe + "\" & rd \"" + Path.Combine(Dir, "lang") + "\" & rd \"" + Dir + "\"";
    Process.Start(new ProcessStartInfo("cmd.exe", cmd) { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Environment.SystemDirectory });
  }
  static void Remove(string file) { try { File.Delete(file); } catch { } }
  static Form Splash(bool ar) {
    var f = new Form { FormBorderStyle = FormBorderStyle.None, StartPosition = FormStartPosition.CenterScreen, Size = new Size(320, 90), BackColor = Color.White, ShowInTaskbar = false, TopMost = true };
    f.Controls.Add(new Label { Text = ar ? "جارٍ فتح PC Cleaner..." : "Opening PC Cleaner...", Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter, Font = new Font("Segoe UI", 12), RightToLeft = ar ? RightToLeft.Yes : RightToLeft.No });
    f.Show(); Application.DoEvents(); return f;
  }
}
