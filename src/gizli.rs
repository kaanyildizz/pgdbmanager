//! Secrets. A password is kept encrypted while the program runs, and every copy of it is wiped after use.
//! What the program writes to disk can be read by this Windows user only (DPAPI).
use serde::{Deserialize, Deserializer};
use std::{
    alloc::{GlobalAlloc, Layout, System},
    ffi::c_void,
    io,
    path::Path,
    sync::Arc,
};

/// Freed memory is overwritten first. A password passes through the request, the driver and the TLS code,
/// and none of them wipes its own copies.
struct Silen;
// SAFETY: hands everything to the system allocator; a block is written only while it is still ours
unsafe impl GlobalAlloc for Silen {
    unsafe fn alloc(&self, l: Layout) -> *mut u8 {
        System.alloc(l)
    }
    unsafe fn alloc_zeroed(&self, l: Layout) -> *mut u8 {
        System.alloc_zeroed(l)
    }
    unsafe fn dealloc(&self, p: *mut u8, l: Layout) {
        std::ptr::write_bytes(p, 0, l.size());
        System.dealloc(p, l)
    }
}
#[global_allocator]
static BELLEK: Silen = Silen;

#[repr(C)]
struct Blob {
    len: u32,
    p: *mut u8,
}
#[link(name = "crypt32")]
extern "system" {
    fn CryptProtectMemory(p: *mut c_void, len: u32, flags: u32) -> i32;
    fn CryptUnprotectMemory(p: *mut c_void, len: u32, flags: u32) -> i32;
    fn CryptProtectData(i: *const Blob, name: *const u16, salt: *const Blob, r: *const c_void, ui: *const c_void, flags: u32, o: *mut Blob) -> i32;
    fn CryptUnprotectData(i: *const Blob, name: *mut *mut u16, salt: *const Blob, r: *const c_void, ui: *const c_void, flags: u32, o: *mut Blob) -> i32;
}
#[link(name = "kernel32")]
extern "system" {
    fn LocalFree(p: *mut c_void) -> *mut c_void;
    fn CloseHandle(h: *mut c_void) -> i32;
    fn GetCurrentProcess() -> *mut c_void;
    fn WerSetFlags(f: u32) -> i32;
}
#[link(name = "advapi32")]
extern "system" {
    fn OpenProcessToken(p: *mut c_void, access: u32, t: *mut *mut c_void) -> i32;
    fn GetTokenInformation(t: *mut c_void, class: i32, o: *mut c_void, len: u32, need: *mut u32) -> i32;
    fn ConvertSidToStringSidW(sid: *mut c_void, s: *mut *mut u16) -> i32;
    fn ConvertStringSecurityDescriptorToSecurityDescriptorW(s: *const u16, rev: u32, sd: *mut *mut c_void, len: *mut u32) -> i32;
    fn GetSecurityDescriptorDacl(sd: *mut c_void, has: *mut i32, acl: *mut *mut c_void, def: *mut i32) -> i32;
    fn SetSecurityInfo(h: *mut c_void, kind: i32, what: u32, owner: *mut c_void, group: *mut c_void, dacl: *mut c_void, sacl: *mut c_void) -> u32;
    fn SetNamedSecurityInfoW(n: *const u16, kind: i32, what: u32, owner: *mut c_void, group: *mut c_void, dacl: *mut c_void, sacl: *mut c_void) -> u32;
}
const NO_UI: u32 = 1; // CRYPTPROTECT_UI_FORBIDDEN

/// A password. Encrypted with a key Windows keeps for this process; `ac` gives a copy that is wiped when dropped.
#[derive(Clone)]
pub struct Gizli(Arc<[u8]>);
impl Gizli {
    pub fn new(s: &str) -> Self {
        // length, text, zeros up to the block size the call asks for (16)
        let mut b = Vec::with_capacity((4 + s.len()).next_multiple_of(16));
        b.extend((s.len() as u32).to_le_bytes());
        b.extend(s.as_bytes());
        b.resize(b.capacity().next_multiple_of(16), 0);
        // SAFETY: the buffer is ours and its length is a multiple of 16
        let ok = unsafe { CryptProtectMemory(b.as_mut_ptr().cast(), b.len() as u32, 0) };
        assert!(ok != 0, "CryptProtectMemory");
        Gizli(b.into())
    }
    pub fn ac(&self) -> String {
        let mut b = self.0.to_vec();
        // SAFETY: as above, a copy of what CryptProtectMemory has written
        let ok = unsafe { CryptUnprotectMemory(b.as_mut_ptr().cast(), b.len() as u32, 0) };
        assert!(ok != 0, "CryptUnprotectMemory");
        let n = u32::from_le_bytes([b[0], b[1], b[2], b[3]]) as usize;
        String::from_utf8_lossy(&b[4..4 + n]).into_owned()
    }
}
impl PartialEq for Gizli {
    fn eq(&self, o: &Self) -> bool {
        self.ac() == o.ac()
    }
}
impl<'de> Deserialize<'de> for Gizli {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        Ok(Gizli::new(&String::deserialize(d)?))
    }
}

const YALNIZ: u32 = 0x8000_0004; // DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION: nothing comes from the folder above
fn hata(ok: bool) -> io::Result<()> {
    if ok {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}
fn genis(s: &std::ffi::OsStr) -> Vec<u16> {
    std::os::windows::ffi::OsStrExt::encode_wide(s).chain([0]).collect()
}
/// Turns a list of rights (SDDL) into the form the system calls take.
fn izin(sddl: &str, ver: impl FnOnce(*mut c_void) -> u32) -> io::Result<()> {
    let n = std::ptr::null_mut;
    let (mut sd, mut acl, mut has, mut def) = (n(), n(), 0, 0);
    // SAFETY: `acl` points into `sd`, which Windows makes and which lives until it is given back at the end
    unsafe {
        hata(ConvertStringSecurityDescriptorToSecurityDescriptorW(genis(sddl.as_ref()).as_ptr(), 1, &mut sd, n().cast()) != 0)?;
        let r = hata(GetSecurityDescriptorDacl(sd, &mut has, &mut acl, &mut def) != 0).map(|()| ver(acl));
        LocalFree(sd);
        match r? {
            0 => Ok(()),
            e => Err(io::Error::from_raw_os_error(e as i32)),
        }
    }
}
/// Other programs of the same Windows user may see that the process is there, wait for it and end it: not read
/// its memory, write into it, copy its handles or give themselves these rights back (OW). The system may do all.
pub fn sureci_kapat(h: *mut c_void) -> io::Result<()> {
    let n = std::ptr::null_mut;
    // SAFETY: an open process handle and a list of rights that outlives the call
    izin("D:(A;;0x101001;;;OW)(A;;GA;;;SY)", |acl| unsafe { SetSecurityInfo(h, 6, YALNIZ, n(), n(), acl, n()) })
}
/// The first thing the program does.
pub fn kendini_kapat() -> io::Result<()> {
    // SAFETY: plain calls; the handle is a constant that needs no closing
    unsafe {
        WerSetFlags(1); // no heap in a crash report
        sureci_kapat(GetCurrentProcess())
    }
}
/// The folder of the program: this user, the system, the admins. Without this it takes over the rights that
/// other programs have given to their own accounts on the user's profile.
pub fn klasor(d: &Path) -> io::Result<()> {
    std::fs::create_dir_all(d)?;
    let n = std::ptr::null_mut;
    let (mut t, mut need, mut s) = (n(), 0u32, std::ptr::null_mut::<u16>());
    let mut b = [0usize; 32]; // TOKEN_USER starts with a pointer to the SID behind it
                              // SAFETY: the buffer is large enough for any SID (68 bytes) and aligned for the pointer; the text is copied, then given back
    let sid = unsafe {
        hata(OpenProcessToken(GetCurrentProcess(), 8, &mut t) != 0)?;
        let ok = GetTokenInformation(t, 1, b.as_mut_ptr().cast(), size_of_val(&b) as u32, &mut need) != 0
            && ConvertSidToStringSidW(b[0] as *mut c_void, &mut s) != 0;
        let r = hata(ok);
        CloseHandle(t);
        r?;
        let len = (0..).take_while(|&i| *s.add(i) != 0).count();
        let sid = String::from_utf16_lossy(std::slice::from_raw_parts(s, len));
        LocalFree(s.cast());
        sid
    };
    let ad = genis(d.as_os_str());
    // SAFETY: name and list of rights outlive the call
    izin(&format!("D:(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FA;;;{sid})"), |acl| unsafe { SetNamedSecurityInfoW(ad.as_ptr(), 1, YALNIZ, n(), n(), acl, n()) })
}

fn dpapi(b: &[u8], kapat: bool) -> io::Result<Vec<u8>> {
    let i = Blob { len: b.len() as u32, p: b.as_ptr().cast_mut() };
    let mut o = Blob { len: 0, p: std::ptr::null_mut() };
    let n = std::ptr::null();
    // SAFETY: the input is only read; the output block is made by Windows, copied, wiped and given back
    unsafe {
        let ok = if kapat {
            CryptProtectData(&i, n, n.cast(), n.cast(), n.cast(), NO_UI, &mut o)
        } else {
            CryptUnprotectData(&i, std::ptr::null_mut(), n.cast(), n.cast(), n.cast(), NO_UI, &mut o)
        };
        if ok == 0 {
            return Err(io::Error::last_os_error());
        }
        let v = std::slice::from_raw_parts(o.p, o.len as usize).to_vec();
        std::ptr::write_bytes(o.p, 0, o.len as usize);
        LocalFree(o.p.cast());
        Ok(v)
    }
}
/// Encrypted for this Windows user on this computer; `coz` gives it back.
pub fn sifrele(b: &[u8]) -> io::Result<Vec<u8>> {
    dpapi(b, true)
}
pub fn coz(b: &[u8]) -> io::Result<Vec<u8>> {
    dpapi(b, false)
}
pub fn dosya_oku(f: &Path) -> Option<String> {
    String::from_utf8(coz(&std::fs::read(f).ok()?).ok()?).ok()
}
/// New file first, then swap: a crash in between never leaves half a file.
pub fn dosya_yaz(f: &Path, s: &str) -> io::Result<()> {
    if let Some(d) = f.parent() {
        std::fs::create_dir_all(d)?;
    }
    let tmp = f.with_extension("yeni");
    std::fs::write(&tmp, sifrele(s.as_bytes())?)?;
    std::fs::rename(&tmp, f)
}
