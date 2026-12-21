using System; using System.Collections.Generic; using System.IO; using System.Runtime.InteropServices; using System.Text;
using Microsoft.Win32.SafeHandles;

// Reads the NTFS file index ($MFT) directly, read-only. Needs administrator rights.
public static class Mft {
  [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern SafeFileHandle CreateFileW(string n, uint access, int share, IntPtr sec, int disp, int flags, IntPtr t);
  static ushort U16(byte[] b, int o) { return BitConverter.ToUInt16(b, o); }
  static uint U32(byte[] b, int o) { return BitConverter.ToUInt32(b, o); }
  static long I64(byte[] b, int o) { return BitConverter.ToInt64(b, o); }
  struct Run { public long Lcn, Len; }

  static FileStream vol; static int cluster, rec, sector;
  static void ReadAt(long pos, byte[] buf, int off, int n) { vol.Position = pos; while (n > 0) { int r = vol.Read(buf, off, n); if (r <= 0) throw new IOException("read"); off += r; n -= r; } }

  // Restores the two check bytes NTFS keeps at the end of every sector.
  static bool Fix(byte[] b, int o) {
    if (U32(b, o) != 0x454C4946) return false;                       // "FILE"
    int ua = U16(b, o + 4), cnt = U16(b, o + 6); if (cnt < 2 || ua + cnt * 2 > rec) return false;
    int step = rec / (cnt - 1); ushort tag = U16(b, o + ua);
    for (int i = 1; i < cnt; i++) { int e = o + i * step - 2; if (U16(b, e) != tag) return false; b[e] = b[o + ua + i * 2]; b[e + 1] = b[o + ua + i * 2 + 1]; }
    return true;
  }
  static void Runs(byte[] b, int a, List<Run> list) {
    int p = a + U16(b, a + 0x20), end = a + (int)U32(b, a + 4); long lcn = 0;
    while (p < end && b[p] != 0) {
      int ls = b[p] & 15, os = b[p] >> 4; p++; long len = 0, off = 0;
      for (int i = 0; i < ls; i++) len |= (long)b[p + i] << (8 * i); p += ls;
      for (int i = 0; i < os; i++) off |= (long)b[p + i] << (8 * i);
      if (os > 0 && os < 8 && (b[p + os - 1] & 0x80) != 0) off |= -1L << (8 * os); p += os;
      lcn += off; list.Add(new Run { Lcn = lcn, Len = len });
    }
  }
  // Finds where the index itself lives on disk, including when it is split across several records.
  static List<Run> MftRuns(long mftPos, out long size) {
    var b = new byte[rec]; ReadAt(mftPos, b, 0, rec); if (!Fix(b, 0)) throw new IOException("mft0");
    var runs = new List<Run>(); size = 0; int list = -1;
    for (int a = U16(b, 0x14); U32(b, a) != 0xFFFFFFFF; a += (int)U32(b, a + 4)) {
      if (U32(b, a) == 0x20) list = a;
      if (U32(b, a) == 0x80 && b[a + 9] == 0) { size = I64(b, a + 0x30); Runs(b, a, runs); }
    }
    if (list >= 0) {
      byte[] L;
      if (b[list + 8] == 0) { L = new byte[U32(b, list + 0x10)]; Array.Copy(b, list + U16(b, list + 0x14), L, 0, L.Length); }
      else { var lr = new List<Run>(); Runs(b, list, lr); int len = (int)I64(b, list + 0x30); L = new byte[((len / cluster) + 1) * cluster]; int at = 0; foreach (var r in lr) { int n = (int)(r.Len * cluster); if (at + n > L.Length) n = L.Length - at; ReadAt(r.Lcn * cluster, L, at, n); at += n; } Array.Resize(ref L, len); }
      var seen = new HashSet<long> { 0 };
      for (int p = 0; p + 0x18 <= L.Length && U16(L, p + 4) > 0; p += U16(L, p + 4)) {
        long r = I64(L, p + 0x10) & 0xFFFFFFFFFFFF; if (U32(L, p) != 0x80 || !seen.Add(r)) continue;
        var x = new byte[rec]; ReadAt(Where(runs, r * rec), x, 0, rec); if (!Fix(x, 0)) throw new IOException("ext");
        for (int a = U16(x, 0x14); U32(x, a) != 0xFFFFFFFF; a += (int)U32(x, a + 4)) if (U32(x, a) == 0x80 && x[a + 9] == 0) Runs(x, a, runs);
      }
    }
    long have = 0; foreach (var r in runs) have += r.Len * cluster; if (size <= 0 || have < size) throw new IOException("runs");
    return runs;
  }
  static long Where(List<Run> runs, long off) { foreach (var r in runs) { long n = r.Len * cluster; if (off < n) return r.Lcn * cluster + off; off -= n; } throw new IOException("offset"); }

  // Writes one line per folder/file of at least min bytes: depth, size, D or F, name. Parents come before children.
  public static string Scan(char drive, long min, string outFile) {
    var h = CreateFileW("\\\\.\\" + drive + ":", 0x80000000, 7, IntPtr.Zero, 3, 0, IntPtr.Zero);
    if (h.IsInvalid) throw new IOException("open " + Marshal.GetLastWin32Error());
    using (vol = new FileStream(h, FileAccess.Read, 1)) {
      var bs = new byte[4096]; ReadAt(0, bs, 0, 4096); if (Encoding.ASCII.GetString(bs, 3, 4) != "NTFS") throw new IOException("not NTFS");
      sector = U16(bs, 0x0B); int spc = bs[0x0D]; if (spc > 0x80) spc = 1 << (256 - spc); cluster = sector * spc;
      sbyte cr = (sbyte)bs[0x40]; rec = cr < 0 ? 1 << -cr : cr * cluster;
      long total; var runs = MftRuns(I64(bs, 0x30) * cluster, out total);
      int n = (int)(total / rec); var size = new long[n]; var parent = new int[n]; var name = new string[n]; var dir = new bool[n]; int files = 0;
      int chunk = Math.Max(4 << 20, cluster); chunk -= chunk % Math.Max(cluster, rec); var buf = new byte[chunk]; long idx = 0;
      foreach (var r in runs) for (long done = 0, len = r.Len * cluster; done < len && idx < n; ) {
        int take = (int)Math.Min(chunk, len - done); ReadAt(r.Lcn * cluster + done, buf, 0, take); done += take;
        for (int o = 0; o + rec <= take && idx < n; o += rec, idx++) {
          if (!Fix(buf, o)) continue; int fl = U16(buf, o + 0x16); if ((fl & 1) == 0) continue;
          long bref = I64(buf, o + 0x20) & 0xFFFFFFFFFFFF; int id = bref == 0 ? (int)idx : (int)bref; if (id >= n) continue;
          if (bref == 0) { dir[id] = (fl & 2) != 0; files++; }
          int a = o + U16(buf, o + 0x14), end = o + rec;
          while (a + 16 <= end && U32(buf, a) != 0xFFFFFFFF) {
            uint type = U32(buf, a); int al = (int)U32(buf, a + 4); if (al < 16 || a + al > end) break;
            if (type == 0x30 && buf[a + 8] == 0) {
              int c = a + U16(buf, a + 0x14); byte ns = buf[c + 0x41];
              if (ns != 2 && name[id] == null) { name[id] = Encoding.Unicode.GetString(buf, c + 0x42, buf[c + 0x40] * 2); parent[id] = (int)(I64(buf, c) & 0xFFFFFFFFFFFF); }
            } else if (buf[a + 8] != 0 && I64(buf, a + 0x10) == 0) {
              bool sparse = (U16(buf, a + 0x0C) & 0x8001) != 0 && U16(buf, a + 0x22) != 0;   // space really used on disk
              if (id != 8 || buf[a + 9] == 0) size[id] += sparse ? I64(buf, a + 0x40) : I64(buf, a + 0x28);
            }
            a += al;
          }
        }
      }
      var sum = new long[n];
      for (int i = 0; i < n; i++) if (size[i] > 0 && name[i] != null) { int p = i, g = 0; while (true) { sum[p] += size[i]; if (p == 5 || g++ > 400) break; int q = parent[p]; if (q < 0 || q >= n || name[q] == null) break; p = q; } }
      var kids = new Dictionary<int, List<int>>();
      for (int i = 0; i < n; i++) if (i != 5 && sum[i] >= min && name[i] != null) { List<int> l; if (!kids.TryGetValue(parent[i], out l)) kids[parent[i]] = l = new List<int>(); l.Add(i); }
      using (var w = new StreamWriter(outFile, false, new UTF8Encoding(false))) {
        w.WriteLine("MFT1\t" + files); var st = new Stack<int[]>(); st.Push(new[] { 5, 0 });
        while (st.Count > 0) {
          var t = st.Pop(); w.WriteLine(t[1] + "\t" + sum[t[0]] + "\t" + (dir[t[0]] ? "D" : "F") + "\t" + name[t[0]]);
          List<int> l; if (dir[t[0]] && t[1] < 400 && kids.TryGetValue(t[0], out l)) foreach (int k in l) st.Push(new[] { k, t[1] + 1 });
        }
        w.WriteLine("END");
      }
      return files.ToString();
    }
  }
}
