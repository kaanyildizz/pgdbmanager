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
