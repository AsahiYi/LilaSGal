//! [Codex 2026-12-14] Only the known Amatsutsumi patch is unpacked.
//! All writes stay in an atomically published private cache.
mod amatsutsumi;
#[allow(dead_code)]
mod common;

use cmvs_core::format::digest::{sha256_reader, to_hex};
use common::Result;
use std::{fs, io::{Read, Seek, SeekFrom}, path::{Path, PathBuf}};

fn verified(game: &Path, name: &str, expected: &str) -> Result<fs::File> {
    let path = game.join(name).canonicalize()?;
    if !path.starts_with(game) { return Err("patch file outside game".into()); }
    let mut file = fs::File::open(path)?;
    if file.metadata()?.len() > 150 << 20 || to_hex(&sha256_reader(&mut file)?) != expected {
        return Err(format!("不支持的天津罪补丁版本或文件不完整 ({name})").into());
    }
    file.rewind()?;
    Ok(file)
}

fn extract(mut file: fs::File, dir: &Path, count: u32, update: bool) -> Result<()> {
    fs::create_dir_all(dir)?;
    let mut header = [0; 12];
    file.read_exact(&mut header)?;
    let word = |s: &[u8]| u32::from_le_bytes(s[..4].try_into().unwrap());
    if &header[..8] != b"PKP\0\0\0\0\0" || word(&header[8..]) != count {
        return Err("invalid PKP index".into());
    }
    let mut cursor = 12 + 176 * count as u64;
    for i in 0..count {
        file.seek(SeekFrom::Start(12 + 176 * i as u64))?;
        let mut row = [0; 176];
        file.read_exact(&mut row)?;
        let (offset, size, stored) = (word(&row) as u64, word(&row[4..]) as u64, word(&row[8..]) as u64);
        let mut name = String::new();
        for pair in row[48..].chunks_exact(2) {
            if pair == [0,0] { break; }
            if pair[1] != 0 || !(pair[0].is_ascii_graphic()) || b"/\\:".contains(&pair[0]) {
                return Err("unsafe PKP name".into());
            }
            name.push(pair[0] as char);
        }
        let path = dir.join(&name);
        if name.is_empty() || name == "." || name == ".." || path.is_file() != update
            || offset != cursor || size == 0 || size > 64 << 20 || stored == 0 || stored > 64 << 20 {
            return Err(format!("invalid PKP entry {name}").into());
        }
        file.seek(SeekFrom::Start(offset))?;
        let input = (&mut file).take(stored);
        let mut out = fs::File::create(path)?;
        let n = if stored == size {
            std::io::copy(&mut {input}, &mut out)?
        } else {
            std::io::copy(&mut flate2::read::DeflateDecoder::new(input).take(size+1), &mut out)?
        };
        if n != size { return Err("truncated PKP member".into()); }
        cursor += stored;
    }
    if cursor != file.metadata()?.len() { return Err("trailing PKP bytes".into()); }
    Ok(())
}

// [Codex 2026-12-14] Reject partial caches, including empty files and links.
fn complete(dir: &Path) -> std::io::Result<bool> {
    let mut images = 0;
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        if !entry.file_type()?.is_file() || entry.metadata()?.len() == 0 { return Ok(false); }
        let name = entry.file_name();
        if name == "script.cpz" || name == "start.ps3" { continue; }
        if entry.path().extension().is_none_or(|e| e != "pb3") { return Ok(false); }
        images += 1;
    }
    Ok(images == 114 && dir.join("script.cpz").is_file() && dir.join("start.ps3").is_file())
}

pub fn prepare(game: &Path, cache: &Path, cancelled: &dyn Fn() -> bool) -> Result<Option<PathBuf>> {
    if !game.join("Pk/Scripts.pk").is_file() { return Ok(None); }
    let game = game.canonicalize()?;
    let scripts = verified(&game, "Pk/Scripts.pk", "46d1c5b62f227e07c56fd63d1ab718f03f314b90e333e2d4c67f6b8f3c855a23")?;
    let updates = verified(&game, "Scriptspk.UPD", "47fa7ef7c927d7b9c3e6502394fe3322366d45d207cbd2d8be79bad8fe93e839")?;
    verified(&game, "data/pack/script.cpz", "92b367e8c3d2791f1dd2ca8426581974fbb640d2766f2e82ab12383d2f5359e4")?;
    let v103 = game.join("data/pack/update.cpz").is_file();
    let version = if v103 { "103" } else { "100" };
    verified(&game, "data/pack/start.ps3", if v103 {
        "14a5f200dc0c8dfc00cbc1c3293d09849fd4da060ecdc1d6cbced031691a4986"
    } else { "c338313949a803e834acf0d746c93f09c4d41f558af8fb6c13ab1ee55aff2bd0" })?;
    let graphics = verified(&game, "Pk/Graphic.pk", "e681f35ee0b6d311ab7894338462b8f13258d6017c0603ec8a8e7d41d352b9dc")?;
    if v103 {
        verified(&game, "data/pack/update.cpz", "110227721cc13338468e3b31ddfd6ffb3d06b0fe94fd799ef2cc5fa0506c3cf8")?;
    }
    fs::create_dir_all(cache)?;
    let dest = cache.join(format!("amatsu-{version}-utf8-v1"));
    if dest.is_dir() && complete(&dest)? { return Ok(Some(dest)); }
    if cancelled() { return Err("cancelled".into()); }
    let tmp = tempfile::tempdir_in(cache)?;
    let stage = tmp.path();
    extract(scripts, &stage.join("sc-lzss"), 86, false)?;
    extract(updates, &stage.join("sc-lzss"), 27, true)?;
    extract(graphics, &stage.join("pic"), 114, false)?;
    amatsutsumi::run(&game, stage, common::OutputEncoding::Utf8, cancelled)?;
    if cancelled() { return Err("cancelled".into()); }
    if !complete(&stage.join("pack"))? { return Err("incomplete CMVS cache".into()); }
    if dest.is_dir() { fs::remove_dir_all(&dest)?; }
    else if dest.exists() { fs::remove_file(&dest)?; }
    fs::rename(stage.join("pack"), &dest)?;
    Ok(Some(dest))
}
