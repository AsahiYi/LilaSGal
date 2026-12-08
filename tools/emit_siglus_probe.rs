// [dsh 20261209] Emit a minimal, engine-loadable Siglus project whose scene stays on screen
// (it opens the system menu and waits), so we can visually verify rendering.
// Run: LILAS_SIGLUS_PROBE_OUT=/tmp/LilaSiglusProbe cargo test -p siglus_scene_vm --test emit_probe_project -- --nocapture
#[path = "support/scene_fixture.rs"]
mod scene_fixture;

use scene_fixture::{Code, gameexe, scene_chunk, scene_pack};
use siglus_scene_vm::runtime::forms::codes::{ELM_GLOBAL_SYSCOM, syscom_op};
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

    // start: one text line, then open the syscom menu (blocks waiting for input -> stays on screen)
    let mut start = Code::default();
    start.line(1);
    start.command(&[ELM_GLOBAL_SYSCOM, syscom_op::CALL_SYSCOM_MENU], &[]);
    let start = start.eof();
    let menu = Code::default().line(1).eof();

    fs::write(
        out.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&start, &[])), ("menu", scene_chunk(&menu, &[]))]),
    )
    .expect("write Scene.pck");
    fs::write(out.join("Gameexe.dat"), gameexe(1280, "menu")).expect("write Gameexe.dat");
    println!("emitted probe project at {} (scene waits in syscom menu)", out.display());
}
