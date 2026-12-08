use std::collections::HashMap;
use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};

const MAX_ENTRIES: usize = 2048;
const MAX_HEADER_READS: usize = 512;
const MAX_TOTAL_BYTES: usize = 4 * 1024 * 1024;
const HEADER_PROBE_LEN: usize = 64;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RenderMode {
    Unknown,
    NativeView,
    CpuRgba8,
    WebView,
}

impl RenderMode {
    pub fn as_str(self) -> &'static str {
        match self {
            RenderMode::Unknown => "unknown",
            RenderMode::NativeView => "native_view",
            RenderMode::CpuRgba8 => "cpu_rgba8",
            RenderMode::WebView => "webview",
        }
    }
}

#[derive(Debug, Clone)]
pub struct Candidate {
    pub engine_id: &'static str,
    pub engine_name: &'static str,
    pub render_mode: RenderMode,
    pub stage: u8,
    pub confidence: u8,
    pub entry_file: Option<String>,
    pub signals: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct DetectionReport {
    pub engine_id: String,
    pub engine_name: String,
    pub render_mode: RenderMode,
    pub stage: u8,
    pub confidence: u8,
    pub title: String,
    pub entry_file: String,
    pub cover_rel_path: String,
    pub recommended_encoding: String,
    pub needs_startup_tjs: bool,
    pub signals: Vec<String>,
    pub candidates: Vec<Candidate>,
}

struct ScanBudget {
    entries_seen: usize,
    headers_read: usize,
    bytes_read: usize,
}

impl ScanBudget {
    fn new() -> Self {
        Self {
            entries_seen: 0,
            headers_read: 0,
            bytes_read: 0,
        }
    }

    fn read_header(&mut self, path: &Path, len: usize) -> Option<Vec<u8>> {
        if self.headers_read >= MAX_HEADER_READS || self.bytes_read >= MAX_TOTAL_BYTES {
            return None;
        }
        let capped = len.min(MAX_TOTAL_BYTES - self.bytes_read);
        let mut f = File::open(path).ok()?;
        let mut buf = vec![0u8; capped];
        let n = f.read(&mut buf).ok()?;
        buf.truncate(n);
        self.headers_read += 1;
        self.bytes_read += n;
        Some(buf)
    }
}

struct EngineMeta {
    id: &'static str,
    name: &'static str,
    mode: RenderMode,
    stage: u8,
}

fn engine_meta(id: &str) -> EngineMeta {
    match id {
        "ethornell" => EngineMeta { id: "ethornell", name: "BGI / Ethornell", mode: RenderMode::NativeView, stage: 1 },
        "siglus" => EngineMeta { id: "siglus", name: "SiglusEngine", mode: RenderMode::NativeView, stage: 1 },
        "reallive" => EngineMeta { id: "reallive", name: "RealLive / AVG32 / UK2", mode: RenderMode::CpuRgba8, stage: 1 },
        "softpal" => EngineMeta { id: "softpal", name: "SoftPAL", mode: RenderMode::CpuRgba8, stage: 1 },
        "fvp" => EngineMeta { id: "fvp", name: "FVP (Favorite)", mode: RenderMode::NativeView, stage: 1 },
        "tyrano" => EngineMeta { id: "tyrano", name: "TyranoScript", mode: RenderMode::WebView, stage: 1 },
        "krkr" => EngineMeta { id: "krkr", name: "KiriKiri 2 / Z", mode: RenderMode::CpuRgba8, stage: 2 },
        "cmvs" => EngineMeta { id: "cmvs", name: "CMVS / CVNS", mode: RenderMode::CpuRgba8, stage: 3 },
        "musica" => EngineMeta { id: "musica", name: "Musica (minori)", mode: RenderMode::CpuRgba8, stage: 3 },
        "artemis" => EngineMeta { id: "artemis", name: "Artemis", mode: RenderMode::CpuRgba8, stage: 3 },
        "flash" => EngineMeta { id: "flash", name: "Flash (Ruffle)", mode: RenderMode::NativeView, stage: 3 },
        "mages" => EngineMeta { id: "mages", name: "MAGES. / 5pb.", mode: RenderMode::CpuRgba8, stage: 3 },
        "n2system" => EngineMeta { id: "n2system", name: "N2System (Nitro+)", mode: RenderMode::CpuRgba8, stage: 3 },
        "leaf" => EngineMeta { id: "leaf", name: "Leaf / WA2", mode: RenderMode::CpuRgba8, stage: 3 },
        "onscripter" => EngineMeta { id: "onscripter", name: "NScripter / ONScripter", mode: RenderMode::CpuRgba8, stage: 3 },
        "system4" => EngineMeta { id: "system4", name: "AliceSoft System 4", mode: RenderMode::CpuRgba8, stage: 3 },
        "catsystem2" => EngineMeta { id: "catsystem2", name: "CatSystem2", mode: RenderMode::CpuRgba8, stage: 3 },
        "majiro" => EngineMeta { id: "majiro", name: "Majiro", mode: RenderMode::CpuRgba8, stage: 3 },
        "advhd" => EngineMeta { id: "advhd", name: "WillPlus / AdvHD", mode: RenderMode::CpuRgba8, stage: 3 },
        "lucifen" => EngineMeta { id: "lucifen", name: "Lucifen", mode: RenderMode::CpuRgba8, stage: 3 },
        "adv32" => EngineMeta { id: "adv32", name: "CIRCUS ADV32", mode: RenderMode::CpuRgba8, stage: 3 },
        "qlie" => EngineMeta { id: "qlie", name: "QLIE", mode: RenderMode::CpuRgba8, stage: 3 },
        "renpy" => EngineMeta { id: "renpy", name: "Ren'Py", mode: RenderMode::CpuRgba8, stage: 3 },
        _ => EngineMeta { id: "unknown", name: "Unknown Engine", mode: RenderMode::Unknown, stage: 0 },
    }
}

fn add_score(
    scores: &mut HashMap<&'static str, (u8, Vec<String>, Option<String>)>,
    id: &'static str,
    pts: u8,
    signal: String,
    entry_file: Option<String>,
) {
    let slot = scores.entry(id).or_insert_with(|| (0, Vec::new(), None));
    slot.0 = slot.0.saturating_add(pts).min(100);
    if slot.1.len() < 8 && !slot.1.contains(&signal) {
        slot.1.push(signal);
    }
    if slot.2.is_none() && entry_file.is_some() {
        slot.2 = entry_file;
    }
}

fn looks_chinese_hint(name_lower: &str) -> bool {
    let keywords = ["chs", "cht", "cn", "zh", "汉化", "中文", "简体", "繁體", "补丁", "gbk"];
    if keywords.iter().any(|k| name_lower.contains(k)) {
        return true;
    }
    // Check CJK Unified Ideographs in folder/file names (very common in Chinese hard-disk packs)
    name_lower.chars().any(|c| ('\u{4E00}'..='\u{9FFF}').contains(&c))
}

fn is_cover_ext(ext: &str) -> bool {
    matches!(ext, "png" | "jpg" | "jpeg" | "webp" | "bmp")
}

fn cover_priority(name_lower: &str) -> u8 {
    if name_lower.starts_with("cover.") || name_lower.starts_with("poster.") {
        100
    } else if name_lower.contains("cover") || name_lower.contains("title") {
        80
    } else if name_lower.contains("icon") || name_lower.contains("thumb") {
        60
    } else {
        20
    }
}

fn collect_scan_dirs(root: &Path) -> Vec<PathBuf> {
    let mut dirs = vec![root.to_path_buf()];
    let known_subdirs = [
        "data", "startdata", "game", "usrdir", "advdata", "pack", "tyrano", "savedata",
        "chs", "cn", "patch", "system", "resource", "resources",
        // [DSH-DETECT 20261209] SiglusEngine keeps its scenes in Scene/*.x
        "scene",
    ];
    if let Ok(rd) = fs::read_dir(root) {
        for entry in rd.flatten().take(128) {
            let Ok(ft) = entry.file_type() else { continue };
            if ft.is_symlink() || !ft.is_dir() {
                continue;
            }
            let name_lower = entry.file_name().to_string_lossy().to_lowercase();
            if known_subdirs.iter().any(|s| *s == name_lower) {
                let sub = entry.path();
                // Also inspect nested Data/pack or AdvData/MES
                if name_lower == "data" {
                    let pack = sub.join("pack");
                    if pack.is_dir() {
                        dirs.push(pack);
                    }
                } else if name_lower == "advdata" {
                    let mes = sub.join("MES");
                    if mes.is_dir() {
                        dirs.push(mes);
                    }
                    let mes_l = sub.join("mes");
                    if mes_l.is_dir() && mes_l != sub.join("MES") {
                        dirs.push(mes_l);
                    }
                }
                dirs.push(sub);
            }
        }
    }
    dirs
}

pub fn detect_game_dir(root: &Path) -> Result<DetectionReport, String> {
    if !root.exists() || !root.is_dir() {
        return Err(format!("directory not found: {}", root.display()));
    }

    let title = root
        .file_name()
        .map(|s| s.to_string_lossy().into_owned())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "Untitled Visual Novel".to_string());

    let mut budget = ScanBudget::new();
    let mut scores: HashMap<&'static str, (u8, Vec<String>, Option<String>)> = HashMap::new();

    let mut has_chinese_hint = looks_chinese_hint(&title.to_lowercase());
    let mut has_krkr_xp3 = false;
    let mut has_krkr_data_xp3 = false;
    let mut has_startup_tjs = false;
    let mut has_gameexe_ini = false;
    // [DSH-DETECT 20261209] SiglusEngine ships Gameexe.ini + Scene/*.x (no scene.pck)
    let mut has_scene_x = false;
    let mut has_seen_txt = false;
    let mut has_tyrano_dir = false;
    let mut has_index_html = false;
    let mut best_cover: Option<(u8, String)> = None;

    let scan_dirs = collect_scan_dirs(root);

    for dir in scan_dirs {
        if budget.entries_seen >= MAX_ENTRIES {
            break;
        }
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        for entry in rd.flatten() {
            if budget.entries_seen >= MAX_ENTRIES {
                break;
            }
            budget.entries_seen += 1;

            let Ok(ft) = entry.file_type() else { continue };
            if ft.is_symlink() {
                continue;
            }

            let path = entry.path();
            let rel = path
                .strip_prefix(root)
                .unwrap_or(&path)
                .to_string_lossy()
                .replace('\\', "/");
            let file_name = entry.file_name().to_string_lossy().into_owned();
            let lower = file_name.to_lowercase();

            if looks_chinese_hint(&lower) {
                has_chinese_hint = true;
            }

            if ft.is_dir() {
                if lower == "tyrano" {
                    has_tyrano_dir = true;
                }
                continue;
            }

            let ext = path
                .extension()
                .map(|e| e.to_string_lossy().to_lowercase())
                .unwrap_or_default();

            if is_cover_ext(&ext) {
                let prio = cover_priority(&lower);
                let replace = match &best_cover {
                    Some((best_p, _)) => prio > *best_p,
                    None => true,
                };
                if replace {
                    best_cover = Some((prio, rel.clone()));
                }
            }

            // [DSH-DETECT 20261209] remember Scene/*.x scene scripts.
            // NOTE: `lower` is the file *name*; the directory part lives in `rel`.
            if !has_scene_x && lower.ends_with(".x") {
                let rel_lower = rel.to_lowercase();
                if rel_lower.starts_with("scene/") || rel_lower.contains("/scene/") {
                    has_scene_x = true;
                }
            }

            // Filename-level high-signal markers
            match lower.as_str() {
                "startup.tjs" => {
                    has_startup_tjs = true;
                    add_score(&mut scores, "krkr", 45, format!("file:{rel}"), Some(rel.clone()));
                }
                "data.xp3" => {
                    has_krkr_data_xp3 = true;
                }
                "scene.pck" => {
                    add_score(&mut scores, "siglus", 70, format!("file:{rel}"), Some(rel.clone()));
                }
                "gameexe.dat" => {
                    add_score(&mut scores, "siglus", 35, format!("file:{rel}"), None);
                }
                "gameexe.ini" => {
                    has_gameexe_ini = true;
                }
                "seen.txt" => {
                    has_seen_txt = true;
                    add_score(&mut scores, "reallive", 65, format!("file:{rel}"), Some(rel.clone()));
                }
                "index.html" => {
                    has_index_html = true;
                }
                "0.txt" | "00.txt" | "nscript.dat" | "nscr_sec.dat" | "nscript.___" | "onscript.nt2" | "onscript.nt3" => {
                    add_score(&mut scores, "onscripter", 80, format!("file:{rel}"), Some(rel.clone()));
                }
                "script.lpk" => {
                    if let Some(hdr) = budget.read_header(&path, 16) {
                        if hdr.starts_with(b"LPK1") {
                            add_score(&mut scores, "lucifen", 90, format!("magic:LPK1({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "start.mes" => {
                    add_score(&mut scores, "adv32", 80, format!("file:{rel}"), Some(rel.clone()));
                }
                "script.src" | "text.dat" => {
                    add_score(&mut scores, "softpal", 40, format!("file:{rel}"), None);
                }
                "rio.arc" | "chip.arc" => {
                    add_score(&mut scores, "advhd", 55, format!("file:{rel}"), Some(rel.clone()));
                }
                "system40.ini" => {
                    add_score(&mut scores, "system4", 45, format!("file:{rel}"), None);
                }
                "keys.v2" => {
                    add_score(&mut scores, "musica", 55, format!("file:{rel}"), None);
                }
                _ => {}
            }

            // Binary magic inspection by extension
            match ext.as_str() {
                "xp3" => {
                    has_krkr_xp3 = true;
                    if let Some(hdr) = budget.read_header(&path, 16) {
                        const XP3_MAGIC: &[u8] = b"XP3\r\n \n\x1a\x8b\x67\x01";
                        if hdr.starts_with(XP3_MAGIC) {
                            add_score(&mut scores, "krkr", 85, format!("magic:XP3({rel})"), Some(rel.clone()));
                        } else {
                            add_score(&mut scores, "krkr", 50, format!("ext:xp3({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "arc" => {
                    if let Some(hdr) = budget.read_header(&path, HEADER_PROBE_LEN) {
                        if hdr.starts_with(b"BURIKO ARC20") || hdr.starts_with(b"PackFile    ") {
                            add_score(&mut scores, "ethornell", 90, format!("magic:BGI({rel})"), Some(rel.clone()));
                        } else if hdr.starts_with(b"MajiroArcV") {
                            add_score(&mut scores, "majiro", 90, format!("magic:Majiro({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "pac" => {
                    if let Some(hdr) = budget.read_header(&path, 32) {
                        if hdr.starts_with(b"PAC ") || hdr.starts_with(b"Sv20") {
                            add_score(&mut scores, "softpal", 85, format!("magic:SoftPAL({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "hcb" | "bch" => {
                    add_score(&mut scores, "fvp", 85, format!("ext:{ext}({rel})"), Some(rel.clone()));
                }
                "pfs" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"pf2") || hdr.starts_with(b"pf6") || hdr.starts_with(b"pf8") {
                            add_score(&mut scores, "artemis", 90, format!("magic:PFS({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "cpz" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"CPZ3") || hdr.starts_with(b"CPZ5") || hdr.starts_with(b"CPZ6") || hdr.starts_with(b"CPZ7") {
                            add_score(&mut scores, "cmvs", 90, format!("magic:CPZ({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "paz" => {
                    add_score(&mut scores, "musica", 70, format!("ext:paz({rel})"), Some(rel.clone()));
                }
                "mpk" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"MPK\0") {
                            add_score(&mut scores, "mages", 90, format!("magic:MPK({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "npa" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"NPA\x01") {
                            add_score(&mut scores, "n2system", 90, format!("magic:NPA({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "pak" | "kcap" | "lac" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"KCAP") || hdr.starts_with(b"LAC\0") {
                            add_score(&mut scores, "leaf", 85, format!("magic:Leaf({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "rpa" => {
                    if let Some(hdr) = budget.read_header(&path, 16) {
                        if hdr.starts_with(b"RPA-2.0 ") || hdr.starts_with(b"RPA-3.0 ") {
                            add_score(&mut scores, "renpy", 90, format!("magic:RPA({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "rpyc" => {
                    if let Some(hdr) = budget.read_header(&path, 16) {
                        if hdr.starts_with(b"RENPY RPC2") {
                            add_score(&mut scores, "renpy", 85, format!("magic:RPC2({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "swf" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"FWS") || hdr.starts_with(b"CWS") || hdr.starts_with(b"ZWS") {
                            add_score(&mut scores, "flash", 90, format!("magic:SWF({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "ain" => {
                    add_score(&mut scores, "system4", 75, format!("ext:ain({rel})"), Some(rel.clone()));
                }
                "afa" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"AFAH") {
                            add_score(&mut scores, "system4", 85, format!("magic:AFAH({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "int" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"KIF\0") {
                            add_score(&mut scores, "catsystem2", 90, format!("magic:KIF({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "pack" => {
                    if let Some(hdr) = budget.read_header(&path, 16) {
                        if hdr.starts_with(b"FilePackVer") {
                            add_score(&mut scores, "qlie", 90, format!("magic:QLIE({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "pdt" => {
                    if has_gameexe_ini {
                        add_score(&mut scores, "reallive", 70, format!("pair:Gameexe+PDT({rel})"), Some(rel.clone()));
                    }
                }
                _ => {}
            }
        }
    }

    if has_gameexe_ini && has_seen_txt {
        add_score(&mut scores, "reallive", 25, "pair:Gameexe.ini+Seen.txt".to_string(), None);
    }
    // [DSH-DETECT 20261209] SiglusEngine real layout: Gameexe.ini + Scene/*.x
    if has_gameexe_ini && has_scene_x {
        add_score(&mut scores, "siglus", 60, "pair:Gameexe.ini+Scene/*.x".to_string(), None);
    }
    if has_index_html && has_tyrano_dir {
        add_score(
            &mut scores,
            "tyrano",
            95,
            "pair:index.html+tyrano/".to_string(),
            Some("index.html".to_string()),
        );
    }

    let mut candidates: Vec<Candidate> = scores
        .into_iter()
        .map(|(id, (confidence, signals, entry_file))| {
            let m = engine_meta(id);
            Candidate {
                engine_id: m.id,
                engine_name: m.name,
                render_mode: m.mode,
                stage: m.stage,
                confidence,
                entry_file,
                signals,
            }
        })
        .collect();

    candidates.sort_by(|a, b| {
        b.confidence
            .cmp(&a.confidence)
            .then_with(|| a.stage.cmp(&b.stage))
            .then_with(|| a.engine_id.cmp(b.engine_id))
    });

    let top = candidates.first().cloned();
    let (engine_id, engine_name, render_mode, stage, confidence, entry_file, signals) = match top {
        Some(c) => (
            c.engine_id.to_string(),
            c.engine_name.to_string(),
            c.render_mode,
            c.stage,
            c.confidence,
            c.entry_file.unwrap_or_default(),
            c.signals,
        ),
        None => (
            "unknown".to_string(),
            "Unknown Engine".to_string(),
            RenderMode::Unknown,
            0,
            0,
            String::new(),
            Vec::new(),
        ),
    };

    let recommended_encoding = if engine_id == "tyrano" || engine_id == "renpy" || engine_id == "krkr" {
        "utf8".to_string()
    } else if has_chinese_hint {
        "gbk".to_string()
    } else {
        "sjis".to_string()
    };

    // Advisory flag: XP3 game without startup.tjs AND without standard data.xp3
    let needs_startup_tjs = engine_id == "krkr" && has_krkr_xp3 && !has_startup_tjs && !has_krkr_data_xp3;

    Ok(DetectionReport {
        engine_id,
        engine_name,
        render_mode,
        stage,
        confidence,
        title,
        entry_file,
        cover_rel_path: best_cover.map(|(_, p)| p).unwrap_or_default(),
        recommended_encoding,
        needs_startup_tjs,
        signals,
        candidates,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn detects_bgi_and_chinese_hint() {
        let dir = std::env::temp_dir().join("lilas_test_bgi_chs");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let mut f = File::create(dir.join("data01000.arc")).unwrap();
        f.write_all(b"BURIKO ARC20\x00\x00\x00\x00").unwrap();
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "ethornell");
        assert_eq!(rep.render_mode, RenderMode::NativeView);
        assert_eq!(rep.recommended_encoding, "gbk");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn detects_tyrano_webview() {
        let dir = std::env::temp_dir().join("lilas_test_tyrano");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("tyrano")).unwrap();
        File::create(dir.join("index.html")).unwrap();
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "tyrano");
        assert_eq!(rep.render_mode, RenderMode::WebView);
        assert_eq!(rep.entry_file, "index.html");
        let _ = fs::remove_dir_all(&dir);
    }
}
