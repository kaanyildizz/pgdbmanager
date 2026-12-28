//! Where an admin's or a Linux user's password is typed: a small window of this program's own, not the page.
//! What is typed into the page passes through the browser, which keeps copies of it in the memory of four
//! processes until the program ends. From here it goes straight into a `Gizli`.
use crate::{Gizli, R};
use std::{
    ffi::c_void,
    sync::{
        atomic::{AtomicIsize, Ordering::Relaxed},
        Mutex,
    },
};

/// The main window; the question stands in front of it and blocks it.
pub static PENCERE: AtomicIsize = AtomicIsize::new(0);
/// One question at a time. Holds the last admin name, which is offered again.
static AD: Mutex<String> = Mutex::new(String::new());

#[link(name = "user32")]
extern "system" {
    fn DialogBoxIndirectParamW(inst: isize, t: *const u32, owner: isize, f: Proc, p: isize) -> isize;
    fn EndDialog(d: isize, r: isize) -> i32;
    fn GetDlgItem(d: isize, id: i32) -> isize;
    fn GetDlgItemTextW(d: isize, id: i32, s: *mut u16, n: i32) -> u32;
    fn SetDlgItemTextW(d: isize, id: i32, s: *const u16) -> i32;
    fn SendDlgItemMessageW(d: isize, id: i32, m: u32, w: usize, l: isize) -> isize;
    fn SetFocus(h: isize) -> isize;
    fn GetWindowLongPtrW(h: isize, i: i32) -> isize;
    fn SetWindowLongPtrW(h: isize, i: i32, v: isize) -> isize;
}
#[link(name = "kernel32")]
extern "system" {
    fn GetModuleHandleW(n: *const c_void) -> isize;
}
type Proc = unsafe extern "system" fn(isize, u32, usize, isize) -> isize;

const KULLANICI: i32 = 11;
const PAROLA: i32 = 12;
const EN_UZUN: usize = 1000;

struct Soru {
    /// empty: the name is known, only the password is asked for
    ad: Option<String>,
    parola: Option<Gizli>,
}
fn genis(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}
/// Buffers come from the heap, which is wiped when freed (see gizli).
unsafe fn oku(d: isize, id: i32) -> String {
    let mut b = vec![0u16; EN_UZUN + 1];
    let n = GetDlgItemTextW(d, id, b.as_mut_ptr(), b.len() as i32) as usize;
    String::from_utf16_lossy(&b[..n])
}
unsafe extern "system" fn olay(d: isize, m: u32, w: usize, l: isize) -> isize {
    const ISARET: i32 = 16; // DWLP_USER
    match m {
        // WM_INITDIALOG
        0x110 => {
            SetWindowLongPtrW(d, ISARET, l);
            for id in [KULLANICI, PAROLA] {
                SendDlgItemMessageW(d, id, 0xC5, EN_UZUN, 0); // EM_LIMITTEXT
            }
            SetFocus(GetDlgItem(d, PAROLA));
            0
        }
        // WM_COMMAND: OK, or Cancel, Esc and the close button
        0x111 if w & 0xFFFF == 1 => {
            // SAFETY: the pointer given to DialogBoxIndirectParamW, whose caller waits until this window is gone
            let s = &mut *(GetWindowLongPtrW(d, ISARET) as *mut Soru);
            let p = oku(d, PAROLA);
            if p.is_empty() {
                SetFocus(GetDlgItem(d, PAROLA));
                return 1;
            }
            if s.ad.is_some() {
                s.ad = Some(oku(d, KULLANICI).trim().to_string());
            }
            s.parola = Some(Gizli::new(&p));
            // the field's own buffer and its undo copy
            SetDlgItemTextW(d, PAROLA, genis(&"*".repeat(p.encode_utf16().count())).as_ptr());
            SendDlgItemMessageW(d, PAROLA, 0xCD, 0, 0); // EM_EMPTYUNDOBUFFER
            EndDialog(d, 1);
            1
        }
        0x111 if w & 0xFFFF == 2 => {
            EndDialog(d, 0);
            1
        }
        _ => 0,
    }
}

/// DLGTEMPLATEEX: 16 bit words, each control on a 32 bit boundary.
struct Sablon(Vec<u16>);
impl Sablon {
    fn d(&mut self, v: u32) {
        self.0.extend([v as u16, (v >> 16) as u16]);
    }
    fn parca(&mut self, sinif: u16, stil: u32, id: i32, yer: [u16; 4], yazi: &str) {
        self.0.resize(self.0.len().next_multiple_of(2), 0);
        self.d(0);
        self.d(0);
        self.d(0x5000_0000 | stil); // WS_CHILD | WS_VISIBLE
        self.0.extend(yer);
        self.d(id as u32);
        self.0.extend([0xFFFF, sinif]);
        self.0.extend(genis(yazi));
        self.0.push(0);
    }
}
fn sablon(baslik: &str, metin: &str, ad: Option<&str>) -> Vec<u32> {
    const DUGME: u16 = 0x80;
    const KUTU: u16 = 0x81;
    const YAZI: u16 = 0x82;
    const SEKME: u32 = 0x1_0000; // WS_TABSTOP
    const G: u16 = 250;
    let satir = metin.lines().map(|l| 1 + l.chars().count() as u16 / 58).sum::<u16>() * 9;
    let mut s = Sablon(vec![1, 0xFFFF]);
    s.d(0);
    s.d(0);
    // WS_POPUP | WS_CAPTION | WS_SYSMENU | DS_MODALFRAME | DS_SETFONT | DS_CENTER | DS_SETFOREGROUND
    s.d(0x80C8_0000 | 0x80 | 0x40 | 0x800 | 0x200);
    let (mut y, bas) = (10 + satir + 6, s.0.len());
    s.0.extend([if ad.is_some() { 7 } else { 5 }, 0, 0, G, 0, 0, 0]);
    s.0.extend(genis(baslik));
    s.0.extend([9, 400, 0x0100]); // size, weight, any character set
    s.0.extend(genis("Segoe UI"));
    s.parca(YAZI, 0x80, 10, [10, 10, G - 20, satir], metin); // SS_NOPREFIX
    if let Some(ad) = ad {
        s.parca(YAZI, 0, -1, [10, y + 2, 70, 9], "Kullanıcı adı");
        s.parca(KUTU, 0x80_0080 | SEKME, KULLANICI, [84, y, G - 94, 13], ad); // WS_BORDER | ES_AUTOHSCROLL
        y += 18;
    }
    s.parca(YAZI, 0, -1, [10, y + 2, 70, 9], "Parola");
    s.parca(KUTU, 0x80_00A0 | SEKME, PAROLA, [84, y, G - 94, 13], ""); // and ES_PASSWORD
    y += 24;
    s.parca(DUGME, 1 | SEKME, 1, [G - 118, y, 52, 14], "Tamam");
    s.parca(DUGME, SEKME, 2, [G - 62, y, 52, 14], "Vazgeç");
    s.0[bas + 4] = y + 22;
    s.0.push(0);
    s.0.as_chunks::<2>().0.iter().map(|x| u32::from(x[0]) | u32::from(x[1]) << 16).collect()
}

/// Asks and waits. `ad`: ask for a user name too. None = the user closed the window.
pub async fn sor(baslik: &'static str, metin: String, ad: bool) -> R<Option<(String, Gizli)>> {
    let cevap = tokio::task::spawn_blocking(move || {
        let mut son = AD.lock().unwrap_or_else(|e| e.into_inner());
        if son.is_empty() {
            *son = "postgres".into();
        }
        let t = sablon(baslik, &metin, ad.then_some(son.as_str()));
        let mut s = Soru { ad: ad.then(String::new), parola: None };
        // SAFETY: template and answer live until the call returns, which is when the window is gone
        let r = unsafe { DialogBoxIndirectParamW(GetModuleHandleW(std::ptr::null()), t.as_ptr(), PENCERE.load(Relaxed), olay, (&raw mut s) as isize) };
        if r < 0 {
            return Err(format!("Parola penceresi açılamadı: {}", std::io::Error::last_os_error()));
        }
        let ad = s.ad.unwrap_or_default();
        if !ad.is_empty() && s.parola.is_some() {
            son.clone_from(&ad);
        }
        Ok(s.parola.map(|p| (ad, p)))
    });
    Ok(cevap.await.map_err(|e| e.to_string())??)
}
