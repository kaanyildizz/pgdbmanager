use embed_manifest::{embed_manifest, manifest::ExecutionLevel, new_manifest};

/// Exe runs as the user who opens it: it only reads the database, so it never asks for admin.
fn main() {
    if std::env::var_os("CARGO_CFG_WINDOWS").is_some() {
        embed_manifest(new_manifest("pgdbmanager").requested_execution_level(ExecutionLevel::AsInvoker)).expect("manifest");
        winresource::WindowsResource::new().set_icon("src/app.ico").compile().expect("icon");
    }
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed=src/app.ico");
}
