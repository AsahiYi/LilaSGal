// [dsh 20261209] Dev helper: print the engine detection report for a directory.
// Run: LILAS_DETECT_DIR=/path/to/game cargo test --test detect_probe -- --nocapture
use std::path::PathBuf;

#[test]
fn detect_probe() {
    let dir = match std::env::var("LILAS_DETECT_DIR") {
        Ok(v) if !v.is_empty() => PathBuf::from(v),
        _ => {
            eprintln!("LILAS_DETECT_DIR not set, skipping");
            return;
        }
    };
    let report = lilas_core::detector::detect_game_dir(&dir).expect("detect failed");
    println!("--- detection report for {} ---", dir.display());
    println!("{:#?}", report);
}
