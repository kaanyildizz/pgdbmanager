//! The one door to a database. The password leaves this computer only as a SCRAM proof, which is worthless to
//! whoever reads it. The driver would also answer a server that asks for the password in the clear, so the
//! first messages are read here before the driver sees them.
use crate::{gizli, Conn, E, R};
use sha2::{Digest, Sha256};
use std::{
    collections::HashMap,
    future::Future,
    io,
    path::PathBuf,
    pin::Pin,
    sync::{Arc, Mutex},
    task::{ready, Context, Poll},
    time::Duration,
};
use tokio::{
    io::{AsyncRead, AsyncWrite, BufReader, ReadBuf},
    net::TcpStream,
    time::timeout,
};
use tokio_postgres::{
    config::SslMode,
    tls::{ChannelBinding, TlsConnect, TlsStream},
    Client, Config,
};

/// Why this program itself refused the connection: shown to the user as it is.
#[derive(Debug)]
pub struct Ret(pub String);
impl std::fmt::Display for Ret {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}
impl std::error::Error for Ret {}
/// Our own words inside a driver error, if it was us who stopped.
pub fn neden(e: &tokio_postgres::Error) -> Option<String> {
    let s = std::error::Error::source(e)?;
    let r = s.downcast_ref::<Ret>().or_else(|| s.downcast_ref::<io::Error>()?.get_ref()?.downcast_ref::<Ret>());
    r.map(|r| r.0.clone())
}

/// Written down for a server that was met without TLS.
const TLSSIZ: &str = "-";
/// The certificate each server showed first, as known_hosts does for ssh. Most servers have one that nobody
/// signed, so the check that helps is: still the same one?
fn sunucular() -> PathBuf {
    crate::window::data_dir().join("sunucular.bin")
}
fn taninan() -> HashMap<String, String> {
    gizli::dosya_oku(&sunucular()).and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default()
}

/// Rounds of the hash behind a SCRAM proof: PostgreSQL's own default. A false server may ask for one round,
/// to guess the password from the proof thousands of times faster.
const EN_AZ_TUR: u32 = 4096;

enum Hal {
    /// the server's one letter answer to "do you speak TLS?"
    Cevap,
    /// PostgreSQL messages, until the login is through: head read so far, bytes of the message still to come
    Giris(Vec<u8>, usize),
    /// the server's part of the password proof, still being read
    Kanit(Vec<u8>, usize),
    Acik,
}
struct Kapi<S> {
    s: S,
    hal: Hal,
    /// said when the server has no TLS and must have it
    tls_sart: Option<String>,
    /// a salted md5 of the password may be sent: inside TLS, or to this very computer
    md5: bool,
}
impl<S> Kapi<S> {
    fn bak(&mut self, b: &[u8]) -> Result<(), Ret> {
        for &x in b {
            match &mut self.hal {
                Hal::Acik => return Ok(()),
                Hal::Cevap if x == b'S' => self.hal = Hal::Acik, // the TLS stream has a door of its own
                Hal::Cevap => match self.tls_sart.take() {
                    Some(m) => return Err(Ret(m)),
                    None => self.hal = Hal::Giris(vec![], 0),
                },
                Hal::Kanit(m, kalan) => {
                    m.push(x);
                    *kalan -= 1;
                    if *kalan == 0 {
                        let tur = std::str::from_utf8(m).ok().and_then(|m| m.split(',').find_map(|p| p.strip_prefix("i=")?.parse::<u32>().ok()));
                        if tur.is_none_or(|t| t < EN_AZ_TUR) {
                            return Err(Ret(format!("Sunucu parola kanıtını zayıf ayarla istiyor (scram_iterations en az {EN_AZ_TUR} olmalı); böyle bir kanıttan parola kolay bulunur. Gönderilmedi. Ayar yükseltildikten sonra bu kullanıcının parolası da yeniden verilmeli; uygulamanın iki kullanıcısı için İlk kurulum'u yeni parolayla çalıştır.")));
                        }
                        self.hal = Hal::Giris(vec![], 0);
                    }
                }
                Hal::Giris(_, kalan) if *kalan > 0 => *kalan -= 1,
                Hal::Giris(bas, kalan) => {
                    bas.push(x);
                    let n = |i: usize, b: &[u8]| u32::from_be_bytes([b[i], b[i + 1], b[i + 2], b[i + 3]]);
                    if bas.len() == 5 && bas[0] != b'R' {
                        *kalan = (n(1, bas) as usize).saturating_sub(4);
                        bas.clear();
                    } else if bas.len() == 9 {
                        let (len, kod) = (n(1, bas) as usize, n(5, bas));
                        match kod {
                            0 => {
                                self.hal = Hal::Acik;
                                return Ok(());
                            }
                            3 => return Err(Ret("Sunucu parolayı açık metin istiyor (pg_hba.conf'ta \"password\", LDAP ya da PAM). Parola gönderilmedi. pg_hba.conf'ta scram-sha-256 kullanılmalı.".into())),
                            5 if !self.md5 => return Err(Ret("Sunucu parolayı şifresiz bağlantıda md5 ile istiyor; bu özet kolay kırılır. Parola gönderilmedi. Sunucuda TLS açılmalı ya da kullanıcının parolası SCRAM ile yenilenmeli.".into())),
                            // SASLContinue
                            11 if (9..4096).contains(&len) => self.hal = Hal::Kanit(vec![], len - 8),
                            11 => return Err(Ret("Sunucunun giriş yanıtı bozuk".into())),
                            _ => {
                                *kalan = len.saturating_sub(8);
                                bas.clear();
                            }
                        }
                    }
                }
            }
        }
        Ok(())
    }
}
impl<S: AsyncRead + Unpin> AsyncRead for Kapi<S> {
    fn poll_read(mut self: Pin<&mut Self>, cx: &mut Context<'_>, buf: &mut ReadBuf<'_>) -> Poll<io::Result<()>> {
        let n = buf.filled().len();
        ready!(Pin::new(&mut self.s).poll_read(cx, buf))?;
        if !matches!(self.hal, Hal::Acik) {
            self.bak(&buf.filled()[n..]).map_err(io::Error::other)?;
        }
        Poll::Ready(Ok(()))
    }
}
impl<S: AsyncWrite + Unpin> AsyncWrite for Kapi<S> {
    fn poll_write(mut self: Pin<&mut Self>, cx: &mut Context<'_>, b: &[u8]) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.s).poll_write(cx, b)
    }
    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.s).poll_flush(cx)
    }
    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.s).poll_shutdown(cx)
    }
}
type Tls<S> = tokio_native_tls::TlsStream<BufReader<S>>;
impl<S: AsyncRead + AsyncWrite + Unpin> TlsStream for Kapi<Tls<S>> {
    // ties the password proof to this very TLS connection: somebody in between can not pass it on
    fn channel_binding(&self) -> ChannelBinding {
        self.s.get_ref().tls_server_end_point().ok().flatten().map_or_else(ChannelBinding::none, ChannelBinding::tls_server_end_point)
    }
}

struct Acan {
    tls: tokio_native_tls::TlsConnector,
    host: String,
    /// certificate known for this server
    bilinen: Option<String>,
    /// certificate seen now
    gorulen: Arc<Mutex<String>>,
}
type Hata = Box<dyn std::error::Error + Send + Sync>;
impl<S: AsyncRead + AsyncWrite + Unpin + Send + 'static> TlsConnect<S> for Acan {
    type Stream = Kapi<Tls<S>>;
    type Error = Hata;
    type Future = Pin<Box<dyn Future<Output = Result<Self::Stream, Hata>> + Send>>;
    fn connect(self, s: S) -> Self::Future {
        Box::pin(async move {
            let s = self.tls.connect(&self.host, BufReader::with_capacity(8192, s)).await?;
            let der = s.get_ref().peer_certificate()?.ok_or("sunucu sertifika göstermedi")?.to_der()?;
            let iz: String = Sha256::digest(&der).iter().map(|b| format!("{b:02x}")).collect();
            if self.bilinen.is_some_and(|b| b != iz) {
                return Err(Ret(format!("Sunucunun TLS sertifikası değişmiş; bağlanılmadı ve parola gönderilmedi. Sunucu yeniden kurulduysa ya da sertifikası yenilendiyse olağandır, yoksa araya giren olabilir. Yeni sertifikanın SHA-256 özeti: {iz}")).into());
            }
            *self.gorulen.lock().unwrap() = iz;
            Ok(Kapi { s, hal: Hal::Giris(vec![], 0), tls_sart: None, md5: true })
        })
    }
}

pub async fn baglan(c: &Conn) -> R<Client> {
    let mut cfg = Config::new();
    cfg.user(&c.user).password(c.password.ac()).dbname(&c.db).application_name("pgdbmanager");
    let tcp = timeout(Duration::from_secs(10), TcpStream::connect((c.host.trim(), c.port))).await;
    let tcp = tcp.map_err(|_| "Sunucuya bağlanılamadı: yanıt vermedi")?.map_err(|e| format!("Sunucuya bağlanılamadı: {e}"))?;
    let io = |e: io::Error| E(e.to_string());
    tcp.set_nodelay(true).map_err(io)?;
    // a firewall that drops quiet connections must not leave the next click hanging
    socket2::SockRef::from(&tcp).set_tcp_keepalive(&socket2::TcpKeepalive::new().with_time(Duration::from_secs(30))).map_err(io)?;
    let burada = tcp.peer_addr().map_err(io)?.ip().is_loopback();

    let ad = format!("{}:{}", c.host.trim().to_lowercase(), c.port);
    let once = taninan().remove(&ad);
    // the certificate it must show; none for a server not met before or met without TLS
    let bilinen = match c.kabul.as_str() {
        _ if c.herhangi => None,
        "" => once.clone(),
        k => Some(k.to_string()),
    };
    let bilinen = bilinen.filter(|b| b != TLSSIZ);
    let tls_sart = if bilinen.is_some() {
        Some("Bu sunucuya daha önce şifreli (TLS) bağlanılmıştı, şimdi şifresiz yanıt veriyor; bağlanılmadı ve parola gönderilmedi. Sunucuda TLS bilerek kapatıldıysa olağandır, yoksa araya giren olabilir.".into())
    } else if c.tls_sart && !burada {
        Some("Bu sunucuda TLS kapalı: bağlantı şifrelenmez, ağı dinleyen biri yapılan işlemi görebilir. Yönetici parolası gönderilmedi.".into())
    } else if !matches!(c.ssl.as_str(), "disable" | "prefer") {
        Some("Sunucu TLS desteklemiyor".into())
    } else {
        None
    };
    let kapali = c.ssl == "disable" && tls_sart.is_none();
    cfg.ssl_mode(if kapali { SslMode::Disable } else { SslMode::Prefer });

    let lax = c.ssl != "verify";
    let mut t = native_tls::TlsConnector::builder();
    t.min_protocol_version(Some(native_tls::Protocol::Tlsv12)).danger_accept_invalid_certs(lax).danger_accept_invalid_hostnames(lax);
    let gorulen = Arc::new(Mutex::new(TLSSIZ.to_string()));
    let acan = Acan { tls: t.build().map_err(|e| e.to_string())?.into(), host: c.host.trim().into(), bilinen, gorulen: gorulen.clone() };
    let hal = if kapali { Hal::Giris(vec![], 0) } else { Hal::Cevap };
    let kapi = Kapi { s: tcp, hal, tls_sart, md5: burada };
    let (cl, conn) = timeout(Duration::from_secs(60), cfg.connect_raw(kapi, acan)).await.map_err(|_| "Sunucu girişe yanıt vermedi")??;
    tokio::spawn(conn);

    // only after a login that worked: a wrong address must not be written down
    let iz = gorulen.lock().unwrap().clone();
    // and what the test after an upgrade let through is for the user to accept, not for us
    if once.as_deref() != Some(&iz) && !(c.herhangi && once.is_some()) {
        let mut m = taninan();
        m.insert(ad, iz);
        gizli::dosya_yaz(&sunucular(), &serde_json::to_string(&m).map_err(|e| e.to_string())?).map_err(io)?;
    }
    Ok(cl)
}
