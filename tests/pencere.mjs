// Answers the program's own password window, as a person would. The page can not do it: it never sees that window.
import { spawn } from 'child_process'; import readline from 'readline';
const cs = `using System; using System.Text; using System.Threading; using System.Runtime.InteropServices;
public static class P {
  delegate bool E(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(E e, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr h, int id);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, string l);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, StringBuilder l);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  static string Oku(IntPtr h) { var s = new StringBuilder(2000); SendMessage(h, 0xD, (IntPtr)2000, s); return s.ToString(); }
  public static string Yanitla(uint pid, string ad, string parola, bool tamam) {
    IntPtr d = IntPtr.Zero;
    for (int i = 0; i < 400 && d == IntPtr.Zero; i++) {
      EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); var c = new StringBuilder(99); GetClassName(h, c, 99); if (p == pid && c.ToString() == "#32770" && IsWindowVisible(h)) d = h; return true; }, IntPtr.Zero);
      if (d == IntPtr.Zero) Thread.Sleep(25);
    }
    if (d == IntPtr.Zero) return "PENCERE YOK";
    var once = Oku(GetDlgItem(d, 11)); if (ad != "") SendMessage(GetDlgItem(d, 11), 0xC, IntPtr.Zero, ad);
    SendMessage(GetDlgItem(d, 12), 0xC, IntPtr.Zero, parola);
    var r = Oku(d) + "|" + Oku(GetDlgItem(d, 10)) + "|" + once + "|" + Oku(GetDlgItem(d, 12));
    PostMessage(d, 0x111, (IntPtr)(tamam ? 1 : 2), IntPtr.Zero);
    for (int i = 0; i < 200 && IsWindow(d); i++) Thread.Sleep(10);
    return r;
  }
}`;
const b64 = s => Buffer.from(s).toString('base64');
const ps = spawn('powershell', ['-NoProfile', '-Command', `$ErrorActionPreference='Stop'; Add-Type -TypeDefinition ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($env:KOD)));
  while (($l = [Console]::In.ReadLine()) -ne $null) { $a = $l.Split(' ') | % { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($_)) }; $r = [P]::Yanitla([uint32]$env:APP_TEST, $a[0], $a[1], $a[2] -eq '1'); [Console]::Out.WriteLine([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($r))) }`],
  { env: { ...process.env, KOD: b64(cs) }, stdio: ['pipe', 'pipe', 'inherit'] });
const bekleyen = []; readline.createInterface({ input: ps.stdout }).on('line', l => bekleyen.shift()?.(Buffer.from(l, 'base64').toString()));
/** Gives the next question this answer. Resolves to "title|text|name offered|what another program reads in the password field". */
export const yanitla = (ad, parola, tamam = true) => new Promise(r => { bekleyen.push(r); ps.stdin.write([ad, parola, tamam ? '1' : '0'].map(b64).join(' ') + '\n'); });
export const kapat = () => ps.stdin.end();
