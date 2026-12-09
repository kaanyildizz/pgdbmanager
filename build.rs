use embed_manifest::{embed_manifest, manifest::ExecutionLevel, new_manifest};

/// Release exe asks for admin. Debug exe does not, so dev stays easy.
fn main() {
    if std::env::var_os("CARGO_CFG_WINDOWS").is_some() {
        let lvl = if std::env::var("PROFILE").unwrap() == "release" { ExecutionLevel::RequireAdministrator } else { ExecutionLevel::AsInvoker };
        embed_manifest(new_manifest("pgdbmanager").requested_execution_level(lvl)).expect("manifest");
        winresource::WindowsResource::new().set_icon("src/app.ico").compile().expect("icon");
    }
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed=src/app.ico");
}
