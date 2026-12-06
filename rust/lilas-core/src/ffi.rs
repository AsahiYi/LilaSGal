use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::catch_unwind;
use std::path::Path;

use crate::detector::{detect_game_dir, DetectionReport};
use crate::tools::{copy_dir_safe, ensure_krkr_startup_tjs, STATUS_ERR_INVALID_ARG};
use crate::{CORE_ABI_VERSION, CORE_VERSION};

const STATUS_ERR_INTERNAL: i32 = -99;

fn to_c_string_ptr(s: String) -> *mut c_char {
    match CString::new(s) {
        Ok(cs) => cs.into_raw(),
        Err(_) => CString::new("{\"error\":\"interior_nul\"}")
            .unwrap()
            .into_raw(),
    }
}

unsafe fn cstr_to_str<'a>(ptr: *const c_char) -> Option<&'a str> {
    if ptr.is_null() {
        return None;
    }
    CStr::from_ptr(ptr).to_str().ok()
}

fn json_escape(input: &str) -> String {
    let mut out = String::with_capacity(input.len() + 8);
    out.push('"');
    for ch in input.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                use std::fmt::Write;
                let _ = write!(&mut out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn report_to_json(r: &DetectionReport) -> String {
    let mut s = String::with_capacity(512);
    s.push('{');
    s.push_str("\"engine_id\":");
    s.push_str(&json_escape(&r.engine_id));
    s.push_str(",\"engine_name\":");
    s.push_str(&json_escape(&r.engine_name));
    s.push_str(",\"render_mode\":");
    s.push_str(&json_escape(r.render_mode.as_str()));
    s.push_str(",\"stage\":");
    s.push_str(&r.stage.to_string());
    s.push_str(",\"confidence\":");
    s.push_str(&r.confidence.to_string());
    s.push_str(",\"title\":");
    s.push_str(&json_escape(&r.title));
    s.push_str(",\"entry_file\":");
    s.push_str(&json_escape(&r.entry_file));
    s.push_str(",\"cover_rel_path\":");
    s.push_str(&json_escape(&r.cover_rel_path));
    s.push_str(",\"recommended_encoding\":");
    s.push_str(&json_escape(&r.recommended_encoding));
    s.push_str(",\"needs_startup_tjs\":");
    s.push_str(if r.needs_startup_tjs { "true" } else { "false" });

    s.push_str(",\"signals\":[");
    for (idx, sig) in r.signals.iter().enumerate() {
        if idx > 0 {
            s.push(',');
        }
        s.push_str(&json_escape(sig));
    }
    s.push(']');

    s.push_str(",\"candidates\":[");
    for (idx, c) in r.candidates.iter().enumerate() {
        if idx > 0 {
            s.push(',');
        }
        s.push_str("{\"engine_id\":");
        s.push_str(&json_escape(c.engine_id));
        s.push_str(",\"engine_name\":");
        s.push_str(&json_escape(c.engine_name));
        s.push_str(",\"confidence\":");
        s.push_str(&c.confidence.to_string());
        s.push('}');
    }
    s.push_str("]}");
    s
}

#[no_mangle]
pub extern "C" fn lilas_core_abi_version() -> u32 {
    CORE_ABI_VERSION
}

#[no_mangle]
pub extern "C" fn lilas_core_version_string() -> *mut c_char {
    let text = format!("{CORE_VERSION} (lilas-core abi v{CORE_ABI_VERSION})");
    to_c_string_ptr(text)
}

#[no_mangle]
pub extern "C" fn lilas_string_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        let _ = catch_unwind(|| unsafe {
            let _ = CString::from_raw(ptr);
        });
    }
}

#[no_mangle]
pub extern "C" fn lilas_detect_game_json(game_root_utf8: *const c_char) -> *mut c_char {
    let res = catch_unwind(|| {
        let Some(root_str) = (unsafe { cstr_to_str(game_root_utf8) }) else {
            return "{\"error\":\"invalid_utf8_path\"}".to_string();
        };
        match detect_game_dir(Path::new(root_str)) {
            Ok(report) => report_to_json(&report),
            Err(msg) => format!("{{\"error\":{}}}", json_escape(&msg)),
        }
    });
    match res {
        Ok(json) => to_c_string_ptr(json),
        Err(_) => to_c_string_ptr("{\"error\":\"panic\"}".to_string()),
    }
}

#[no_mangle]
pub extern "C" fn lilas_ensure_krkr_startup_tjs(game_root_utf8: *const c_char) -> i32 {
    catch_unwind(|| {
        let Some(root_str) = (unsafe { cstr_to_str(game_root_utf8) }) else {
            return STATUS_ERR_INVALID_ARG;
        };
        ensure_krkr_startup_tjs(Path::new(root_str))
    })
    .unwrap_or(STATUS_ERR_INTERNAL)
}

#[no_mangle]
pub extern "C" fn lilas_backup_save_dir(
    save_dir_utf8: *const c_char,
    backup_dir_utf8: *const c_char,
) -> i32 {
    catch_unwind(|| {
        let Some(src) = (unsafe { cstr_to_str(save_dir_utf8) }) else {
            return STATUS_ERR_INVALID_ARG;
        };
        let Some(dst) = (unsafe { cstr_to_str(backup_dir_utf8) }) else {
            return STATUS_ERR_INVALID_ARG;
        };
        copy_dir_safe(Path::new(src), Path::new(dst))
    })
    .unwrap_or(STATUS_ERR_INTERNAL)
}

#[no_mangle]
pub extern "C" fn lilas_restore_save_dir(
    backup_dir_utf8: *const c_char,
    save_dir_utf8: *const c_char,
) -> i32 {
    catch_unwind(|| {
        let Some(src) = (unsafe { cstr_to_str(backup_dir_utf8) }) else {
            return STATUS_ERR_INVALID_ARG;
        };
        let Some(dst) = (unsafe { cstr_to_str(save_dir_utf8) }) else {
            return STATUS_ERR_INVALID_ARG;
        };
        copy_dir_safe(Path::new(src), Path::new(dst))
    })
    .unwrap_or(STATUS_ERR_INTERNAL)
}
