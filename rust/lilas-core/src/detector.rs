use std::collections::HashMap;
use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};

const MAX_ENTRIES_PER_DIR: usize = 1536;
const MAX_TOTAL_ENTRIES: usize = 8192;
const MAX_HEADER_READS: usize = 1024;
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
        // [Muse 2026-12-11] 原文：let n = f.read(&mut buf).ok()?;
        // 原因：单次 read 可能短读（管道/特殊文件系统），循环读满 capped 或 EOF；EOF 时按实际读到的长度 truncate。
        let mut n = 0usize;
        while n < capped {
            match f.read(&mut buf[n..]) {
                Ok(0) => break, // EOF
                Ok(m) => n += m,
                Err(_) => return None,
            }
        }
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
        // [Muse 2026-12-11] 原文：mode: RenderMode::NativeView。原因：宿主实测所有已安装引擎都走
        // cpu_rgba8 的 Metal 纹理上传（PlayerContainerView.swift 的 [Muse 2026-12-11] 注释），
        // native_view 分支只是未接线的占位；manifest.json 与 engines/README.md 已同步为 cpu_rgba8。
        // "ethornell" => EngineMeta { id: "ethornell", name: "BGI / Ethornell", mode: RenderMode::NativeView, stage: 1 },
        "ethornell" => EngineMeta { id: "ethornell", name: "BGI / Ethornell", mode: RenderMode::CpuRgba8, stage: 1 },
        // [Muse 2026-12-11] 原文：mode: RenderMode::NativeView（同 ethornell 一条的理由，见上）。
        // "siglus" => EngineMeta { id: "siglus", name: "SiglusEngine", mode: RenderMode::NativeView, stage: 1 },
        "siglus" => EngineMeta { id: "siglus", name: "SiglusEngine", mode: RenderMode::CpuRgba8, stage: 1 },
        "reallive" => EngineMeta { id: "reallive", name: "RealLive / AVG32 / UK2", mode: RenderMode::CpuRgba8, stage: 1 },
        "softpal" => EngineMeta { id: "softpal", name: "SoftPAL", mode: RenderMode::CpuRgba8, stage: 1 },
        // [Muse 2026-12-11] 原文：mode: RenderMode::NativeView（同 siglus 一条的理由，见上）。
        // "fvp" => EngineMeta { id: "fvp", name: "FVP (Favorite)", mode: RenderMode::NativeView, stage: 1 },
        "fvp" => EngineMeta { id: "fvp", name: "FVP (Favorite)", mode: RenderMode::CpuRgba8, stage: 1 },
        "tyrano" => EngineMeta { id: "tyrano", name: "TyranoScript", mode: RenderMode::WebView, stage: 1 },
        "rpgmv" => EngineMeta { id: "rpgmv", name: "RPG Maker MV", mode: RenderMode::WebView, stage: 1 },
        "rpgmz" => EngineMeta { id: "rpgmz", name: "RPG Maker MZ", mode: RenderMode::WebView, stage: 1 },
        "webgal" => EngineMeta { id: "webgal", name: "WebGAL", mode: RenderMode::WebView, stage: 1 },
        "krkr" => EngineMeta { id: "krkr", name: "KiriKiri 2 / Z", mode: RenderMode::CpuRgba8, stage: 2 },
        // [Codex 2026-12-14] LilaCMVS.framework, originally stage 3.
        // "cmvs" => EngineMeta { id: "cmvs", name: "CMVS / CVNS", mode: RenderMode::CpuRgba8, stage: 3 },
        "cmvs" => EngineMeta { id: "cmvs", name: "CMVS / CVNS", mode: RenderMode::CpuRgba8, stage: 1 },
        // [AGT-Neon 2026-12-15] artemis.framework (art3m1s-core, MPL-2.0)
        "artemis" => EngineMeta { id: "artemis", name: "Artemis Engine", mode: RenderMode::CpuRgba8, stage: 1 },
        // [AGT-Neon 2026-12-15] crysirror.framework unified 2D VN/RPG core (author-authorized)
        "renpy" => EngineMeta { id: "renpy", name: "Ren'Py", mode: RenderMode::CpuRgba8, stage: 1 },
        "catsystem2" => EngineMeta { id: "catsystem2", name: "CatSystem2", mode: RenderMode::CpuRgba8, stage: 1 },
        "qlie" => EngineMeta { id: "qlie", name: "QLIE", mode: RenderMode::CpuRgba8, stage: 1 },
        "advhd" => EngineMeta { id: "advhd", name: "WillPlus / AdvHD", mode: RenderMode::CpuRgba8, stage: 1 },
        "system4" => EngineMeta { id: "system4", name: "AliceSoft System 4", mode: RenderMode::CpuRgba8, stage: 1 },
        "system-nnn" => EngineMeta { id: "system-nnn", name: "System-NNN", mode: RenderMode::CpuRgba8, stage: 1 },
        "adv32" => EngineMeta { id: "adv32", name: "CIRCUS ADV32", mode: RenderMode::CpuRgba8, stage: 1 },
        "livemaker" => EngineMeta { id: "livemaker", name: "LiveMaker", mode: RenderMode::CpuRgba8, stage: 1 },
        "majiro" => EngineMeta { id: "majiro", name: "Majiro", mode: RenderMode::CpuRgba8, stage: 1 },
        "musica" => EngineMeta { id: "musica", name: "Musica (minori)", mode: RenderMode::CpuRgba8, stage: 1 },
        "n2system" => EngineMeta { id: "n2system", name: "N2System (Nitro+)", mode: RenderMode::CpuRgba8, stage: 1 },
        "malie" => EngineMeta { id: "malie", name: "Malie", mode: RenderMode::CpuRgba8, stage: 1 },
        "exhibit" => EngineMeta { id: "exhibit", name: "ExHibit", mode: RenderMode::CpuRgba8, stage: 1 },
        "rgss" => EngineMeta { id: "rgss", name: "RPG Maker XP/VX/VXAce", mode: RenderMode::CpuRgba8, stage: 1 },
        "rpg2k" => EngineMeta { id: "rpg2k", name: "RPG Maker 2000/2003", mode: RenderMode::CpuRgba8, stage: 1 },
        "wolf" => EngineMeta { id: "wolf", name: "WOLF RPG Editor", mode: RenderMode::CpuRgba8, stage: 1 },
        "flash" => EngineMeta { id: "flash", name: "Flash", mode: RenderMode::CpuRgba8, stage: 1 },
        "sugarpot" => EngineMeta { id: "sugarpot", name: "SugarPot", mode: RenderMode::CpuRgba8, stage: 1 },
        "rscript" => EngineMeta { id: "rscript", name: "codeX RScript", mode: RenderMode::CpuRgba8, stage: 1 },
        "n-system" => EngineMeta { id: "n-system", name: "N-System", mode: RenderMode::CpuRgba8, stage: 1 },
        "mages" => EngineMeta { id: "mages", name: "MAGES. / 5pb.", mode: RenderMode::CpuRgba8, stage: 3 },
        "leaf" => EngineMeta { id: "leaf", name: "Leaf / WA2", mode: RenderMode::CpuRgba8, stage: 1 },
        "onscripter" => EngineMeta { id: "onscripter", name: "NScripter / ONScripter", mode: RenderMode::CpuRgba8, stage: 1 },
        "lucifen" => EngineMeta { id: "lucifen", name: "Lucifen", mode: RenderMode::CpuRgba8, stage: 3 },
        _ => EngineMeta { id: "unknown", name: "Unknown Engine", mode: RenderMode::Unknown, stage: 0 },
    }
}

fn entry_boot_priority(engine_id: &str, rel: &str) -> u8 {
    let file = rel
        .rsplit('/')
        .next()
        .unwrap_or(rel)
        .to_ascii_lowercase();
    let rel_lower = rel.to_ascii_lowercase();
    match engine_id {
        "krkr" => match file.as_str() {
            "startup.tjs" => 100,
            "data.xp3" => 90,
            _ => 10,
        },
        "siglus" => match file.as_str() {
            "scene.chs" | "scene.gbk" | "scene_chs.pck" | "scenechs.pck" => 100,
            "scenezh.pck" | "scenecn.pck" | "scenezhtw.pck" => 95,
            "scene.pck" => 90,
            "sceneen.pck" | "scenede.pck" | "scenees.pck" | "scenefr.pck" | "sceneid.pck" => 85,
            _ => 10,
        },
        "onscripter" => match file.as_str() {
            "0.txt" | "00.txt" => 95,
            "nscript.dat" | "nscr_sec.dat" | "onscript.nt2" | "onscript.nt3" | "nscript.___" => 90,
            _ => 10,
        },
        "artemis" => match file.as_str() {
            "startup.ast" => 100,
            "root.pfs" | "root.pfs.000" => 95,
            _ => 10,
        },
        "softpal" => match file.as_str() {
            "system.pac" => 100,
            "script.pac" | "data.pac" => 90,
            _ => 10,
        },
        "ethornell" => match file.as_str() {
            "sysgrp.arc" | "system.arc" | "data01000.arc" => 95,
            _ => 10,
        },
        "cmvs" => {
            if rel_lower.ends_with("data/pack/script.cpz") || file == "script.cpz" {
                100
            } else {
                10
            }
        }
        _ => 10,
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
    if let Some(new_entry) = entry_file {
        let replace = match &slot.2 {
            None => true,
            Some(cur) => entry_boot_priority(id, &new_entry) > entry_boot_priority(id, cur),
        };
        if replace {
            slot.2 = Some(new_entry);
        }
    }
}

fn has_ascii_word_tag(name_lower: &str, tag: &str) -> bool {
    let bytes = name_lower.as_bytes();
    let needle = tag.as_bytes();
    if needle.is_empty() || bytes.len() < needle.len() {
        return false;
    }
    for i in 0..=(bytes.len() - needle.len()) {
        if &bytes[i..i + needle.len()] == needle {
            let left_ok = i == 0 || !bytes[i - 1].is_ascii_alphabetic();
            let right_ok =
                i + needle.len() == bytes.len() || !bytes[i + needle.len()].is_ascii_alphabetic();
            if left_ok && right_ok {
                return true;
            }
        }
    }
    false
}

// [Muse 2026-12-11] 原文：
// fn looks_chinese_hint(name_lower: &str) -> bool {
//     let keywords = ["chs", "cht", "cn", "zh", "汉化", "中文", "简体", "繁體", "补丁", "gbk"];
//     if keywords.iter().any(|k| name_lower.contains(k)) {
//         return true;
//     }
//     // Check CJK Unified Ideographs in folder/file names (very common in Chinese hard-disk packs)
//     name_lower.chars().any(|c| ('\u{4E00}'..='\u{9FFF}').contains(&c))
// }
// 原因：最后一行“任一汉字即中文提示”是错的——日文游戏标题/文件名里同样满是汉字
// （如「千恋万花」「月姫」），旧逻辑会把它们误判为简中、建议 gbk。
// 改为按语言分信号：日文（假名/日文关键词）→ sjis；简体（关键词/简体特有字）→ gbk；
// 繁体（关键词/繁体特有字）→ big5；无任何语言信号的汉字串默认 sjis（本目录以日文游戏为主，
// 且旧默认分支本就是 sjis）。注意：中日共用字（如 国/学/体/万/点/发）刻意不在任一特有字表里，
// 简体特有字只取日文用繁体写法（或无对应汉字）的字，繁体特有字只取现代日文基本不用的字；
// 九州体/旧字体标题等边界情况仍可能误判，见各表注释。
fn looks_chinese_hint(name_lower: &str) -> bool {
    if ["chs", "cn", "zh", "gbk"]
        .iter()
        .any(|k| has_ascii_word_tag(name_lower, k))
    {
        return true;
    }
    if ["汉化", "中文", "简体", "补丁"]
        .iter()
        .any(|k| name_lower.contains(k))
    {
        return true;
    }
    // 简体特有字：日文对应写法是繁体字（或无对应汉字），如 汉→漢、语→語、说→説。
    // 刻意排除中日共用字（国/学/体/万/点/发/乐/龙等，日文新字体写法与简体相同）。
    name_lower.chars().any(|c| SIMPLIFIED_ONLY_CHARS.contains(&c))
}

/// 简体特有字表（与 SIMPLIFIED_ONLY_CHARS 对照：同一字的繁体写法见下表）。
const SIMPLIFIED_ONLY_CHARS: &[char] = &[
    '汉', '语', '说', '读', '让', '认', '识', '试', '视', '话', '谢', '谁', '们', '为', '头',
    '对', '关', '义', '仅', '网', '录', '铁', '钱', '镜', '长', '门', '问', '间', '还', '过',
    '达', '运', '动', '这', '岁', '写', '卖', '么', '吗', '呢', '馆',
];

/// 日文提示：假名（平假名/片假名）是最强信号；另加日文关键词。
/// 注意 "ja" 不作关键词（子串太泛，如 "jan"、"major" 都会误中）。
fn looks_japanese_hint(name_lower: &str) -> bool {
    let keywords = ["日本語", "日本", "japanese", "sjis", "shift-jis", "shift_jis", "cp932"];
    if keywords.iter().any(|k| name_lower.contains(k)) {
        return true;
    }
    name_lower.chars().any(|c| {
        ('\u{3040}'..='\u{309F}').contains(&c) // 平假名
            || ('\u{30A0}'..='\u{30FF}').contains(&c) // 片假名
    })
}

// [Muse 2026-12-11] 新增：繁体提示与简体提示分开跟踪，繁体建议 big5 而非 gbk。
fn looks_traditional_hint(name_lower: &str) -> bool {
    if ["cht", "big5", "zhtw"]
        .iter()
        .any(|k| has_ascii_word_tag(name_lower, k))
    {
        return true;
    }
    if ["繁體", "繁体"].iter().any(|k| name_lower.contains(k)) {
        return true;
    }
    // 繁体特有字：现代日文基本不用的繁体写法（如 體→体、學→学）。
    // 刻意排除日文常用字（話/謝/誰/頭/義/鏡/長/門/問/間/龍/機/館/過/達/運/動等）。
    name_lower
        .chars()
        .any(|c| TRADITIONAL_ONLY_CHARS.contains(&c))
}

/// 繁体特有字表（排除现代日文常用新字体：話/謝/誰/頭/義/鏡/長/門/問/間）。
const TRADITIONAL_ONLY_CHARS: &[char] = &[
    '體', '學', '讀', '說', '讓', '認', '識', '試', '視', '對', '關', '僅', '網', '錄', '鐵',
    '錢', '靈', '廣', '觸', '觀', '龜', '歲', '寫', '賣', '麼', '嗎', '呢', '這', '與',
];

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

fn find_child_ci(base: &Path, target: &str, want_dir: bool) -> Option<PathBuf> {
    let direct = base.join(target);
    if let Ok(md) = fs::symlink_metadata(&direct) {
        if !md.file_type().is_symlink() && ((want_dir && md.is_dir()) || (!want_dir && md.is_file())) {
            return Some(direct);
        }
    }
    let rd = fs::read_dir(base).ok()?;
    for entry in rd.flatten() {
        let Ok(ft) = entry.file_type() else { continue };
        if ft.is_symlink() || (want_dir && !ft.is_dir()) || (!want_dir && !ft.is_file()) {
            continue;
        }
        if entry.file_name().to_string_lossy().eq_ignore_ascii_case(target) {
            return Some(entry.path());
        }
    }
    None
}

fn find_rel_file_ci(root: &Path, parts: &[&str]) -> Option<PathBuf> {
    let mut cur = root.to_path_buf();
    for (idx, part) in parts.iter().enumerate() {
        let is_last = idx + 1 == parts.len();
        cur = find_child_ci(&cur, part, !is_last)?;
    }
    Some(cur)
}

fn collect_scan_dirs(root: &Path) -> Vec<PathBuf> {
    let mut dirs = vec![root.to_path_buf()];
    // Note: "savedata" is intentionally excluded so large save folders neither waste scan budget
    // nor pollute cover/encoding heuristics.
    let known_subdirs = [
        "data", "startdata", "game", "usrdir", "advdata", "pack", "tyrano",
        "chs", "cn", "patch", "system", "resource", "resources",
        "scene", "pdt", "gan",
        "www", "js", "spt", "rld", "init", "basicdata",
    ];
    let mut push_unique = |p: PathBuf| {
        if !dirs.contains(&p) {
            dirs.push(p);
        }
    };
    if let Ok(rd) = fs::read_dir(root) {
        for entry in rd.flatten().take(128) {
            let Ok(ft) = entry.file_type() else { continue };
            if ft.is_symlink() || !ft.is_dir() {
                continue;
            }
            let name_lower = entry.file_name().to_string_lossy().to_lowercase();
            if known_subdirs.iter().any(|s| *s == name_lower) {
                let sub = entry.path();
                // Inspect nested Data/pack, AdvData/MES, or www/js case-insensitively (APFS-safe).
                if name_lower == "data" {
                    if let Some(pack) = find_child_ci(&sub, "pack", true) {
                        push_unique(pack);
                    }
                } else if name_lower == "advdata" {
                    if let Some(mes) = find_child_ci(&sub, "mes", true) {
                        push_unique(mes);
                    }
                } else if name_lower == "www" {
                    if let Some(www_js) = find_child_ci(&sub, "js", true) {
                        push_unique(www_js);
                    }
                }
                push_unique(sub);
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

    let title_lower = title.to_lowercase();
    let mut has_chinese_hint = looks_chinese_hint(&title_lower);
    let mut has_traditional_hint = looks_traditional_hint(&title_lower);
    let mut has_japanese_hint = looks_japanese_hint(&title_lower);
    let mut has_explicit_chs_pack = ["汉化", "中文", "简体"]
        .iter()
        .any(|k| title_lower.contains(k))
        || ["chs", "gbk"]
            .iter()
            .any(|k| has_ascii_word_tag(&title_lower, k));
    let mut has_explicit_cht_pack = ["繁體", "繁体"]
        .iter()
        .any(|k| title_lower.contains(k))
        || ["cht", "big5", "zhtw"]
            .iter()
            .any(|k| has_ascii_word_tag(&title_lower, k));
    let mut has_krkr_xp3 = false;
    let mut has_krkr_data_xp3 = false;
    let mut has_startup_tjs = false;
    let mut has_gameexe_ini = false;
    let mut gameexe_ini_rel: Option<String> = None;
    // [DSH-DETECT 20261209] SiglusEngine ships Gameexe.ini + Scene/*.x (no scene.pck)
    let mut has_scene_x = false;
    let mut scene_x_rel: Option<String> = None;
    let mut has_seen_txt = false;
    // [Muse 2026-12-11] 新增：.pdt 只置标志，循环后与 gameexe.ini 组合统一加分（原循环内即时判断依赖 read_dir 顺序）。
    let mut has_pdt = false;
    let mut pdt_rel: Option<String> = None;
    let mut has_softpal_text_dat: Option<String> = None;
    let mut has_tyrano_dir = false;
    let mut has_index_html = false;
    let mut has_www_index_html = false;
    let mut has_rpgmv_core = false;
    let mut has_rpgmz_core = false;
    let mut has_webgal_config = false;
    let mut best_cover: Option<(u8, String)> = None;

    // [Codex 2026-12-14] Prioritize a verified boot pair before scanning arbitrary archives (APFS case-insensitive).
    if let (Some(cpz_path), Some(ps3_path)) = (
        find_rel_file_ci(root, &["data", "pack", "script.cpz"]),
        find_rel_file_ci(root, &["data", "pack", "start.ps3"]),
    ) {
        if budget
            .read_header(&cpz_path, 8)
            .is_some_and(|v| [b"CPZ3", b"CPZ5", b"CPZ6", b"CPZ7"].iter().any(|m| v.starts_with(*m)))
            && budget
                .read_header(&ps3_path, 8)
                .is_some_and(|v| v.starts_with(b"PS2A"))
        {
            let cpz_rel = cpz_path
                .strip_prefix(root)
                .unwrap_or(&cpz_path)
                .to_string_lossy()
                .replace('\\', "/");
            add_score(&mut scores, "cmvs", 100, "boot:script.cpz+start.ps3".into(), Some(cpz_rel));
        }
    }
    let scan_dirs = collect_scan_dirs(root);

    for dir in scan_dirs {
        if budget.entries_seen >= MAX_TOTAL_ENTRIES {
            break;
        }
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        let mut dir_entries_seen: usize = 0;
        for entry in rd.flatten() {
            if budget.entries_seen >= MAX_TOTAL_ENTRIES || dir_entries_seen >= MAX_ENTRIES_PER_DIR {
                break;
            }
            budget.entries_seen += 1;
            dir_entries_seen += 1;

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
            // [Muse 2026-12-11] 新增：日文提示单独跟踪（假名/日文关键词），见上。
            if looks_japanese_hint(&lower) {
                has_japanese_hint = true;
            }
            // [Muse 2026-12-11] 新增：繁体提示单独跟踪，用于编码建议 big5。
            if looks_traditional_hint(&lower) {
                has_traditional_hint = true;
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

            // [Codex 2026-12-13] 原 if is_cover_ext(&ext) { 会把 savedata/data_continue.bmp 选为封面。
            let save_preview = rel.split('/').any(|part| part.eq_ignore_ascii_case("savedata"));
            if is_cover_ext(&ext) && !save_preview {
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
                    scene_x_rel = Some(rel.clone());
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
                "scene.pck" | "sceneen.pck" | "scenede.pck" | "scenees.pck" | "scenefr.pck" | "sceneid.pck" => {
                    add_score(&mut scores, "siglus", 70, format!("file:{rel}"), Some(rel.clone()));
                }
                "scenezh.pck" | "scenecn.pck" | "scene_chs.pck" | "scenechs.pck" | "scene.chs" | "scene.gbk" => {
                    has_chinese_hint = true;
                    has_explicit_chs_pack = true;
                    add_score(&mut scores, "siglus", 70, format!("file:{rel}"), Some(rel.clone()));
                }
                "scenezhtw.pck" | "scene_cht.pck" | "scenecht.pck" | "scene.cht" => {
                    has_traditional_hint = true;
                    has_explicit_cht_pack = true;
                    add_score(&mut scores, "siglus", 70, format!("file:{rel}"), Some(rel.clone()));
                }
                "gameexe.dat" | "gameexeen.dat" | "gameexede.dat" | "gameexees.dat" | "gameexefr.dat" | "gameexeid.dat"
                | "gameexeen.ini" | "gameexede.ini" | "gameexees.ini" | "gameexefr.ini" | "gameexeid.ini" => {
                    add_score(&mut scores, "siglus", 35, format!("file:{rel}"), None);
                }
                "gameexezh.dat" | "gameexecn.dat" | "gameexe_chs.dat" | "gameexechs.dat" | "gameexe.chs" | "gameexe.gbk"
                | "gameexezh.ini" | "gameexecn.ini" => {
                    has_chinese_hint = true;
                    has_explicit_chs_pack = true;
                    add_score(&mut scores, "siglus", 35, format!("file:{rel}"), None);
                }
                "gameexezhtw.dat" | "gameexe_cht.dat" | "gameexecht.dat" | "gameexe.cht" | "gameexezhtw.ini" => {
                    has_traditional_hint = true;
                    has_explicit_cht_pack = true;
                    add_score(&mut scores, "siglus", 35, format!("file:{rel}"), None);
                }
                "steamconfig.ini" => {
                    if let Some(hdr) = budget.read_header(&path, 2048) {
                        let text = String::from_utf8_lossy(&hdr).to_ascii_lowercase();
                        for line in text.lines() {
                            let trimmed = line.trim();
                            if trimmed.starts_with(';') || trimmed.starts_with('#') {
                                continue;
                            }
                            if let Some((k, v)) = trimmed.split_once('=') {
                                if k.trim() == "language" {
                                    match v.trim() {
                                        "schinese" | "zh" | "chs" => {
                                            has_chinese_hint = true;
                                            has_explicit_chs_pack = true;
                                        }
                                        "tchinese" | "zhtw" | "cht" => {
                                            has_traditional_hint = true;
                                            has_explicit_cht_pack = true;
                                        }
                                        _ => {}
                                    }
                                }
                            }
                        }
                    }
                }
                "gameexe.ini" => {
                    has_gameexe_ini = true;
                    if gameexe_ini_rel.is_none() {
                        gameexe_ini_rel = Some(rel.clone());
                    }
                }
                "seen.txt" => {
                    has_seen_txt = true;
                    add_score(&mut scores, "reallive", 65, format!("file:{rel}"), Some(rel.clone()));
                }
                "index.html" => {
                    if rel.eq_ignore_ascii_case("www/index.html") {
                        has_www_index_html = true;
                    } else if rel.eq_ignore_ascii_case("index.html") {
                        has_index_html = true;
                    }
                }
                "rpg_core.js" => {
                    has_rpgmv_core = true;
                }
                "rmmz_core.js" => {
                    has_rpgmz_core = true;
                }
                "config.txt" => {
                    if rel.to_lowercase() == "game/config.txt" {
                        if let Some(hdr) = budget.read_header(&path, 512) {
                            let text = String::from_utf8_lossy(&hdr);
                            if text.contains("Game_name:") || text.contains("Title_img:") || text.contains("Title_bgm:") {
                                has_webgal_config = true;
                            }
                        }
                    }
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
                "script.src" => {
                    add_score(&mut scores, "softpal", 40, format!("file:{rel}"), Some(rel.clone()));
                }
                "text.dat" => {
                    if has_softpal_text_dat.is_none() {
                        has_softpal_text_dat = Some(rel.clone());
                    }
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
                "startup.ast" => {
                    add_score(&mut scores, "artemis", 85, format!("file:{rel}"), Some(rel.clone()));
                }
                "rpg_rt.ldb" | "rpg_rt.lmt" => {
                    add_score(&mut scores, "rpg2k", 85, format!("file:{rel}"), Some(rel.clone()));
                }
                "data.wolf" => {
                    add_score(&mut scores, "wolf", 90, format!("file:{rel}"), Some(rel.clone()));
                }
                "resident.dat" => {
                    add_score(&mut scores, "exhibit", 75, format!("file:{rel}"), Some(rel.clone()));
                }
                "malie.ini" => {
                    add_score(&mut scores, "malie", 85, format!("file:{rel}"), Some(rel.clone()));
                }
                "scr.aos" => {
                    add_score(&mut scores, "sugarpot", 85, format!("file:{rel}"), Some(rel.clone()));
                }
                _ => {}
            }

            // Multi-volume Artemis PFS patch archives (e.g. root.pfs.000, root.pfs.001)
            if lower.contains(".pfs.") {
                if let Some(hdr) = budget.read_header(&path, 8) {
                    if hdr.starts_with(b"pf2") || hdr.starts_with(b"pf6") || hdr.starts_with(b"pf8") {
                        add_score(&mut scores, "artemis", 90, format!("magic:PFS({rel})"), Some(rel.clone()));
                    }
                }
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
                    } else {
                        add_score(&mut scores, "krkr", 50, format!("ext:xp3({rel})"), Some(rel.clone()));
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
                    // [Muse 2026-12-11] 原文：if has_gameexe_ini { add_score(&mut scores, "reallive", 70, format!("pair:Gameexe+PDT({rel})"), Some(rel.clone())); }
                    // 原因：循环内即时判断依赖 read_dir 顺序，.pdt 先于 gameexe.ini 被扫到会丢分；循环内只置标志，循环后统一加分。
                    if !has_pdt {
                        has_pdt = true;
                        pdt_rel = Some(rel.clone());
                    }
                }
                "lpm" | "lsb" | "gal" => {
                    add_score(&mut scores, "livemaker", 80, format!("ext:{ext}({rel})"), Some(rel.clone()));
                }
                "spt" => {
                    add_score(&mut scores, "system-nnn", 75, format!("ext:spt({rel})"), Some(rel.clone()));
                }
                "rld" => {
                    add_score(&mut scores, "exhibit", 80, format!("ext:rld({rel})"), Some(rel.clone()));
                }
                "lib" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"LIBP") || hdr.starts_with(b"LIBU") {
                            add_score(&mut scores, "malie", 90, format!("magic:Malie({rel})"), Some(rel.clone()));
                        }
                    }
                }
                "rgssad" | "rgss2a" | "rgss3a" => {
                    if let Some(hdr) = budget.read_header(&path, 8) {
                        if hdr.starts_with(b"RGSSAD\0") {
                            add_score(&mut scores, "rgss", 95, format!("magic:RGSSAD({rel})"), Some(rel.clone()));
                        } else {
                            add_score(&mut scores, "rgss", 80, format!("ext:{ext}({rel})"), Some(rel.clone()));
                        }
                    } else {
                        add_score(&mut scores, "rgss", 80, format!("ext:{ext}({rel})"), Some(rel.clone()));
                    }
                }
                "rxdata" | "rvdata" | "rvdata2" => {
                    add_score(&mut scores, "rgss", 75, format!("ext:{ext}({rel})"), Some(rel.clone()));
                }
                "wolf" => {
                    add_score(&mut scores, "wolf", 85, format!("ext:wolf({rel})"), Some(rel.clone()));
                }
                "aos" => {
                    add_score(&mut scores, "sugarpot", 75, format!("ext:aos({rel})"), Some(rel.clone()));
                }
                "gsc" => {
                    add_score(&mut scores, "rscript", 75, format!("ext:gsc({rel})"), Some(rel.clone()));
                }
                "fjs" => {
                    add_score(&mut scores, "n-system", 75, format!("ext:fjs({rel})"), Some(rel.clone()));
                }
                _ => {}
            }
        }
    }

    if let Some(rel) = has_softpal_text_dat {
        if scores.contains_key("softpal") {
            add_score(&mut scores, "softpal", 30, format!("file:{rel}"), None);
        }
    }
    if has_gameexe_ini && has_seen_txt {
        add_score(&mut scores, "reallive", 25, "pair:Gameexe.ini+Seen.txt".to_string(), None);
    }
    // [Muse 2026-12-11] 新增：.pdt 补偿加分（原在循环内即时判断，见上；与 L473 左右的组合处理同款）。
    if has_gameexe_ini && has_pdt {
        add_score(
            &mut scores,
            "reallive",
            70,
            format!("pair:Gameexe+PDT({})", pdt_rel.as_deref().unwrap_or("*.pdt")),
            pdt_rel.clone(),
        );
    }
    // [DSH-DETECT 20261209] SiglusEngine real layout: Gameexe.ini + Scene/*.x
    if has_gameexe_ini && has_scene_x {
        add_score(
            &mut scores,
            "siglus",
            60,
            "pair:Gameexe.ini+Scene/*.x".to_string(),
            gameexe_ini_rel.clone().or(scene_x_rel),
        );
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
    if has_rpgmz_core && (has_index_html || has_www_index_html) {
        let entry = if has_index_html { "index.html" } else { "www/index.html" };
        add_score(
            &mut scores,
            "rpgmz",
            96,
            format!("pair:{entry}+rmmz_core.js"),
            Some(entry.to_string()),
        );
    }
    if has_rpgmv_core && (has_www_index_html || has_index_html) {
        let entry = if has_www_index_html { "www/index.html" } else { "index.html" };
        add_score(
            &mut scores,
            "rpgmv",
            95,
            format!("pair:{entry}+rpg_core.js"),
            Some(entry.to_string()),
        );
    }
    if has_index_html && has_webgal_config {
        add_score(
            &mut scores,
            "webgal",
            92,
            "pair:index.html+game/config.txt".to_string(),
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

    // [Muse 2026-12-11] 原文：
    // let recommended_encoding = if engine_id == "tyrano" || engine_id == "renpy" || engine_id == "krkr" {
    //     "utf8".to_string()
    // } else if has_traditional_hint {
    //     "big5".to_string()
    // } else if has_chinese_hint {
    //     "gbk".to_string()
    // } else {
    //     "sjis".to_string()
    // };
    // 原因：旧 has_chinese_hint 由“任一汉字”置位，日文游戏必中 gbk；现按语言分信号判断，
    // 顺序：繁体（关键词/繁体特有字）> 日文（假名/日文关键词）> 简体（关键词/简体特有字）>
    // 默认 sjis。繁体优先于日文：繁体中文标题基本不含假名；日文优先于简体：含假名的标题必为日文，
    // 而简体特有字不会出现在日文标题里。无任何信号的汉字串默认 sjis（日文游戏占多数）。
    let has_cmvs_pk_patch = engine_id == "cmvs" && find_rel_file_ci(root, &["Pk", "Scripts.pk"]).is_some();
    let recommended_encoding = if has_cmvs_pk_patch
        || engine_id == "tyrano"
        || engine_id == "renpy"
        || engine_id == "krkr"
    {
        "utf8".to_string()
    } else if has_explicit_cht_pack {
        "big5".to_string()
    } else if has_explicit_chs_pack {
        "gbk".to_string()
    } else if has_japanese_hint {
        "sjis".to_string()
    } else if has_traditional_hint {
        "big5".to_string()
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

    // [Muse 2026-12-11] 新增：唯一临时目录（进程 id + 原子计数），避免旧固定名 lilas_test_bgi_chs 的并行干扰。
    fn unique_tmp_dir(tag: &str) -> PathBuf {
        static COUNTER: std::sync::atomic::AtomicUsize =
            std::sync::atomic::AtomicUsize::new(0);
        let n = COUNTER.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        std::env::temp_dir().join(format!("lilas_test_{}_{}_{}", tag, std::process::id(), n))
    }

    fn write_file(path: &Path, bytes: &[u8]) {
        let mut f = File::create(path).unwrap();
        f.write_all(bytes).unwrap();
    }

    // [Codex 2026-12-14] Avoid picking the first random CPZ or guessing by folder title.
    #[test]
    fn cmvs_integrated_patch_prefers_boot_archive() {
        let dir = unique_tmp_dir("amatsu");
        let pack = dir.join("data/pack");
        fs::create_dir_all(&pack).unwrap();
        fs::create_dir_all(dir.join("Pk")).unwrap();
        write_file(&pack.join("bg.cpz"), b"CPZ5xxxx");
        write_file(&pack.join("script.cpz"), b"CPZ5xxxx");
        write_file(&pack.join("start.ps3"), b"PS2A0\0\0\0");
        write_file(&dir.join("Pk/Scripts.pk"), b"PKP");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "cmvs");
        assert_eq!(rep.entry_file, "data/pack/script.cpz");
        assert_eq!(rep.stage, 1);
        assert_eq!(rep.recommended_encoding, "utf8");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn detects_artemis_pfs8_and_multipart() {
        let dir = unique_tmp_dir("artemis_pfs");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("root.pfs"), b"pf8\x00\x00\x00\x00\x00");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "artemis");
        assert_eq!(rep.stage, 1);
        assert_eq!(rep.confidence, 90);
        assert_eq!(rep.entry_file, "root.pfs");
        let _ = fs::remove_dir_all(&dir);

        let dir2 = unique_tmp_dir("artemis_pfs_part");
        let _ = fs::remove_dir_all(&dir2);
        fs::create_dir_all(&dir2).unwrap();
        write_file(&dir2.join("root.pfs.000"), b"pf8\x00\x00\x00\x00\x00");
        let rep2 = detect_game_dir(&dir2).unwrap();
        assert_eq!(rep2.engine_id, "artemis");
        assert_eq!(rep2.stage, 1);
        assert_eq!(rep2.confidence, 90);
        let _ = fs::remove_dir_all(&dir2);
    }

    #[test]
    fn detects_rpgmv_rpgmz_and_webgal() {
        let d_mv = unique_tmp_dir("rpgmv_test");
        let _ = fs::remove_dir_all(&d_mv);
        fs::create_dir_all(d_mv.join("www/js")).unwrap();
        write_file(&d_mv.join("www/index.html"), b"<html></html>");
        write_file(&d_mv.join("www/js/rpg_core.js"), b"// mv");
        let r_mv = detect_game_dir(&d_mv).unwrap();
        assert_eq!(r_mv.engine_id, "rpgmv");
        assert_eq!(r_mv.entry_file, "www/index.html");
        assert_eq!(r_mv.render_mode, RenderMode::WebView);
        let _ = fs::remove_dir_all(&d_mv);

        let d_mz = unique_tmp_dir("rpgmz_test");
        let _ = fs::remove_dir_all(&d_mz);
        fs::create_dir_all(d_mz.join("js")).unwrap();
        write_file(&d_mz.join("index.html"), b"<html></html>");
        write_file(&d_mz.join("js/rmmz_core.js"), b"// mz");
        let r_mz = detect_game_dir(&d_mz).unwrap();
        assert_eq!(r_mz.engine_id, "rpgmz");
        assert_eq!(r_mz.entry_file, "index.html");
        assert_eq!(r_mz.render_mode, RenderMode::WebView);
        let _ = fs::remove_dir_all(&d_mz);

        let d_wg = unique_tmp_dir("webgal_test");
        let _ = fs::remove_dir_all(&d_wg);
        fs::create_dir_all(d_wg.join("game")).unwrap();
        write_file(&d_wg.join("index.html"), b"<html></html>");
        write_file(&d_wg.join("game/config.txt"), b"Game_name:Demo;\nTitle_img:bg.png;\n");
        let r_wg = detect_game_dir(&d_wg).unwrap();
        assert_eq!(r_wg.engine_id, "webgal");
        assert_eq!(r_wg.entry_file, "index.html");
        assert_eq!(r_wg.render_mode, RenderMode::WebView);
        let _ = fs::remove_dir_all(&d_wg);
    }

    // (a) krkr XP3 魔数：XP3 魔数头 +85，startup.tjs +45，合计 130 封顶 100。
    #[test]
    fn detects_krkr_xp3_magic() {
        let dir = unique_tmp_dir("krkr_xp3");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let mut magic = b"XP3\r\n \n\x1a\x8b\x67\x01".to_vec();
        magic.extend_from_slice(&[0u8; 32]);
        write_file(&dir.join("data.xp3"), &magic);
        write_file(&dir.join("startup.tjs"), b"// startup");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "krkr");
        assert_eq!(rep.confidence, 100);
        assert!(!rep.needs_startup_tjs);
        let _ = fs::remove_dir_all(&dir);
    }

    // (b) siglus 组合：Gameexe.ini + Scene/*.x 只给组合分 60。
    #[test]
    fn detects_siglus_gameexe_scene() {
        let dir = unique_tmp_dir("siglus_scene");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("Scene")).unwrap();
        write_file(&dir.join("Gameexe.ini"), b"[Game]\n");
        write_file(&dir.join("Scene").join("0001.x"), b"// scene");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "siglus");
        assert_eq!(rep.confidence, 60);
        let _ = fs::remove_dir_all(&dir);
    }

    // (c) Siglus/RealLive 冲突：reallive = Seen.txt 65 + 组合 25 = 90；
    // siglus = 组合 60；排序键 confidence 降序，reallive 胜出。
    #[test]
    fn siglus_reallive_conflict_prefers_reallive() {
        let dir = unique_tmp_dir("siglus_reallive");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("Scene")).unwrap();
        write_file(&dir.join("Gameexe.ini"), b"[Game]\n");
        write_file(&dir.join("Seen.txt"), b"seen");
        write_file(&dir.join("Scene").join("0001.x"), b"// scene");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "reallive");
        assert_eq!(rep.confidence, 90);
        assert_eq!(rep.candidates.len(), 2);
        assert_eq!(rep.candidates[0].engine_id, "reallive");
        assert_eq!(rep.candidates[0].confidence, 90);
        assert_eq!(rep.candidates[1].engine_id, "siglus");
        assert_eq!(rep.candidates[1].confidence, 60);
        let _ = fs::remove_dir_all(&dir);
    }

    // (d) 预算耗尽：600 个需读头的 .arc 文件超过 MAX_HEADER_READS (512)，
    // 检测不 panic、返回报告（无魔数命中故为 unknown）。
    #[test]
    fn header_budget_exhaustion_does_not_panic() {
        let dir = unique_tmp_dir("budget_hdr");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        for i in 0..600 {
            write_file(&dir.join(format!("data{i:04}.arc")), b"NOPE....");
        }
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "unknown");
        assert_eq!(rep.confidence, 0);
        let _ = fs::remove_dir_all(&dir);
    }

    // (d) 续：超过 MAX_ENTRIES (2048) 的条目数，检测不 panic、返回报告。
    #[test]
    fn entry_budget_exhaustion_does_not_panic() {
        let dir = unique_tmp_dir("budget_entries");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        for i in 0..2100 {
            write_file(&dir.join(format!("f{i:05}.txt")), b"x");
        }
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "unknown");
        let _ = fs::remove_dir_all(&dir);
    }

    // [Muse 2026-12-11] 新增：固定名临时目录（标题即目录名，编码启发式按标题判断时需要）。
    // 名字带 lilas_enc_ / lilas_eng_ 前缀、测试后删除；与 unique_tmp_dir 的并行目录不冲突。
    fn named_tmp_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(name);
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    // ---- 编码启发式（2026-12-11）：日文 → sjis，简中 → gbk，繁中 → big5 ----
    // 日文正例：标题含假名。
    #[test]
    fn japanese_kana_title_recommends_sjis() {
        let dir = named_tmp_dir("lilas_enc_ja_kana_カフェ・ステラと死神の蝶");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.recommended_encoding, "sjis");
        let _ = fs::remove_dir_all(&dir);
    }

    // 日文反例（旧逻辑必错）：纯汉字日文标题「千恋万花」，旧 looks_chinese_hint
    // 因“任一汉字”即置中文提示、建议 gbk；现无日文/简体/繁体信号，默认 sjis。
    #[test]
    fn japanese_kanji_only_title_recommends_sjis() {
        let dir = named_tmp_dir("lilas_enc_ja_kanji_千恋万花");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.recommended_encoding, "sjis");
        let _ = fs::remove_dir_all(&dir);
    }

    // 日文反例 2：共用字标题「学園」（学/園中日同形），旧逻辑建议 gbk，现建议 sjis。
    #[test]
    fn japanese_shared_kanji_title_recommends_sjis() {
        let dir = named_tmp_dir("lilas_enc_ja_shared_学園");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.recommended_encoding, "sjis");
        let _ = fs::remove_dir_all(&dir);
    }

    // 简中正例（字形信号）：标题含简体特有字「馆」（日文写法是 館），建议 gbk。
    #[test]
    fn simplified_chars_title_recommends_gbk() {
        let dir = named_tmp_dir("lilas_enc_chs_星光咖啡馆与死神之蝶");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.recommended_encoding, "gbk");
        let _ = fs::remove_dir_all(&dir);
    }

    // 繁中正例（字形信号）：标题含繁体特有字「與」（日文写法是 与），建议 big5。
    #[test]
    fn traditional_chars_title_recommends_big5() {
        let dir = named_tmp_dir("lilas_enc_cht_星光咖啡館與死神之蝶");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.recommended_encoding, "big5");
        let _ = fs::remove_dir_all(&dir);
    }

    // 繁中反例：日文标题「龍が如く」含繁体形汉字「龍」，但「龍」刻意不在繁体特有字表里
    // （日文仍用，如「龍が如く」），且含平假名「が」→ 日文信号胜出，建议 sjis 而非 big5。
    #[test]
    fn japanese_title_with_traditional_looking_kanji_recommends_sjis() {
        let dir = named_tmp_dir("lilas_enc_ja_ryu_龍が如く");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.recommended_encoding, "sjis");
        let _ = fs::remove_dir_all(&dir);
    }

    // ---- 引擎验收 detector 证据（2026-12-11，任务 8）：siglus / ethornell / fvp / sena ----
    // 注意：这些测试只证明“目录识别”，不证明 A1–A8（启动/重进/存档等仍需真游戏，见 ENGINE-ACCEPTANCE.md）。

    // siglus_rs 正例：Scene.pck（Siglus 场景包）命中 siglus 规则 70 分。
    #[test]
    fn detects_siglus_scene_pck() {
        let dir = unique_tmp_dir("siglus_pck");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("Scene.pck"), b"\x00\x01\x02\x03");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "siglus");
        assert_eq!(rep.confidence, 70);
        assert_eq!(rep.entry_file, "Scene.pck");
        assert_eq!(rep.render_mode, RenderMode::CpuRgba8);
        let _ = fs::remove_dir_all(&dir);
    }

    // ethornell_rs 正例 2：PackFile 魔数（BGI .arc 的第二种魔数）命中 ethornell 90 分。
    #[test]
    fn detects_ethornell_packfile_magic() {
        let dir = unique_tmp_dir("ethornell_pack");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("data.arc"), b"PackFile    \x00\x00\x00\x00");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "ethornell");
        assert_eq!(rep.confidence, 90);
        assert_eq!(rep.render_mode, RenderMode::CpuRgba8);
        let _ = fs::remove_dir_all(&dir);
    }

    // ethornell_rs 反例：.arc 文件无 BGI 魔数，不得误判为 ethornell。
    #[test]
    fn arc_without_bgi_magic_is_not_ethornell() {
        let dir = unique_tmp_dir("ethornell_neg");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("data.arc"), b"NOPE....");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "unknown");
        assert_eq!(rep.confidence, 0);
        assert!(rep.candidates.is_empty());
        let _ = fs::remove_dir_all(&dir);
    }

    // rfvp 正例：.hcb 扩展名命中 fvp 规则 85 分。
    #[test]
    fn detects_fvp_hcb() {
        let dir = unique_tmp_dir("fvp_hcb");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("movie.hcb"), b"\x00\x01\x02\x03");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "fvp");
        assert_eq!(rep.confidence, 85);
        assert_eq!(rep.entry_file, "movie.hcb");
        assert_eq!(rep.render_mode, RenderMode::CpuRgba8);
        let _ = fs::remove_dir_all(&dir);
    }

    // rfvp 正例 2：.bch 扩展名同样命中 fvp 规则 85 分。
    #[test]
    fn detects_fvp_bch() {
        let dir = unique_tmp_dir("fvp_bch");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("movie.bch"), b"\x00\x01\x02\x03");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "fvp");
        assert_eq!(rep.confidence, 85);
        assert_eq!(rep.entry_file, "movie.bch");
        let _ = fs::remove_dir_all(&dir);
    }

    // rfvp 反例：movie.hcb.txt（扩展名不是 .hcb）不得误判为 fvp。
    #[test]
    fn hcb_txt_suffix_is_not_fvp() {
        let dir = unique_tmp_dir("fvp_neg");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("movie.hcb.txt"), b"not a game");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "unknown");
        assert_eq!(rep.confidence, 0);
        assert!(rep.candidates.is_empty());
        let _ = fs::remove_dir_all(&dir);
    }

    // sena_rs (SoftPAL) 正例：.pac + "PAC " 魔数命中 softpal 规则 85 分。
    #[test]
    fn detects_softpal_pac_magic() {
        let dir = unique_tmp_dir("softpal_pac");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("data.pac"), b"PAC \x00\x00\x00\x00");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "softpal");
        assert_eq!(rep.confidence, 85);
        assert_eq!(rep.entry_file, "data.pac");
        assert_eq!(rep.render_mode, RenderMode::CpuRgba8);
        let _ = fs::remove_dir_all(&dir);
    }

    // sena_rs (SoftPAL) 正例 2：script.src 弱信号命中 softpal 规则 40 分。
    #[test]
    fn detects_softpal_script_src() {
        let dir = unique_tmp_dir("softpal_src");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("script.src"), b"// softpal script");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "softpal");
        assert_eq!(rep.confidence, 40);
        assert_eq!(rep.render_mode, RenderMode::CpuRgba8);
        let _ = fs::remove_dir_all(&dir);
    }

    // sena_rs (SoftPAL) 反例：.pac 文件无 SoftPAL 魔数，不得误判为 softpal。
    #[test]
    fn pac_without_magic_is_not_softpal() {
        let dir = unique_tmp_dir("softpal_neg");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("data.pac"), b"NOPE....");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "unknown");
        assert_eq!(rep.confidence, 0);
        assert!(rep.candidates.is_empty());
        let _ = fs::remove_dir_all(&dir);
    }
    #[test]
    fn pdt_scores_with_gameexe_regardless_of_order() {
        let dir = unique_tmp_dir("pdt_pair");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("Gameexe.ini"), b"[Game]\n");
        write_file(&dir.join("voice.pdt"), b"\x00\x01\x02\x03");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "reallive");
        assert_eq!(rep.confidence, 70);
        let _ = fs::remove_dir_all(&dir);
    }

    // 繁体提示建议 big5；简体提示仍建议 gbk（对照组）。
    #[test]
    fn traditional_hint_recommends_big5() {
        let dir = unique_tmp_dir("cht_game");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("readme.txt"), b"hi");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.recommended_encoding, "big5");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn simplified_hint_still_recommends_gbk() {
        let dir = unique_tmp_dir("chs_game");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("readme.txt"), b"hi");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.recommended_encoding, "gbk");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn detects_bgi_and_chinese_hint() {
        let dir = std::env::temp_dir().join("lilas_test_bgi_chs");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let mut f = File::create(dir.join("data01000.arc")).unwrap();
        f.write_all(b"BURIKO ARC20\x00\x00\x00\x00").unwrap();
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "ethornell");
        // [Muse 2026-12-11] 原文：assert_eq!(rep.render_mode, RenderMode::NativeView)。
        // 原因：detector 的 ethornell render_mode 已同步为 cpu_rgba8（宿主实测，见 engine_meta 注释）。
        assert_eq!(rep.render_mode, RenderMode::CpuRgba8);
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

    // [Muse 2026-12-11] 新增：ONS 正例——0.txt（明文脚本）命中 onscripter 规则 80 分。
    // 依据：docs/ONS-PLAN.md 步骤 5（正例 1 个、反例 1 个）。
    #[test]
    fn detects_onscripter_0_txt() {
        let dir = unique_tmp_dir("ons_0txt");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("0.txt"), b";mode800,600,0\n*define\n");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "onscripter");
        assert_eq!(rep.confidence, 80);
        assert_eq!(rep.entry_file, "0.txt");
        assert_eq!(rep.render_mode, RenderMode::CpuRgba8);
        let _ = fs::remove_dir_all(&dir);
    }

    // [Muse 2026-12-11] 新增：ONS 正例——nscript.dat（编译脚本）命中 80 分。
    #[test]
    fn detects_onscripter_nscript_dat() {
        let dir = unique_tmp_dir("ons_nscript");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("nscript.dat"), b"\x00\x01\x02\x03");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "onscripter");
        assert_eq!(rep.confidence, 80);
        assert_eq!(rep.entry_file, "nscript.dat");
        let _ = fs::remove_dir_all(&dir);
    }

    // [Muse 2026-12-11] 新增：ONS 正例——nscr_sec.dat（加密脚本）命中 80 分。
    #[test]
    fn detects_onscripter_nscr_sec_dat() {
        let dir = unique_tmp_dir("ons_nscrsec");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("nscr_sec.dat"), b"\x00\x01\x02\x03");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "onscripter");
        assert_eq!(rep.confidence, 80);
        assert_eq!(rep.entry_file, "nscr_sec.dat");
        let _ = fs::remove_dir_all(&dir);
    }

    // [Muse 2026-12-11] 新增：ONS 双标记饱和——0.txt + nscript.dat 各 80 分，
    // 合计 160 封顶 100（add_score 内 min(100)），仍为 onscripter。
    #[test]
    fn detects_onscripter_two_markers_saturate() {
        let dir = unique_tmp_dir("ons_two");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("0.txt"), b";mode800,600,0\n*define\n");
        write_file(&dir.join("nscript.dat"), b"\x00\x01\x02\x03");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "onscripter");
        assert_eq!(rep.confidence, 100);
        let _ = fs::remove_dir_all(&dir);
    }

    // [Muse 2026-12-11] 新增：ONS 反例——只有 readme.txt + cover.png 的目录
    // 不得误判为 onscripter（无任何引擎信号，unknown / 0）。
    #[test]
    fn non_ons_dir_is_not_onscripter() {
        let dir = unique_tmp_dir("ons_negative");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("readme.txt"), b"not a game");
        write_file(&dir.join("cover.png"), b"\x89PNG\r\n\x1a\n");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "unknown");
        assert_eq!(rep.confidence, 0);
        assert!(rep.candidates.is_empty());
        let _ = fs::remove_dir_all(&dir);
    }

    // [Codex 2026-12-13] 存档截图不可充当 CD 印刷面，也不能挤掉正式封面。
    #[test]
    fn disc_art_excludes_save_previews() {
        let dir = unique_tmp_dir("disc_art");
        fs::create_dir_all(dir.join("SaveData")).unwrap();
        write_file(&dir.join("startup.tjs"), b"");
        write_file(&dir.join("SaveData/data_continue.bmp"), b"bmp");
        assert!(detect_game_dir(&dir).unwrap().cover_rel_path.is_empty());
        write_file(&dir.join("SaveData/cover.png"), b"png");
        write_file(&dir.join("title.jpg"), b"jpg");
        assert_eq!(detect_game_dir(&dir).unwrap().cover_rel_path, "title.jpg");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn detects_crysirror_2d_engines() {
        // LiveMaker
        let lm = unique_tmp_dir("crysirror_livemaker");
        fs::create_dir_all(&lm).unwrap();
        write_file(&lm.join("00000001.lsb"), b"LSB");
        let rep = detect_game_dir(&lm).unwrap();
        assert_eq!(rep.engine_id, "livemaker");
        assert_eq!(rep.stage, 1);
        let _ = fs::remove_dir_all(&lm);

        // RGSS (RPG Maker VX Ace)
        let rgss = unique_tmp_dir("crysirror_rgss");
        fs::create_dir_all(&rgss).unwrap();
        write_file(&rgss.join("Game.rgss3a"), b"RGSSAD\0\x03xxxx");
        let rep = detect_game_dir(&rgss).unwrap();
        assert_eq!(rep.engine_id, "rgss");
        assert_eq!(rep.confidence, 95);
        let _ = fs::remove_dir_all(&rgss);

        // RPG Maker 2000/2003
        let r2k = unique_tmp_dir("crysirror_rpg2k");
        fs::create_dir_all(&r2k).unwrap();
        write_file(&r2k.join("RPG_RT.ldb"), b"LcfDataBase");
        let rep = detect_game_dir(&r2k).unwrap();
        assert_eq!(rep.engine_id, "rpg2k");
        let _ = fs::remove_dir_all(&r2k);

        // WOLF RPG Editor
        let wolf = unique_tmp_dir("crysirror_wolf");
        fs::create_dir_all(&wolf).unwrap();
        write_file(&wolf.join("Data.wolf"), b"DX");
        let rep = detect_game_dir(&wolf).unwrap();
        assert_eq!(rep.engine_id, "wolf");
        let _ = fs::remove_dir_all(&wolf);

        // Malie
        let malie = unique_tmp_dir("crysirror_malie");
        fs::create_dir_all(&malie).unwrap();
        write_file(&malie.join("data.lib"), b"LIBP\x00\x00\x00\x01");
        let rep = detect_game_dir(&malie).unwrap();
        assert_eq!(rep.engine_id, "malie");
        let _ = fs::remove_dir_all(&malie);
    }

    #[test]
    fn detects_siglus_chinese_variants_without_renaming() {
        // Steam CLANNAD layout: GameexeZH.dat + SceneZH.pck + SteamConfig.ini
        let steam = unique_tmp_dir("siglus_steam_zh");
        let _ = fs::remove_dir_all(&steam);
        fs::create_dir_all(&steam).unwrap();
        write_file(&steam.join("GameexeZH.dat"), b"\x00\x01\x02\x03");
        write_file(&steam.join("SceneZH.pck"), b"\x00\x01\x02\x03");
        write_file(&steam.join("SteamConfig.ini"), b"[Settings]\r\nLanguage = schinese\r\n");
        let rep = detect_game_dir(&steam).unwrap();
        assert_eq!(rep.engine_id, "siglus");
        assert_eq!(rep.confidence, 100);
        assert_eq!(rep.entry_file, "SceneZH.pck");
        assert_eq!(rep.recommended_encoding, "gbk");
        let _ = fs::remove_dir_all(&steam);

        // Fan CHS layout: Scene.pck + Scene.chs + Gameexe.chs -> prefers Scene.chs & gbk
        let fan = unique_tmp_dir("siglus_fan_chs");
        let _ = fs::remove_dir_all(&fan);
        fs::create_dir_all(&fan).unwrap();
        write_file(&fan.join("Scene.pck"), b"\x00\x01");
        write_file(&fan.join("Scene.chs"), b"\x00\x02");
        write_file(&fan.join("Gameexe.chs"), b"\x00\x03");
        let rep_fan = detect_game_dir(&fan).unwrap();
        assert_eq!(rep_fan.engine_id, "siglus");
        assert_eq!(rep_fan.confidence, 100);
        assert_eq!(rep_fan.entry_file, "Scene.chs");
        assert_eq!(rep_fan.recommended_encoding, "gbk");
        let _ = fs::remove_dir_all(&fan);
    }

    #[test]
    fn japanese_joyo_kanji_and_scn_filename_do_not_false_trigger_chinese() {
        let dir = named_tmp_dir("lilas_enc_ja_joyo_物語と時間");
        write_file(&dir.join("scn01.arc"), b"BURIKO ARC20\x00\x00\x00\x00");
        write_file(&dir.join("icon.icns"), b"icns");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "ethornell");
        assert_eq!(rep.recommended_encoding, "sjis");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn bare_text_dat_does_not_false_positive_softpal() {
        let dir = unique_tmp_dir("bare_text_dat");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("text.dat"), b"generic data");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "unknown");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn canonical_boot_entry_overrides_earlier_archive() {
        let dir = unique_tmp_dir("krkr_entry_order");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let mut magic = b"XP3\r\n \n\x1a\x8b\x67\x01".to_vec();
        magic.extend_from_slice(&[0u8; 16]);
        write_file(&dir.join("aaa_bgm.xp3"), &magic);
        write_file(&dir.join("zzz_data.xp3"), &magic);
        write_file(&dir.join("startup.tjs"), b"// boot");
        let rep = detect_game_dir(&dir).unwrap();
        assert_eq!(rep.engine_id, "krkr");
        assert_eq!(rep.entry_file, "startup.tjs");
        let _ = fs::remove_dir_all(&dir);
    }
}
