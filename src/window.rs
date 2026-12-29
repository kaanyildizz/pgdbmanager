//! App window (WebView2). Page and API go through an in-process protocol: no port.
//! PDF is printed by a hidden second view, from memory.
use axum::{body::Body, Router};
use base64::{prelude::BASE64_STANDARD, Engine};
use std::{
    borrow::Cow,
    collections::HashMap,
    path::PathBuf,
    sync::{Mutex, OnceLock},
};
use tao::{
    dpi::LogicalSize,
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoopBuilder, EventLoopProxy},
    platform::windows::{IconExtWindows, WindowExtWindows},
    window::{Icon, WindowBuilder},
};
use tokio::sync::oneshot::{channel, Sender};
use tower::ServiceExt;
use webview2_com::CallDevToolsProtocolMethodCompletedHandler;
use windows_core::HSTRING;
use wry::{http::Response, NewWindowResponse, PageLoadEvent, WebContext, WebView, WebViewBuilder, WebViewExtWindows};

type Pdf = Result<Vec<u8>, String>;
enum Ev {
    /// WebView2 asked for the page, so its address was not lost
    Yolda,
    Ready,
    Start(String, Sender<Pdf>),
    Loaded(u64),
    /// some seconds went by; is the page there?
    Yokla,
    Done(u64, Pdf),
}
static PROXY: OnceLock<Mutex<EventLoopProxy<Ev>>> = OnceLock::new();

pub async fn pdf(html: String) -> Pdf {
    let (tx, rx) = channel();
    if let Some(p) = PROXY.get() {
        let _ = p.lock().unwrap().send_event(Ev::Start(html, tx));
    }
    rx.await.unwrap_or_else(|_| Err("PDF oluşmadı".into()))
}

fn print(v: &WebView, id: u64, px: EventLoopProxy<Ev>) {
    let done = px.clone();
    let cb = CallDevToolsProtocolMethodCompletedHandler::create(Box::new(move |res, text: String| {
        let out = res.map_err(|e| e.to_string()).and_then(|_| {
            let v: serde_json::Value = serde_json::from_str(&text).map_err(|e| e.to_string())?;
            BASE64_STANDARD.decode(v["data"].as_str().unwrap_or("")).map_err(|e| e.to_string())
        });
        let _ = done.send_event(Ev::Done(id, out));
        Ok(())
    }));
    let (name, args) = (HSTRING::from("Page.printToPDF"), HSTRING::from(r#"{"preferCSSPageSize":true,"printBackground":true}"#));
    // SAFETY: plain COM call on the UI thread; strings live past the call
    if let Err(e) = unsafe { v.webview().CallDevToolsProtocolMethod(&name, &args, &cb) } {
        let _ = px.send_event(Ev::Done(id, Err(e.to_string())));
    }
}

/// Folder of this user for web data and kept settings. Never next to the exe.
pub fn data_dir() -> PathBuf {
    std::env::var_os("LOCALAPPDATA").map_or_else(std::env::temp_dir, PathBuf::from).join("pgdbmanager")
}

/// What both views share: leaves no trace on disk, can go nowhere else.
fn view<'a>(ctx: &'a mut WebContext, home: &'static str) -> WebViewBuilder<'a> {
    WebViewBuilder::new_with_web_context(ctx)
        .with_incognito(true)
        .with_devtools(cfg!(debug_assertions))
        .with_general_autofill_enabled(false)
        .with_navigation_handler(move |u| u.starts_with(home))
        .with_new_window_req_handler(|_, _| NewWindowResponse::Deny)
        .with_url(home)
}

/// Looks for the page this many times, five seconds apart.
const DENEME: u32 = 12;
const HOME: &str = "http://app.localhost/";

/// Own window. Close it and the whole app ends.
pub fn run(app: Router, rt: tokio::runtime::Handle) -> Result<(), Box<dyn std::error::Error>> {
    let ev = EventLoopBuilder::<Ev>::with_user_event().build();
    let px = ev.create_proxy();
    let win = WindowBuilder::new()
        .with_title(concat!("pgdbmanager ", env!("CARGO_PKG_VERSION")))
        .with_window_icon(Icon::from_resource(1, None).ok())
        .with_inner_size(LogicalSize::new(1280.0, 820.0))
        .with_visible(false)
        .build(&ev)?;
    crate::sor::PENCERE.store(win.hwnd(), std::sync::atomic::Ordering::Relaxed);
    let mut ctx = WebContext::new(Some(data_dir()));
    let (ready, asked) = (px.clone(), px.clone());
    let main = view(&mut ctx, HOME)
        .with_on_page_load_handler(move |event, url| {
            if matches!(event, PageLoadEvent::Finished) && url.starts_with(HOME) {
                let _ = ready.send_event(Ev::Ready);
            }
        })
        .with_asynchronous_custom_protocol("app".into(), move |_, req, out| {
            let app = app.clone();
            if req.uri().path() == "/" {
                let _ = asked.send_event(Ev::Yolda);
            }
            rt.spawn(async move {
                let (head, body) = app.oneshot(req.map(Body::from)).await.unwrap_or_else(|e| match e {}).into_parts();
                let bytes = axum::body::to_bytes(body, usize::MAX).await.unwrap_or_default();
                out.respond(Response::from_parts(head, bytes.to_vec()));
            });
        })
        .build(&win)?;
    let _ = PROXY.set(Mutex::new(px.clone()));
    // On a busy machine WebView2 can lose the first address it is given and stay blank. The window is shown only
    // with its page, so without this the program would run on with nothing on the screen.
    let again = px.clone();
    std::thread::spawn(move || {
        for _ in 0..DENEME {
            std::thread::sleep(std::time::Duration::from_secs(5));
            if again.send_event(Ev::Yokla).is_err() {
                return;
            }
        }
    });
    let (mut shown, mut yolda, mut tries) = (false, false, 0);
    let (mut jobs, mut next) = (HashMap::<u64, (WebView, Sender<Pdf>)>::new(), 0u64);
    ev.run(move |e, _, flow| {
        *flow = ControlFlow::Wait;
        match e {
            Event::WindowEvent { event: WindowEvent::CloseRequested, .. } => {
                // all state is in memory and queries are read only: no need to wait for a tidy browser exit
                std::process::exit(0)
            }
            Event::UserEvent(Ev::Yokla) if !shown => {
                tries += 1;
                // asked for since the last look: slow, not lost. Asking again would only stop it
                if tries == DENEME || !std::mem::take(&mut yolda) && main.load_url(HOME).is_err() {
                    crate::fail("Uygulamanın sayfası açılamadı. Bilgisayar çok meşgul olabilir: programı kapatıp yeniden aç. Sürerse Microsoft Edge WebView2 Runtime'ı onar.");
                }
            }
            Event::UserEvent(Ev::Yolda) => yolda = true,
            Event::UserEvent(Ev::Ready) => {
                shown = true;
                win.set_maximized(true);
                win.set_visible(true);
            }
            Event::UserEvent(Ev::Start(html, tx)) => {
                // a print that timed out has nobody waiting: close its hidden view
                jobs.retain(|_, (_, waiting)| !waiting.is_closed());
                next += 1;
                let (id, p) = (next, px.clone());
                let made = view(&mut ctx, "http://doc.localhost/")
                    .with_custom_protocol("doc".into(), move |_, _| {
                        Response::builder()
                            .header("content-type", "text/html; charset=utf-8")
                            .header("content-security-policy", "default-src 'none'; style-src 'unsafe-inline'; img-src data:")
                            .body(Cow::from(html.clone().into_bytes()))
                            .unwrap()
                    })
                    .with_visible(false)
                    .with_focused(false)
                    .with_on_page_load_handler(move |k, _| {
                        if matches!(k, PageLoadEvent::Finished) {
                            let _ = p.send_event(Ev::Loaded(id));
                        }
                    })
                    .build_as_child(&win);
                match made {
                    Ok(v) => drop(jobs.insert(id, (v, tx))),
                    Err(e) => drop(tx.send(Err(e.to_string()))),
                }
            }
            Event::UserEvent(Ev::Loaded(id)) => {
                if let Some((v, _)) = jobs.get(&id) {
                    print(v, id, px.clone());
                }
            }
            Event::UserEvent(Ev::Done(id, out)) => {
                if let Some((_, tx)) = jobs.remove(&id) {
                    let _ = tx.send(out);
                }
            }
            _ => {}
        }
    })
}
