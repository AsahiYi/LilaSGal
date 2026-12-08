// [dsh 20261209] Emit a minimal, engine-loadable Siglus project (Scene.pck + Gameexe.dat)
// for on-device bring-up of siglus_rs. Mirrors crates/siglus_scene_vm/tests/host_exit.rs.
// Run: LILAS_SIGLUS_PROBE_OUT=/tmp/LilaSiglusProbe cargo test -p siglus_scene_vm --test emit_probe_project -- --nocapture
#[path = "support/scene_fixture.rs"]
mod scene_fixture;

use scene_fixture::{Code, gameexe, scene_chunk, scene_pack};
use std::fs;

#[test]
fn emit_probe_project() {
    let out = match std::env::var("LILAS_SIGLUS_PROBE_OUT") {
        Ok(v) if !v.is_empty() => std::path::PathBuf::from(v),
        _ => {
            eprintln!("LILAS_SIGLUS_PROBE_OUT not set, skipping");
            return;
        }
    };
    fs::create_dir_all(&out).expect("create out dir");
    let start = Code::default().line(1).eof();
    let menu = Code::default().line(1).eof();
    fs::write(
        out.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&start, &[])), ("menu", scene_chunk(&menu, &[]))]),
    )
    .expect("write Scene.pck");
    fs::write(out.join("Gameexe.dat"), gameexe(1280, "menu")).expect("write Gameexe.dat");
    println!("emitted probe project at {}", out.display());
}
