using System; using System.Diagnostics; using System.Drawing; using System.IO; using System.Linq; using System.Reflection;
using System.Management.Automation; using System.Management.Automation.Runspaces; using System.Text.RegularExpressions; using System.Threading; using System.Windows.Forms;
using Microsoft.Win32;

// One file: installs itself on first run, then hosts the interface in its own process.
static class Launcher {
  // With administrator rights the program lives in Program Files, where other programs cannot alter it.
  static readonly bool Admin = new System.Security.Principal.WindowsPrincipal(System.Security.Principal.WindowsIdentity.GetCurrent()).IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator);
  static readonly string UserDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "PC-Cleaner");
  static readonly string Dir = Admin ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "PC Cleaner") : UserDir;
  static readonly string Exe = Path.Combine(Dir, "PC Cleaner.exe");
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
    if (a.Contains("-Watch")) { var d = new DriveInfo(Environment.GetEnvironmentVariable("SystemDrive")); if ((double)d.AvailableFreeSpace / d.TotalSize >= 0.15) return 0; }

    bool ar = Lang() == "ar";
    try {
      // /quiet: no questions and no window, for scripts and package managers.
      bool quiet = a.Contains("/quiet");
      if (a.Contains("/uninstall")) {
        string ask = ar ? "إزالة PC Cleaner من هذا الحاسوب؟" : "Remove PC Cleaner from this computer?";
        if (!quiet && MessageBox.Show(ask, "PC Cleaner", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2, Rtl(ar)) != DialogResult.Yes) return 0;
        Uninstall(); return 0;
      }
      string me = Assembly.GetExecutingAssembly().Location; bool test = a.Length >= 2 && a[0] == "-Snapshot";
      if (!test && !String.Equals(me, Exe, StringComparison.OrdinalIgnoreCase)) {
        Install(me); if (!quiet) Process.Start(Exe); return 0;
      }
      bool first = true; Mutex one = test ? null : new Mutex(true, "PC-Cleaner-single", out first);
      if (!first) { MessageBox.Show(ar ? "البرنامج مفتوح بالفعل." : "PC Cleaner is already open.", "PC Cleaner", MessageBoxButtons.OK, MessageBoxIcon.Information, 0, Rtl(ar)); return 0; }
      string dir = test ? Path.GetDirectoryName(me) : Dir; Extract(dir);
      var splash = test ? null : Splash(ar);
      Environment.SetEnvironmentVariable("PSExecutionPolicyPreference", "Bypass");   // this process only
      var iss = InitialSessionState.CreateDefault(); iss.ApartmentState = ApartmentState.STA; iss.ThreadOptions = PSThreadOptions.UseCurrentThread;
      using (var rs = RunspaceFactory.CreateRunspace(iss)) {
        rs.Open(); Runspace.DefaultRunspace = rs; rs.SessionStateProxy.SetVariable("global:AppExe", me); rs.SessionStateProxy.SetVariable("global:Splash", splash); rs.SessionStateProxy.SetVariable("global:IsAdmin", Admin); rs.SessionStateProxy.SetVariable("global:AppVersion", Version);
        while (true) using (var ps = PowerShell.Create()) {
          rs.SessionStateProxy.SetVariable("global:AppLang", Lang()); rs.SessionStateProxy.SetVariable("global:Relaunch", false);
          ps.Runspace = rs; ps.AddCommand(Path.Combine(dir, "App.ps1"));
          if (test) { ps.AddParameter("Snapshot", a[1]); if (a.Length > 2) ps.AddParameter("SnapshotRoot", a[2]); }
          try { ps.Invoke(); } finally { if (test) File.WriteAllLines(a[1] + ".errors", ps.Streams.Error.Select(e => e + " " + e.InvocationInfo.PositionMessage)); }
          if (true.Equals(rs.SessionStateProxy.GetVariable("Relaunch"))) continue;   // the language was changed
          GC.KeepAlive(one); Environment.Exit(0);   // also ends any scan still running
        }
      }
    } catch (Exception e) { MessageBox.Show(e.GetBaseException().Message, "PC Cleaner", MessageBoxButtons.OK, MessageBoxIcon.Error); return 1; }
  }

  // The saved choice, else Arabic when it is one of the languages set up in Windows, else English.
  static string Lang() {
    string v = Environment.GetEnvironmentVariable("PCC_LANG");   // used by the developer check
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
  static void Install(string me) {
    Directory.CreateDirectory(Dir);
    CloseOthers();
    File.Copy(me, Exe, true);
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
  static void CloseOthers() { foreach (var p in Process.GetProcessesByName("PC Cleaner")) if (p.Id != Process.GetCurrentProcess().Id) { p.CloseMainWindow(); p.WaitForExit(8000); } }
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
