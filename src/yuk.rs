//! Version upgrade. All work is done on the database server by `server/pgdbm-yukselt.sh`, under systemd,
//! so it goes on when this window closes. This side starts it, reads its state, and makes the one test
//! that must come from outside: can a client still reach the same address with the same login?
//! No text of the page reaches a shell: every argument is checked here and again in the script.
use crate::{dial, forget, key, open, ro, who, App, Conn, E, R};
use axum::{extract::State, http::HeaderMap, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    io::{Read, Write},
    path::PathBuf,
    process::{Command, Stdio},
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

/// Where the database server's own command line is reached.
#[derive(Clone, Deserialize)]
#[serde(tag = "tur", rename_all = "lowercase")]
pub enum Hedef {
    Ssh { host: String, port: u16, user: String, key: String },
    Wsl { ad: String },
}

fn safe(s: &str, more: &str) -> bool {
    !s.is_empty() && s.len() < 200 && !s.starts_with('-') && s.chars().all(|c| c.is_ascii_alphanumeric() || more.contains(c))
}
fn sys(p: &str) -> PathBuf {
    PathBuf::from(std::env::var_os("SystemRoot").unwrap_or_else(|| "C:\\Windows".into())).join("System32").join(p)
}
fn known() -> PathBuf {
    crate::window::data_dir().join("known_hosts")
}
fn hex(s: &str) -> String {
    s.bytes().map(|b| format!("{b:02x}")).collect()
}

/// Runs a program without a console window; stops it when it takes too long.
fn kos(mut c: Command, input: Option<String>, secs: u64) -> R<(i32, String, String)> {
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(&mut c, 0x0800_0000); // CREATE_NO_WINDOW
    c.stdin(if input.is_some() { Stdio::piped() } else { Stdio::null() }).stdout(Stdio::piped()).stderr(Stdio::piped());
    let mut p = c.spawn().map_err(|e| format!("{} başlatılamadı: {e}", c.get_program().to_string_lossy()))?;
    if let (Some(s), Some(mut w)) = (input, p.stdin.take()) {
        std::thread::spawn(move || w.write_all(s.as_bytes()));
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

fn ssh_base(host: &str, port: u16, user: &str, key: &str, check: &str, hosts: &std::path::Path) -> R<Command> {
    if !safe(host, ".-:_") || !safe(user, "._-") {
        return Err("SSH adresi ya da kullanıcısı geçersiz".into());
    }
    if !key.is_empty() && !std::path::Path::new(key).is_file() {
        return Err("Anahtar dosyası bulunamadı. Yolunu kontrol et.".into());
    }
    let mut c = Command::new(sys("OpenSSH\\ssh.exe"));
    c.args(["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o", "LogLevel=ERROR", "-p"]).arg(port.to_string());
    // LogLevel: a server's welcome text must not mix with the errors
    // yes: only a server whose key the user has accepted; accept-new: write down the key of a server just met
    c.arg("-o").arg(format!("StrictHostKeyChecking={check}")).arg("-o").arg(format!("UserKnownHostsFile=\"{}\"", hosts.display()));
    if !key.is_empty() {
        c.arg("-i").arg(key).args(["-o", "IdentitiesOnly=yes"]);
    }
    c.arg(format!("{user}@{host}"));
    Ok(c)
}

/// One command of the script on the server. Its lines come back as they are.
async fn cagir(h: &Hedef, args: Vec<String>, secs: u64) -> R<String> {
    if !args.iter().all(|a| a.is_empty() || safe(a, "._:+~-")) {
        return Err("Geçersiz istek".into());
    }
    let h = h.clone();
    tokio::task::spawn_blocking(move || {
        let prepare = || -> R<(Command, Option<String>)> {
            match &h {
                // this computer's own Linux: root needs no login, so nothing is installed for it
                Hedef::Wsl { ad } => {
                    if !safe(ad, "._-") {
                        return Err("WSL dağıtımı geçersiz".into());
                    }
                    let mut c = Command::new(sys("wsl.exe"));
                    c.env("WSL_UTF8", "1").args(["-d", ad, "-u", "root", "--exec", "/bin/bash", "-c"]);
                    c.arg("f=$(mktemp /tmp/pgdbm.XXXXXX) && cat >$f && /bin/bash $f \"$@\" </dev/null; s=$?; rm -f $f; exit $s").arg("pgdbm").args(&args);
                    Ok((c, Some(betik())))
                }
                Hedef::Ssh { host, port, user, key } => {
                    let mut c = ssh_base(host, *port, user, key, "yes", &known())?;
                    let a: Vec<String> = args.iter().map(|a| format!("'{a}'")).collect();
                    // only the very script this app carries may run as root
                    c.arg(format!("[ \"$(sha256sum {YOL} 2>/dev/null | cut -c1-64)\" = {} ] || exit 97; exec sudo -n {YOL} {}", ozet(), a.join(" ")));
                    Ok((c, None))
                }
            }
        };
        let (c, input) = prepare()?;
        let (mut code, mut out, mut err) = kos(c, input, secs)?;
        // a negative code is wsl.exe itself failing, seen now and then on a busy machine; asking again is safe only for reading
        if code < 0 && matches!(args[0].as_str(), "durum" | "rapor" | "gecmis" | "bilgi" | "surumler" | "plan") {
            // its own text is the only trace of the reason, so it is kept
            let line = format!("{} kod {code}: {} {}\n", args[0], out.trim(), err.trim());
            let _ = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(crate::window::data_dir().join("wsl-hata.txt"))
                .and_then(|mut f| f.write_all(line.as_bytes()));
            std::thread::sleep(Duration::from_millis(500));
            let (c, input) = prepare()?;
            (code, out, err) = kos(c, input, secs)?;
        }
        if code == 0 {
            return Ok(out);
        }
        // wsl.exe writes its own errors to the normal output
        let err = if code < 0 { format!("{err}\n{}", &out[out.floor_char_boundary(out.len().saturating_sub(400))..]) } else { err };
        let err: Vec<&str> = err.lines().map(str::trim).filter(|l| !l.is_empty() && !l.contains("screen size is bogus")).collect();
        Err(E(match code {
            97 => "BETIK_YOK".into(),
            255 if err.iter().any(|l| l.contains("Host key verification failed")) => "ANAHTAR_TANINMIYOR".into(),
            _ if err.iter().any(|l| l.contains("sudo:")) => format!("Sunucuda sudo yetkisi yok: {}", err.join(" ")),
            255 if err.iter().any(|l| l.contains("UNPROTECTED PRIVATE KEY")) => {
                "Anahtar dosyasını bu bilgisayardaki başka kullanıcılar da okuyabiliyor, SSH bu yüzden kullanmıyor. Dosya izinlerini yalnız sana bırak.".into()
            }
            255 if err.iter().any(|l| l.contains("Permission denied")) => {
                "SSH anahtarı kabul edilmedi. Kullanıcıyı ve anahtar dosyasını kontrol et; anahtar parolalıysa ssh-agent'a eklenmiş olmalı.".into()
            }
            // ssh says nothing of its own at this log level when the server is not there
            255 if err.iter().all(|l| ["refused", "timed out", "resolve hostname", "unreachable", "No route"].iter().any(|t| l.contains(t))) => {
                ULASILMAZ.into()
            }
            _ if err.is_empty() => format!("Sunucudaki komut başarısız oldu (kod {code})"),
            _ => err[err.len().saturating_sub(3)..].join(" "),
        }))
    })
    .await
    .map_err(|e| e.to_string())?
}

/// WSL stops a distribution seconds after its last session ends, whatever systemd still runs in it.
/// This session waits for the job, not for this window, and ends by itself.
fn uyanik(h: &Hedef) {
    let Hedef::Wsl { ad } = h else { return };
    let mut c = Command::new(sys("wsl.exe"));
    c.args(["-d", ad, "-u", "root", "--exec", "/bin/bash", "-c"]);
    c.arg("while grep -qsxE 'calisiyor|gecis_onayi|dis_test|geri_aliniyor' /var/lib/pgdbm-yukselt/*/d/durum; do sleep 5; done");
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(&mut c, 0x0800_0000); // CREATE_NO_WINDOW
    let _ = c.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn();
}

fn parmak(f: &std::path::Path) -> R<String> {
    let mut c = Command::new(sys("OpenSSH\\ssh-keygen.exe"));
    c.arg("-l").arg("-f").arg(f);
    let (_, fp, _) = kos(c, None, 10)?;
    Ok(fp.split(' ').nth(1).filter(|f| f.starts_with("SHA256:")).ok_or("Sunucu anahtarı okunamadı")?.to_string())
}
/// The server's line for known_hosts and the fingerprint of its key, to be shown to the user. Read with
/// ssh.exe itself and no login: the ssh-keyscan.exe of Windows can not talk to newer servers.
async fn anahtar(h: &Hedef) -> R<(String, String)> {
    let Hedef::Ssh { host, port, user, .. } = h.clone() else { return Err("Yalnız SSH için".into()) };
    tokio::task::spawn_blocking(move || {
        let f = known().with_extension("yeni");
        let _ = std::fs::remove_file(&f);
        std::fs::create_dir_all(crate::window::data_dir()).map_err(|e| e.to_string())?;
        let mut c = ssh_base(&host, port, &user, "", "accept-new", &f)?;
        c.args(["-o", "PreferredAuthentications=none", "-o", "HashKnownHosts=no", "exit"]);
        kos(c, None, 30)?;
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

/// Linux distributions of this computer, and the script with its place for the server's admin.
pub async fn yerel(State(app): State<App>, h: HeaderMap, Json(_): Json<Value>) -> R<Json<Value>> {
    who(&app, &h)?;
    let wsl = tokio::task::spawn_blocking(|| {
        let mut c = Command::new(sys("wsl.exe"));
        c.env("WSL_UTF8", "1").args(["-l", "-q"]);
        kos(c, None, 10).map(|x| x.1).unwrap_or_default()
    });
    let wsl = wsl.await.unwrap_or_default();
    let wsl: Vec<&str> = wsl.lines().map(str::trim).filter(|d| safe(d, "._-") && !d.starts_with("docker-desktop")).collect();
    Ok(Json(json!({"wsl": wsl, "betik": betik(), "yol": YOL})))
}

/// What the logged in connection says about itself: superuser, which cluster, seen from which address.
async fn ben(c: &Conn) -> R<(bool, String, String)> {
    let mut cl = open(c).await?;
    let q = "SELECT (SELECT rolsuper FROM pg_roles WHERE rolname = current_user), host(inet_client_addr())";
    let r = ro(&mut cl).await?.query_one(q, &[]).await?;
    let (sup, ip) = (r.get::<_, Option<bool>>(0).unwrap_or(false), r.get::<_, Option<String>>(1).unwrap_or_default());
    let id = if sup { ro(&mut cl).await?.query_one("SELECT system_identifier::text FROM pg_control_system()", &[]).await?.get(0) } else { String::new() };
    Ok((sup, id, ip))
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
            let (sup, id, ip) = ben(&c).await?;
            let mut out = cagir(&k.hedef, a(&["bilgi", &port]), 120).await?;
            // the shell we reached and the database we are logged in to must be one and the same cluster
            let there = field(&out, "kunye", "kimlik").to_string();
            if !sup {
                out += "bulgu\tengel\tYönetici değilsin\tBu ekran için PostgreSQL'e superuser bir kullanıcıyla bağlan.\n";
            } else if there != id {
                out += "bulgu\tengel\tFarklı sunucular\tBağlı olduğun veritabanı ile seçtiğin sunucudaki PostgreSQL aynı cluster değil.\n";
            }
            if k.komut == "baslat" {
                if !sup || id.is_empty() || there != id {
                    return Err("Bağlı olduğun veritabanı ile seçtiğin sunucu aynı cluster değil ya da yönetici değilsin.".into());
                }
                let env = |n: &str| std::env::var(n).unwrap_or_default();
                let far = match &k.hedef {
                    Hedef::Ssh { user, .. } => user.as_str(),
                    Hedef::Wsl { .. } => "root",
                };
                let who = format!("{} (Windows), {far} (Linux), {} (PostgreSQL)", env("USERNAME"), c.user);
                out = cagir(&k.hedef, a(&["baslat", &port, &k.surum, if k.prova { "1" } else { "0" }, &hex(&who), &hex(&c.user), &ip]), 180).await?;
            }
            out
        }
        _ => return Err("Bilinmeyen komut".into()),
    };
    if matches!(k.komut.as_str(), "baslat" | "devam" | "kesinti" | "gecis" | "geri") {
        uyanik(&k.hedef);
    }
    if matches!(k.komut.as_str(), "geri" | "kesinti" | "gecis") {
        forget(); // kept connections point at a cluster that goes away
    }
    Ok(Json(json!({"out": out})))
}

/// The test from outside, on the usual address and port, with the login of this window. Everyone else is
/// still shut out, so a failure costs nothing: the server goes back to the old cluster at once.
async fn dene_hepsi(c: &Conn, want: &str) -> R<Vec<Value>> {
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
    let dbs = first.query("SELECT datname::text FROM pg_catalog.pg_database WHERE datallowconn ORDER BY 1", &[]).await?;
    let mut out = vec![];
    for d in dbs {
        let one = Conn { db: d.get(0), ..c.clone() };
        let mut cl = dial(&one, key(&one)).await?.take();
        let r = cl.query_one("SELECT split_part(pg_catalog.current_setting('server_version'), ' ', 1), (SELECT extversion FROM pg_catalog.pg_extension WHERE extname = 'postgis')", &[]).await?;
        let (v, gis): (String, Option<String>) = (r.get(0), r.get(1));
        if v != want {
            return Err(format!("{}: beklenen sürüm {want}, gelen {v}", one.db).into());
        }
        // a write that is never kept
        let tx = cl.transaction().await?;
        tx.batch_execute("CREATE TEMP TABLE pgdbm_deneme (x int); INSERT INTO pgdbm_deneme VALUES (1)").await?;
        tx.rollback().await?;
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
            cagir(&d.hedef, vec!["ac".into(), d.is], 60).await?;
            Ok(Json(json!({"tamam": true, "dbs": v})))
        }
        Err(e) => {
            cagir(&d.hedef, vec!["test_hatasi".into(), d.is], 600).await?;
            Ok(Json(json!({"tamam": false, "neden": e.0})))
        }
    }
}
