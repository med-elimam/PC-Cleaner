using System; using System.Collections.Generic; using System.IO; using System.Linq;
using System.Runtime.InteropServices; using System.Threading; using System.Threading.Tasks;

public class Row { public string Name {get;set;} public string Size {get;set;} public string Info {get;set;} public string Path {get;set;}
  public long Bytes {get;set;} public bool On {get;set;} public bool CanPick {get;set;} public object Tag {get;set;} }
public class Node { public string Name, Path; public long Size; public bool IsDir; public List<Node> Kids = new List<Node>(); }
public class Entry { public string Name, Path; public long Size; public bool IsDir, Link; public DateTime Written, Created; }

public static class Native {
  [DllImport("dwmapi")] static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int n);
  public static void DarkTitle(IntPtr h) { int on = 1; if (DwmSetWindowAttribute(h, 20, ref on, 4) != 0) DwmSetWindowAttribute(h, 19, ref on, 4); }   // 19: early Windows 10
}

// Reads folders straight from Windows: fast, copes with long paths and odd names, never follows links.
public static class PcWalk {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  struct FD { public uint Attr; public uint cLo, cHi, aLo, aHi, wLo, wHi; public uint SizeHi, SizeLo, R0, R1;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string Alt; }
  [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern IntPtr FindFirstFileExW(string n, int level, out FD d, int op, IntPtr f, int flags);
  [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool FindNextFileW(IntPtr h, out FD d);
  [DllImport("kernel32")] static extern bool FindClose(IntPtr h);
  [DllImport("psapi")] static extern bool EmptyWorkingSet(IntPtr h);
  [DllImport("kernel32")] static extern IntPtr OpenProcess(uint a, bool i, int pid);
  [DllImport("kernel32")] static extern bool CloseHandle(IntPtr h);

  public static long Count;   // files seen so far, for progress

  static DateTime T(uint lo, uint hi) { try { return DateTime.FromFileTime(((long)hi << 32) | lo); } catch { return DateTime.MaxValue; } }
  static string J(string d, string n) { return d.EndsWith("\\") ? d + n : d + "\\" + n; }

  [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern uint GetFileAttributesW(string n);
  [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool SetFileAttributesW(string n, uint a);
  [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool DeleteFileW(string n);
  // 0 = missing, 1 = file, 2 = folder. Exact name, so odd names (trailing space or dot) are not mistaken for another item.
  public static int Kind(string path) { uint a = GetFileAttributesW("\\\\?\\" + path); return a == 0xFFFFFFFF ? 0 : (a & 0x10) != 0 ? 2 : 1; }
  public static bool DeleteFile(string path) { string p = "\\\\?\\" + path; SetFileAttributesW(p, 0x80); return DeleteFileW(p); }
  public static long FileSize(string path) { FD d; IntPtr h = FindFirstFileExW("\\\\?\\" + path, 1, out d, 0, IntPtr.Zero, 0); if (h == new IntPtr(-1)) return 0; FindClose(h); return (d.Attr & 0x401000) != 0 ? 0 : ((long)d.SizeHi << 32) | d.SizeLo; }

  public static List<Entry> List(string dir) {
    var r = new List<Entry>(); FD d;
    IntPtr h = FindFirstFileExW("\\\\?\\" + J(dir, "*"), 1, out d, 0, IntPtr.Zero, 2);
    if (h == new IntPtr(-1)) return r;
    try { do {
      if (d.Name == "." || d.Name == "..") continue;
      bool isDir = (d.Attr & 0x10) != 0;
      bool cloud = (d.Attr & 0x401000) != 0;                        // online-only file: takes no disk space
      r.Add(new Entry { Name = d.Name, Path = J(dir, d.Name), IsDir = isDir, Link = isDir && (d.Attr & 0x400) != 0,
        Size = isDir || cloud ? 0 : ((long)d.SizeHi << 32) | d.SizeLo, Written = T(d.wLo, d.wHi), Created = T(d.cLo, d.cHi) });
    } while (FindNextFileW(h, out d)); } finally { FindClose(h); }
    return r;
  }
  public static long Size(string root) {
    long t = 0; var st = new Stack<string>(); st.Push(root);
    while (st.Count > 0) foreach (var e in List(st.Pop())) { if (e.IsDir) { if (!e.Link) st.Push(e.Path); } else t += e.Size; }
    return t;
  }
  public static long SizeMany(string[] paths) {
    long t = 0; ThreadPool.SetMinThreads(12, 12);
    Parallel.ForEach(paths, new ParallelOptions { MaxDegreeOfParallelism = 12 }, p => { int k = Kind(p); Interlocked.Add(ref t, k == 2 ? Size(p) : k == 1 ? FileSize(p) : 0); });
    return t;
  }
  public static List<Entry> Old(string root, DateTime limit) {
    var r = new List<Entry>(); var st = new Stack<string>(); st.Push(root);
    while (st.Count > 0) foreach (var e in List(st.Pop())) {
      if (e.IsDir) { if (!e.Link) st.Push(e.Path); }
      else if (e.Written < limit && e.Created < limit) r.Add(e);
    }
    return r;
  }
  // Rebuildable folders: node_modules/.next beside package.json, bin/obj beside *.csproj.
  // Only where no file directly in the project folder changed after the limit. top-level dot folders and AppData are skipped if skipHidden.
  public static List<string> BuildDirs(string root, DateTime limit, bool skipHidden) {
    var r = new List<string>(); var st = new Stack<string>(); st.Push(root); bool first = true;
    while (st.Count > 0) {
      var all = List(st.Pop()); bool js = false, net = false, fresh = false;
      foreach (var e in all) if (!e.IsDir) {
        if (e.Name == "package.json") js = true;
        if (e.Name.EndsWith(".csproj", StringComparison.OrdinalIgnoreCase)) net = true;
        if (e.Written > limit) fresh = true;
      }
      foreach (var e in all) {
        if (!e.IsDir || e.Link || e.Name == ".git") continue;
        if (first && skipHidden && (e.Name.StartsWith(".") || e.Name == "AppData")) continue;
        bool hit = (js && (e.Name == "node_modules" || e.Name == ".next")) || (net && (e.Name == "bin" || e.Name == "obj"));
        if (hit) { if (!fresh) r.Add(e.Path); } else if (e.Name != "node_modules") st.Push(e.Path);
      }
      first = false;
    }
    return r;
  }
  // Whole-disk scan: many threads share one list of folders, because the wait is for the disk, not the processor.
  // Keeps folders/files of at least min bytes in the tree.
  public static Node Tree(string root, long min) { return Tree(root, min, null); }
  // skip: a folder that is left out, by full path.
  public static Node Tree(string root, long min, string skip) {
    Count = 0; var top = new Node { Name = root, Path = root, IsDir = true };
    var work = new System.Collections.Concurrent.ConcurrentStack<Node>(); work.Push(top); int pending = 1;
    var threads = new Thread[24];
    for (int t = 0; t < threads.Length; t++) {
      threads[t] = new Thread(() => {
        Node n;
        while (Volatile.Read(ref pending) > 0) {
          if (!work.TryPop(out n)) { Thread.Sleep(1); continue; }
          try {
            int files = 0;
            foreach (var e in List(n.Path)) {
              if (e.IsDir) { if (!e.Link && !String.Equals(e.Path, skip, StringComparison.OrdinalIgnoreCase)) { var k = new Node { Name = e.Name, Path = e.Path, IsDir = true }; n.Kids.Add(k); Interlocked.Increment(ref pending); work.Push(k); } continue; }
              files++; n.Size += e.Size;
              if (e.Size >= min) n.Kids.Add(new Node { Name = e.Name, Path = e.Path, Size = e.Size });
            }
            Interlocked.Add(ref Count, files);
          } catch { } finally { Interlocked.Decrement(ref pending); }
        }
      }) { IsBackground = true, Priority = ThreadPriority.BelowNormal };
      threads[t].Start();
    }
    foreach (var t in threads) t.Join();
    // Add sizes up from the deepest folders.
    var order = new List<Node>(); var st = new Stack<Node>(); st.Push(top);
    while (st.Count > 0) { var n = st.Pop(); order.Add(n); foreach (var k in n.Kids) if (k.IsDir) st.Push(k); }
    for (int i = order.Count - 1; i >= 0; i--) {
      var n = order[i]; foreach (var k in n.Kids) if (k.IsDir) n.Size += k.Size;
      n.Kids = n.Kids.Where(k => k.Size >= min).OrderByDescending(k => k.Size).ToList();
    }
    return top;
  }
  // Loads the result file written by Mft.Scan. Returns null if it is incomplete.
  public static Node Load(string file, string root) {
    var lines = File.ReadAllLines(file); if (lines.Length < 3 || !lines[0].StartsWith("MFT1\t") || lines[lines.Length - 1] != "END") return null;
    Count = long.Parse(lines[0].Split('\t')[1]); var path = new List<Node>();
    for (int i = 1; i < lines.Length - 1; i++) {
      var c = lines[i].Split(new[] { '\t' }, 4); int d = int.Parse(c[0]);
      var n = new Node { Size = long.Parse(c[1]), IsDir = c[2] == "D", Name = d == 0 ? root : c[3] };
      if (d > 0) { n.Path = J(path[d - 1].Path, c[3]); path[d - 1].Kids.Add(n); } else n.Path = root;
      if (path.Count > d) path.RemoveRange(d, path.Count - d); path.Add(n);
    }
    var st = new Stack<Node>(); st.Push(path[0]);
    while (st.Count > 0) { var n = st.Pop(); n.Kids.Sort((a, b) => b.Size.CompareTo(a.Size)); foreach (var k in n.Kids) st.Push(k); }
    return path[0];
  }
  public static List<Node> BigFiles(Node root, int top) {
    var r = new List<Node>(); var st = new Stack<Node>(); st.Push(root);
    while (st.Count > 0) foreach (var k in st.Pop().Kids) { if (k.IsDir) st.Push(k); else r.Add(k); }
    return r.OrderByDescending(x => x.Size).Take(top).ToList();
  }
  [StructLayout(LayoutKind.Sequential)] struct MS { public uint Len, Load; public ulong Total, Avail, a, b, c, d, e; }
  [DllImport("kernel32")] static extern bool GlobalMemoryStatusEx(ref MS m);
  public static long[] Memory() { var m = new MS(); m.Len = (uint)Marshal.SizeOf(typeof(MS)); GlobalMemoryStatusEx(ref m); return new[] { (long)m.Total, (long)m.Avail }; }
  // Asks Windows to take back memory pages that programs are not using right now. Closes nothing.
  public static int TrimMemory() {
    int n = 0;
    foreach (var p in System.Diagnostics.Process.GetProcesses()) {
      if (p.Id == System.Diagnostics.Process.GetCurrentProcess().Id) continue;
      IntPtr h = OpenProcess(0x0500, false, p.Id); if (h == IntPtr.Zero) continue;
      if (EmptyWorkingSet(h)) n++; CloseHandle(h);
    }
    return n;
  }
}
