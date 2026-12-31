//! Version upgrade. All work is done on the database server by `server/pgdbm-yukselt.sh`, under systemd,
//! so it goes on when this window closes. This side starts it, reads its state, and makes the one test
//! that must come from outside: can a client still reach the same address with the same login?
//! No text of the page reaches a shell: every argument is checked here and again in the script.
use crate::{dial, forget, gizli, key, open, ro, sor::sor, who, App, Conn, Gizli, E, R};
use axum::{extract::State, http::HeaderMap, Json};
use base64::{prelude::BASE64_STANDARD, Engine};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    collections::HashMap,
    io::{Read, Write},
    path::PathBuf,
    process::{Command, Stdio},
    sync::{LazyLock, Mutex},
    time::{Duration, Instant},
};

const YOL: &str = "/usr/local/sbin/pgdbm-yukselt";
const ULASILMAZ: &str = "Sunucuya SSH ile ulaşılamadı. Adresi ve portu kontrol et.";
fn betik() -> String {
    include_str!("../server/pgdbm-yukselt.sh").replace("\r\n", "\n")
}
fn ozet() -> String {
    Sha256::digest(betik().as_bytes()).iter().map(|b| format!("{b:02x}")).collect()
}

/// Where the database server's own command line is reached: ssh, nothing else.
#[derive(Clone, Deserialize)]
pub struct Hedef {
    host: String,
    port: u16,
    user: String,
    key: String,
    /// logs in with the password of the Linux user instead of a key
    #[serde(default)]
    parolali: bool,
}

/// A Linux password and what was learned about the server while using it.
#[derive(Clone)]
struct Giris {
    parola: Gizli,
    /// the server takes passwords only in its question and answer way
    soru: bool,
    /// what sudo asks the password for, too. Kept for each command: where it does not ask, the password would
    /// stay in the input and reach the command itself
    sudo: Vec<&'static str>,
}
/// By user, address and port. Only here, in memory: never in a file, a log, a command line or the page's settings.
static GIRIS: LazyLock<Mutex<HashMap<String, Giris>>> = LazyLock::new(Default::default);
impl Hedef {
    fn ad(&self) -> String {
        format!("{}@{}:{}", self.user, self.host, self.port)
    }
    fn giris(&self) -> R<Option<Giris>> {
        if !self.parolali {
            return Ok(None);
        }
        Ok(Some(GIRIS.lock().unwrap().get(&self.ad()).cloned().ok_or("PAROLA_GEREK")?))
    }
    /// A refused password is not tried again: the page asks every two seconds, that would lock the account.
    fn unut(&self, g: &Giris) {
        let mut m = GIRIS.lock().unwrap();
        if m.get(&self.ad()).is_some_and(|x| x.parola == g.parola) {
            m.remove(&self.ad());
        }
    }
}
pub fn unut() {
    GIRIS.lock().unwrap().clear();
}

const SORU: &str = "PGDBM_SSH_PAROLA";
/// ssh.exe takes a password only from a console or from a helper program (SSH_ASKPASS). This program is that
/// helper, too: started with a question and the password in its environment, encrypted for this Windows user, it
/// answers and ends.
pub fn soruldu() -> bool {
    let (Some(p), Some(q)) = (std::env::var_os(SORU), std::env::args().nth(1)) else { return false };
    if !parola_sorusu(&q) {
        std::process::exit(1);
    }
    let Some(p) = BASE64_STANDARD.decode(p.to_string_lossy().as_bytes()).ok().and_then(|b| gizli::coz(&b).ok()) else { std::process::exit(1) };
    let _ = std::io::stdout().write_all(&[p.as_slice(), b"\n"].concat());
    true
}
/// Only the question for the password itself: not for a new one, a code, or whether to trust the server.
fn parola_sorusu(q: &str) -> bool {
    let q = q.trim_end();
    if q.ends_with("'s password:") {
        return true;
    }
    // "(user@host) Password:", the server's own words
    let Some((_, q)) = q.strip_prefix('(').and_then(|q| q.split_once(") ")) else { return false };
    let q = q.to_lowercase();
    ["password", "parola"].iter().any(|w| q.contains(w)) && !["new", "yeni", "retype", "one-time"].iter().any(|w| q.contains(w))
}

fn safe(s: &str, more: &str) -> bool {
    !s.is_empty() && s.len() < 200 && !s.starts_with('-') && s.chars().all(|c| c.is_ascii_alphanumeric() || more.contains(c))
}
/// Windows' own folder as Windows knows it, not as the environment says.
pub(crate) fn sys(p: &str) -> PathBuf {
    #[link(name = "kernel32")]
    extern "system" {
        fn GetSystemDirectoryW(b: *mut u16, n: u32) -> u32;
    }
    let mut b = [0u16; 260];
    // SAFETY: at most b.len() characters are written
    let n = unsafe { GetSystemDirectoryW(b.as_mut_ptr(), b.len() as u32) } as usize;
    PathBuf::from(String::from_utf16_lossy(b.get(..n).unwrap_or_default())).join(p)
}
fn known() -> PathBuf {
    crate::window::data_dir().join("known_hosts")
}
fn hex(s: &str) -> String {
    s.bytes().map(|b| format!("{b:02x}")).collect()
}

/// Runs a program without a console window; stops it when it takes too long.
fn kos(mut c: Command, gir: Vec<u8>, secs: u64) -> R<(i32, String, String)> {
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(&mut c, 0x0800_0000); // CREATE_NO_WINDOW
    c.stdin(if gir.is_empty() { Stdio::null() } else { Stdio::piped() }).stdout(Stdio::piped()).stderr(Stdio::piped());
    let mut p = c.spawn().map_err(|e| format!("{} başlatılamadı: {e}", c.get_program().to_string_lossy()))?;
    // ssh.exe holds the password for a moment
    if let Err(e) = gizli::sureci_kapat(std::os::windows::io::AsRawHandle::as_raw_handle(&p)) {
        let _ = p.kill();
        return Err(format!("SSH diğer programlara kapatılamadı: {e}").into());
    }
    if let Some(mut i) = p.stdin.take() {
        std::thread::spawn(move || i.write_all(&gir)); // closed when written
    }
    let read = |r: Option<Box<dyn Read + Send>>| {
        std::thread::spawn(move || {
            let mut b = vec![];
            let _ = r.map(|mut r| r.read_to_end(&mut b));
            String::from_utf8_lossy(&b).into_owned()
        })
    };
    let (o, e) = (read(p.stdout.take().map(|x| Box::new(x) as _)), read(p.stderr.take().map(|x| Box::new(x) as _)));
    let end = Instant::now() + Duration::from_secs(secs);
    let code = loop {
        if let Some(s) = p.try_wait().map_err(|e| e.to_string())? {
            break s.code().unwrap_or(-1);
        }
        if Instant::now() > end {
            let _ = p.kill();
            return Err("Sunucu zamanında yanıt vermedi".into());
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    Ok((code, o.join().unwrap_or_default(), e.join().unwrap_or_default()))
}

fn ssh_base(Hedef { host, port, user, key, .. }: &Hedef, g: Option<&Giris>, check: &str, hosts: &std::path::Path) -> R<Command> {
    if !safe(host, ".-:_") || !safe(user, "._-") {
        return Err("SSH adresi ya da kullanıcısı geçersiz".into());
    }
    let key = if g.is_some() { "" } else { key };
    if !key.is_empty() && !std::path::Path::new(key).is_file() {
        return Err("Anahtar dosyası bulunamadı. Yolunu kontrol et.".into());
    }
    let mut c = Command::new(sys("OpenSSH\\ssh.exe"));
    if let Some(g) = g {
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let (Some(dir), Some(name)) = (exe.parent(), exe.file_name()) else { return Err("Programın yeri okunamadı".into()) };
        let sifreli = gizli::sifrele(g.parola.ac().as_bytes()).map_err(|e| e.to_string())?;
        // by its name from its own folder: ssh.exe does not find a helper whose path holds a letter like ğ
        c.current_dir(dir)
            .env("SSH_ASKPASS", format!(".\\{}", name.to_string_lossy()))
            .env("SSH_ASKPASS_REQUIRE", "force")
            .env(SORU, BASE64_STANDARD.encode(sifreli));
        // One way, one attempt: a wrong password must cost one failed login, not several.
        c.args(["-o", "PubkeyAuthentication=no", "-o", "NumberOfPasswordPrompts=1", "-o"]);
        c.arg(format!("PreferredAuthentications={}", if g.soru { "keyboard-interactive" } else { "password" }));
    } else {
        c.args(["-o", "BatchMode=yes"]);
    }
    // -F none: settings files on this computer could send the environment along, go through another server or
    // trust other keys. The only list of known servers is the app's own.
    c.args(["-F", "none", "-o", "GlobalKnownHostsFile=none"]);
    c.args(["-T", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o", "LogLevel=ERROR", "-p"]).arg(port.to_string());
    // LogLevel: a server's welcome text must not mix with the errors
    // yes: only a server whose key the user has accepted; accept-new: write down the key of a server just met
    c.arg("-o").arg(format!("StrictHostKeyChecking={check}")).arg("-o").arg(format!("UserKnownHostsFile=\"{}\"", hosts.display()));
    if !key.is_empty() {
        c.arg("-i").arg(key).args(["-o", "IdentitiesOnly=yes"]);
    }
    c.arg(format!("{user}@{host}"));
    Ok(c)
}

/// Runs a command on the server. The first SUDO in it becomes sudo the way this login has to call it
/// for this kind of command (ne).
fn uzak(h: &Hedef, ne: &'static str, cmd: &str, gir: &[u8], secs: u64) -> R<String> {
    loop {
        let g = h.giris()?;
        let mut c = ssh_base(h, g.as_ref(), "yes", &known())?;
        let mut gir = gir.to_vec();
        let mut sudo = "sudo -n";
        if let Some(g) = g.as_ref().filter(|g| g.sudo.contains(&ne)) {
            // -k: it asks even if it remembers, so the password never stays in the input for the command itself
            sudo = "sudo -k -S -p ''";
            gir.extend(g.parola.ac().bytes().chain(*b"\n"));
        }
        c.arg(format!("export LC_ALL=C; {}", cmd.replacen("SUDO", sudo, 1)));
        let (code, out, err) = kos(c, gir, secs)?;
        if code == 0 {
            return Ok(out);
        }
        let err: Vec<&str> = err.lines().map(str::trim).filter(|l| !l.is_empty()).collect();
        let has = |t: &str| err.iter().any(|l| l.contains(t));
        if let Some(g) = g {
            let learn = |new: Giris| {
                if let Some(x) = GIRIS.lock().unwrap().get_mut(&h.ad()).filter(|x| x.parola == new.parola) {
                    *x = new;
                }
            };
            if let Some(l) = err.iter().find(|l| code == 255 && l.contains("Permission denied (")) {
                let ways: Vec<&str> = l.rsplit('(').next().unwrap_or_default().split([',', ')']).collect();
                if ways.contains(&if g.soru { "keyboard-interactive" } else { "password" }) {
                    h.unut(&g);
                    return Err("PAROLA_YANLIS".into());
                }
                if !g.soru && ways.contains(&"keyboard-interactive") {
                    learn(Giris { soru: true, ..g });
                    continue;
                }
                return Err("Bu sunucuda parolayla SSH girişi kapalı. SSH anahtarıyla bağlan ya da sunucu yöneticisinden bu kullanıcı için parola girişini açmasını iste.".into());
            }
            if has("sudo:") && has("password is required") && !g.sudo.contains(&ne) {
                learn(Giris { sudo: g.sudo.iter().copied().chain([ne]).collect(), ..g });
                continue;
            }
            if g.sudo.contains(&ne) && (has("incorrect password") || has("no password was provided")) {
                h.unut(&g);
                return Err("SSH girişi oldu ama sunucuda sudo aynı parolayı kabul etmedi.".into());
            }
        }
        return Err(E(match code {
            97 => "BETIK_YOK".into(),
            255 if has("Host key verification failed") => "ANAHTAR_TANINMIYOR".into(),
            _ if has("not in the sudoers") || has("is not allowed to") || has("may not run sudo") => {
                format!("{} kullanıcısının bu sunucuda sudo yetkisi yok. Sunucu yöneticisinden iste ya da yetkili bir kullanıcıyla bağlan.", h.user)
            }
            _ if has("password is required") => "Sunucuda sudo bu kullanıcıdan parola istiyor. Girişi \"Parola\" yap ya da sunucu yöneticisi betiği elle kursun.".into(),
            _ if has("sudo:") => format!("Sunucuda sudo yetkisi yok: {}", err.join(" ")),
            255 if has("UNPROTECTED PRIVATE KEY") => {
                "Anahtar dosyasını bu bilgisayardaki başka kullanıcılar da okuyabiliyor, SSH bu yüzden kullanmıyor. Dosya izinlerini yalnız sana bırak.".into()
            }
            255 if has("Permission denied") => {
                "SSH anahtarı kabul edilmedi. Kullanıcıyı ve anahtar dosyasını kontrol et; anahtar parolalıysa ssh-agent'a eklenmiş olmalı. Anahtarın yoksa girişi \"Parola\" yap.".into()
            }
            // ssh says nothing of its own at this log level when the server is not there
            255 if err.iter().all(|l| ["refused", "timed out", "resolve hostname", "unreachable", "No route"].iter().any(|t| l.contains(t))) => {
                ULASILMAZ.into()
            }
            _ if err.is_empty() => format!("Sunucudaki komut başarısız oldu (kod {code})"),
            _ => err[err.len().saturating_sub(3)..].join(" "),
        }));
    }
}
/// One command of the script on the server. Its lines come back as they are.
async fn cagir(h: &Hedef, args: Vec<String>, secs: u64) -> R<String> {
    if !args.iter().all(|a| a.is_empty() || safe(a, "._:+~-")) {
        return Err("Geçersiz istek".into());
    }
    let h = h.clone();
    tokio::task::spawn_blocking(move || {
        let a: Vec<String> = args.iter().map(|a| format!("'{a}'")).collect();
        // only the very script this app carries may run as root
        uzak(&h, "betik", &format!("[ \"$(sha256sum {YOL} 2>/dev/null | cut -c1-64)\" = {} ] || exit 97; exec SUDO {YOL} {}", ozet(), a.join(" ")), &[], secs)
    })
    .await
    .map_err(|e| e.to_string())?
}

/// "OpenSSH_for_Windows_9.5p1, LibreSSL 3.8.2" -> (9, 5)
fn ssh_surum(v: &str) -> Option<(u32, u32)> {
    let (a, b) = v.split(',').next()?.rsplit('_').next()?.split_once('.')?;
    Some((a.parse().ok()?, b.split(|c: char| !c.is_ascii_digit()).next()?.parse().ok()?))
}
#[derive(Deserialize)]
pub struct Parola {
    hedef: Hedef,
}
/// Asks for the password in a window of the program's own and keeps it, encrypted, while the program runs. No login is asked for: during the outage there is none, see komut.
pub async fn parola(Json(p): Json<Parola>) -> R<Json<Value>> {
    // before 8.4 ssh.exe knows no helper it must ask, and would wait for a console that is not there
    let v = tokio::task::spawn_blocking(|| {
        let mut c = Command::new(sys("OpenSSH\\ssh.exe"));
        c.arg("-V");
        kos(c, vec![], 10).map(|x| x.2)
    });
    let v = v.await.map_err(|e| e.to_string())??;
    if ssh_surum(&v).is_some_and(|s| s < (8, 4)) {
        return Err(format!(
            "Bu bilgisayardaki SSH ({}) parolayla girişi desteklemiyor, en az 8.4 gerekir. Windows güncellemelerini yükle ya da SSH anahtarıyla bağlan.",
            v.trim()
        )
        .into());
    }
    let metin = format!(
        "Linux kullanıcısı: {}\n\nParola yalnız uygulama açıkken, şifreli bellekte durur. Sunucuda sudo parola isterse aynı parola verilir.",
        p.hedef.ad()
    );
    let Some((_, parola)) = sor("Sunucu girişi", metin, false).await? else { return Ok(Json(json!({"vazgecti": true}))) };
    if parola.ac().contains(['\n', '\r', '\0']) {
        return Err("Parola geçersiz".into());
    }
    GIRIS.lock().unwrap().insert(p.hedef.ad(), Giris { parola, soru: false, sudo: vec![] });
    Ok(Json(json!({})))
}
#[derive(Deserialize)]
pub struct Kur {
    hedef: Hedef,
    #[serde(default)]
    dene: bool,
}
/// Puts the script in its place with the sudo right of this login, when the user asks for it.
pub async fn kur(State(app): State<App>, h: HeaderMap, Json(k): Json<Kur>) -> R<Json<Value>> {
    who(&app, &h)?;
    let neden = tokio::task::spawn_blocking(move || {
        if k.dene {
            // may this user do it at all? Asked at the connection test, changes nothing
            // First the question alone: a refused command would be reported to the server's admin. It says yes as soon
            // as one line of sudoers asks for no password, so then the command itself, with a file that is not there.
            let sor = format!("e=$(SUDO -l install -o root -g root -m 755 /nonexistent/pgdbm {YOL} 2>&1 >/dev/null) || {{ case $e in *sudo:*|*sudoers*|*'may not run'*) ;; *) e='is not allowed to';; esac; echo \"$e\" >&2; exit 1; }}");
            let yap = format!("e=$(SUDO install -o root -g root -m 755 /nonexistent/pgdbm {YOL} 2>&1 >/dev/null); case $e in *install:*) ;; *) echo \"$e\" >&2; exit 1;; esac");
            return match uzak(&k.hedef, "install", &sor, &[], 30).and_then(|_| uzak(&k.hedef, "install", &yap, &[], 30)) {
                Ok(_) => Ok(String::new()),
                Err(e) if e.0.starts_with("PAROLA") => Err(e),
                Err(e) if e.0.contains("bu sunucuda sudo yetkisi yok") => {
                    Ok(format!("{} kullanıcısının betiği yerine koyma (sudo install) yetkisi yok. Betiği sunucu yöneticisi aşağıdaki adımlarla kurabilir.", k.hedef.user))
                }
                Err(e) => Ok(e.0),
            };
        }
        let b = betik();
        // through a file of the user's own, checked before root takes it
        let cmd = format!(
            "f=$(mktemp) && trap 'rm -f \"$f\"' EXIT && head -c {} >\"$f\" && [ \"$(sha256sum <\"$f\" | cut -c1-64)\" = {} ] && SUDO install -o root -g root -m 755 \"$f\" {YOL}",
            b.len(),
            ozet()
        );
        uzak(&k.hedef, "install", &cmd, b.as_bytes(), 60)
    })
    .await
    .map_err(|e| e.to_string())??;
    Ok(Json(json!({"neden": neden})))
}

fn parmak(f: &std::path::Path) -> R<String> {
    let mut c = Command::new(sys("OpenSSH\\ssh-keygen.exe"));
    c.arg("-l").arg("-f").arg(f);
    let (_, fp, _) = kos(c, vec![], 10)?;
    Ok(fp.split(' ').nth(1).filter(|f| f.starts_with("SHA256:")).ok_or("Sunucu anahtarı okunamadı")?.to_string())
}
/// The server's line for known_hosts and the fingerprint of its key, to be shown to the user. Read with
/// ssh.exe itself and no login: the ssh-keyscan.exe of Windows can not talk to newer servers.
async fn anahtar(h: &Hedef) -> R<(String, String)> {
    let h = Hedef { key: String::new(), ..h.clone() }; // no login, so no key either
    tokio::task::spawn_blocking(move || {
        let f = known().with_extension("yeni");
        let _ = std::fs::remove_file(&f);
        std::fs::create_dir_all(crate::window::data_dir()).map_err(|e| e.to_string())?;
        let mut c = ssh_base(&h, None, "accept-new", &f)?;
        c.args(["-o", "PreferredAuthentications=none", "-o", "HashKnownHosts=no", "exit"]);
        kos(c, vec![], 30)?;
        let lines = std::fs::read_to_string(&f).unwrap_or_default();
        let l = lines.lines().next().ok_or(ULASILMAZ)?.to_string();
        let fp = parmak(&f);
        let _ = std::fs::remove_file(&f);
        Ok((l, fp?))
    })
    .await
    .map_err(|e| e.to_string())?
}

#[derive(Deserialize)]
pub struct Guven {
    hedef: Hedef,
    /// the fingerprint the user has seen and accepted; empty = only ask for it
    parmak: String,
}
pub async fn guven(State(app): State<App>, h: HeaderMap, Json(g): Json<Guven>) -> R<Json<Value>> {
    who(&app, &h)?;
    let (line, fp) = anahtar(&g.hedef).await?;
    let name = line.split(' ').next().unwrap_or_default().to_string();
    let old = std::fs::read_to_string(known()).unwrap_or_default();
    if g.parmak.is_empty() {
        // met before with another key: a new installation, or somebody in between
        let tur = ["ed25519", "ecdsa"].into_iter().find(|t| line.contains(t)).unwrap_or("rsa");
        return Ok(Json(json!({"parmak": fp, "tur": tur, "degisti": old.lines().any(|l| l.split(' ').next() == Some(&name))})));
    }
    if g.parmak != fp {
        return Err("Sunucunun anahtarı bu arada değişti. Kaydedilmedi.".into());
    }
    let keep: String = old.lines().filter(|l| l.split(' ').next() != Some(&name)).map(|l| format!("{l}\n")).collect();
    std::fs::create_dir_all(crate::window::data_dir()).and_then(|_| std::fs::write(known(), format!("{keep}{line}\n"))).map_err(|e| e.to_string())?;
    Ok(Json(json!({"tamam": true})))
}

/// The build of this Windows, "22631.4890", when its ssh.exe still has the hole of CVE-2026-83923. Microsoft
/// closed it with the Windows updates below; a build that is not listed and older got no fix.
fn ssh_acik(build: u32, ubr: u32) -> bool {
    let kapali = match build {
        17763 => 9376,
        19044 | 19045 => 7807,
        20348 => 5761,
        22631 => 7652,
        26100 if ubr >= 30000 => 33650, // Server 2025 has the build number of Windows 11 24H2, but counts on its own
        26100 | 26200 | 26300 => 9711,
        28000 => 3231,
        _ => return build < 28000,
    };
    ubr < kapali
}
fn windows() -> Option<(u32, u32)> {
    #[link(name = "advapi32")]
    extern "system" {
        fn RegGetValueW(k: isize, sub: *const u16, name: *const u16, flags: u32, kind: *mut u32, data: *mut std::ffi::c_void, len: *mut u32) -> i32;
    }
    let w = |s: &str| s.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let oku = |name: &str, flags: u32, buf: &mut [u16]| {
        let (sub, name, mut len) = (w(r"SOFTWARE\Microsoft\Windows NT\CurrentVersion"), w(name), std::mem::size_of_val(buf) as u32);
        // SAFETY: both names end with 0; at most len bytes are written into buf. -2147483646 is HKEY_LOCAL_MACHINE
        unsafe { RegGetValueW(-2147483646, sub.as_ptr(), name.as_ptr(), flags, std::ptr::null_mut(), buf.as_mut_ptr().cast(), &mut len) == 0 }
    };
    let (mut build, mut ubr) = ([0u16; 16], [0u16; 2]);
    (oku("CurrentBuild", 2, &mut build) && oku("UBR", 0x10, &mut ubr)).then_some(())?; // text, number
    let build = String::from_utf16_lossy(&build).trim_end_matches('\0').parse().ok()?;
    Some((build, u32::from(ubr[0]) | u32::from(ubr[1]) << 16))
}

/// The script and its place, for the server's admin.
pub async fn kurulum(State(app): State<App>, h: HeaderMap, Json(_): Json<Value>) -> R<Json<Value>> {
    who(&app, &h)?;
    let eski = windows().filter(|w| ssh_acik(w.0, w.1)).map(|w| format!("{}.{}", w.0, w.1));
    Ok(Json(json!({"betik": betik(), "yol": YOL, "windows": eski})))
}

/// What the logged in connection says about itself: which cluster, seen from which address. Every login may ask.
async fn ben(c: &Conn) -> R<(String, String)> {
    let mut cl = open(c).await?;
    let q = "SELECT system_identifier::text, host(inet_client_addr()) FROM pg_control_system()";
    let r = ro(&mut cl).await?.query_one(q, &[]).await?;
    Ok((r.get(0), r.get::<_, Option<String>>(1).unwrap_or_default()))
}
fn field<'a>(out: &'a str, kind: &str, name: &str) -> &'a str {
    out.lines().find_map(|l| l.strip_prefix(kind)?.strip_prefix('\t')?.strip_prefix(name)?.strip_prefix('\t')).unwrap_or("").trim()
}

#[derive(Deserialize)]
pub struct Komut {
    hedef: Hedef,
    komut: String,
    #[serde(default)]
    is: String,
    #[serde(default)]
    surum: String,
    #[serde(default)]
    ad: String,
    #[serde(default)]
    prova: bool,
    #[serde(default)]
    temizle: bool,
}
pub async fn komut(State(app): State<App>, h: HeaderMap, Json(k): Json<Komut>) -> R<Json<Value>> {
    // While the outage runs the database takes no login, so following a job, approving its switch and the
    // way back ask for none. The server side has its own lock on them: ssh key, sudo, the server's name.
    let c = who(&app, &h).map(|x| x.1);
    let port = c.as_ref().map(|c| c.port.to_string()).unwrap_or_default();
    let a = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
    let out = match k.komut.as_str() {
        // reading: open to every login, the server side asks for sudo anyway
        "durum" if k.is.is_empty() => cagir(&k.hedef, a(&["durum"]), 30).await?,
        "durum" | "rapor" => cagir(&k.hedef, a(&[&k.komut, &k.is]), 30).await?,
        "gecmis" => cagir(&k.hedef, a(&["gecmis"]), 30).await?,
        "surumler" if !port.is_empty() => cagir(&k.hedef, a(&["surumler", &port]), 180).await?,
        "plan" if !port.is_empty() => cagir(&k.hedef, a(&["plan", &port, &k.surum]), 120).await?,
        // the way back must work when the database itself is down: no question to it here
        "geri" => cagir(&k.hedef, a(&["geri", &k.is, &k.ad]), 600).await?,
        "iptal" | "devam" => cagir(&k.hedef, a(&[&k.komut, &k.is]), 120).await?,
        "gecis" => cagir(&k.hedef, a(&["gecis", &k.is, &k.ad]), 60).await?,
        "kesinti" => cagir(&k.hedef, a(&["kesinti", &k.is]), 60).await?,
        "bilgi" | "baslat" => {
            let c = c?;
            let (id, ip) = ben(&c).await?;
            let mut out = cagir(&k.hedef, a(&["bilgi", &port]), 120).await?;
            // the shell we reached and the database we are logged in to must be one and the same cluster
            let there = field(&out, "kunye", "kimlik").to_string();
            if there != id {
                out += "bulgu\tengel\tFarklı sunucular\tBağlı olduğun veritabanı ile seçtiğin sunucudaki PostgreSQL aynı cluster değil.\n";
            }
            if k.komut == "baslat" {
                if id.is_empty() || there != id {
                    return Err("Bağlı olduğun veritabanı ile seçtiğin sunucu aynı cluster değil.".into());
                }
                let env = |n: &str| std::env::var(n).unwrap_or_default();
                let who = format!("{} (Windows), {} (Linux), {} (PostgreSQL)", env("USERNAME"), k.hedef.user, c.user);
                out = cagir(
                    &k.hedef,
                    a(&["baslat", &port, &k.surum, if k.prova { "1" } else { "0" }, &hex(&who), &hex(&c.user), &ip, if k.temizle { "1" } else { "0" }]),
                    180,
                )
                .await?;
            }
            out
        }
        _ => return Err("Bilinmeyen komut".into()),
    };
    if matches!(k.komut.as_str(), "geri" | "kesinti" | "gecis") {
        forget(); // kept connections point at a cluster that goes away
    }
    Ok(Json(json!({"out": out})))
}

/// The test from outside, on the usual address and port, with the login of this window. Everyone else is
/// still shut out, so a failure costs nothing: the server goes back to the old cluster at once.
async fn dene_hepsi(c: &Conn, want: &str) -> R<Vec<Value>> {
    // the new cluster may show another certificate; ssh has just said that this is the server
    let c = &Conn { herhangi: true, ..c.clone() };
    let mut first = None;
    for i in 0..15 {
        match dial(c, key(c)).await {
            Ok(x) => {
                first = Some(x.take());
                break;
            }
            Err(e) if i == 14 => return Err(e),
            Err(_) => tokio::time::sleep(Duration::from_secs(1)).await,
        }
    }
    let first = first.ok_or("Bağlantı kurulamadı")?;
    let dbs = first
        .query("SELECT datname::text FROM pg_catalog.pg_database WHERE datallowconn AND pg_catalog.has_database_privilege(oid, 'CONNECT') ORDER BY 1", &[])
        .await?;
    let mut out = vec![];
    for d in dbs {
        let one = Conn { db: d.get(0), ..c.clone() };
        let mut cl = dial(&one, key(&one)).await?.take();
        let r = cl.query_one("SELECT split_part(pg_catalog.current_setting('server_version'), ' ', 1), (SELECT extversion FROM pg_catalog.pg_extension WHERE extname = 'postgis')", &[]).await?;
        let (v, gis): (String, Option<String>) = (r.get(0), r.get(1));
        if v != want {
            return Err(format!("{}: beklenen sürüm {want}, gelen {v}", one.db).into());
        }
        // this login can only read, so it reads; that the new server takes writes is tried on the server itself (k_ac)
        let tx = ro(&mut cl).await?;
        let q = "SELECT format('SELECT 1 FROM %I.%I LIMIT 1', n.nspname, c.relname) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                 WHERE c.relkind = 'r' AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema' AND NOT c.relrowsecurity
                   AND has_schema_privilege(n.oid, 'USAGE') AND has_table_privilege(c.oid, 'SELECT') ORDER BY c.relpages DESC LIMIT 5";
        for t in tx.query(q, &[]).await? {
            tx.query(t.get::<_, &str>(0), &[]).await?;
        }
        drop(tx);
        out.push(json!({"db": one.db, "surum": v, "postgis": gis}));
    }
    Ok(out)
}
#[derive(Deserialize)]
pub struct Dene {
    hedef: Hedef,
    is: String,
}
pub async fn dene(State(app): State<App>, h: HeaderMap, Json(d): Json<Dene>) -> R<Json<Value>> {
    let c = who(&app, &h)?.1;
    forget();
    let st = cagir(&d.hedef, vec!["durum".into(), d.is.clone()], 30).await?;
    if field(&st, "d", "durum") != "dis_test" {
        return Err("İş bu adımda değil".into());
    }
    match dene_hepsi(&c, field(&st, "d", "yeni")).await {
        Ok(v) => {
            cagir(&d.hedef, vec!["ac".into(), d.is], 600).await?; // tries a write in every database first
            Ok(Json(json!({"tamam": true, "dbs": v})))
        }
        Err(e) => {
            cagir(&d.hedef, vec!["test_hatasi".into(), d.is], 600).await?;
            Ok(Json(json!({"tamam": false, "neden": e.0})))
        }
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn eski_windows_ssh() {
        use super::ssh_acik as a;
        assert!(a(22631, 4890) && a(22631, 7651) && a(22621, 9999) && a(26100, 9710) && a(26100, 32000) && a(19045, 1));
        assert!(!a(22631, 7652) && !a(26100, 9711) && !a(26100, 33650) && !a(28000, 3231) && !a(29000, 1));
        assert!(super::windows().is_some_and(|w| w.0 > 10000));
    }
}
