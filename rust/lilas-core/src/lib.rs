//! LilaSGal clean-room Rust core (`lilas-core`).
//!
//! Zero third-party crate dependencies in Stage 0:
//! - Bounded I/O binary + structural detector for 20+ visual novel engines
//! - KiriKiri `startup.tjs` safety helper
//! - Save directory snapshot backup & restore with symlink/traversal guards
//! - Panic-safe C ABI v1 exports matching `include/lilas_core.h`

pub mod detector;
pub mod ffi;
pub mod tools;

pub const CORE_ABI_VERSION: u32 = 1;
pub const CORE_VERSION: &str = env!("CARGO_PKG_VERSION");
