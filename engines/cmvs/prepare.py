#!/usr/bin/env python3
"""[Codex 2026-12-14] Apply reversible build patches to a fresh git archive only."""
from pathlib import Path
import sys

root = Path(sys.argv[1]).resolve()
if (root / ".git").exists():
    raise SystemExit("use an exported tree, never patch the checkout")

def patch(path, old, new):
    file = root / path
    data = file.read_text()
    if data.count(old) != 1:
        raise SystemExit(f"unexpected upstream layout in {path}: {old!r}")
    file.write_text(data.replace(old, new))

# Keep the installed startup bytecode, including the v1.03 update.cpz mounts.
amatsu = "crates/cmvs-patch/src/amatsutsumi.rs"
original = r's.bytes == b"\x83A\x83}\x83c\x83c\x83~"'
patch(amatsu, original, original + " || " + original[:-1] + '[ver.1.03]"')

# [Codex 2026-12-14] Mobile converter. Keep the CLI intact, compile its
# script/PNG routines as a separate library module with bounded PKP input.
here = Path(__file__).resolve().parent
apple = "platforms/apple/native/"
core = "crates/cmvs-core/src/"
mobile = "crates/cmvs-patch/src/mobile.rs"
(root / mobile).write_text((root / amatsu).read_text())
(root / "crates/cmvs-patch/src/lib.rs").write_text(
    (here / "cache.rs").read_text().replace("mod amatsutsumi;", '#[path="mobile.rs"] mod amatsutsumi;'))
patch("crates/cmvs-patch/Cargo.toml", "[dependencies]", """[dependencies]
flate2 = { version = "=1.1.11", default-features = false, features = ["zlib-rs"] }
tempfile.workspace = true""")
patch(apple+"Cargo.toml", "[dependencies]", """[dependencies]
cmvs-patch = { path = "../../../crates/cmvs-patch" }""")
patch("Cargo.lock", '"cmvs-patch"\nversion = "0.1.0"\ndependencies = [\n "cmvs-assembler",\n "cmvs-core",\n "encoding_rs",\n "png",',
      '"cmvs-patch"\nversion = "0.1.0"\ndependencies = [\n "cmvs-assembler",\n "cmvs-core",\n "encoding_rs",\n "flate2",\n "png",\n "tempfile",')
patch("Cargo.lock", '"cmvs-input",\n "cmvs-wgpu",\n "cpal",', '"cmvs-input",\n "cmvs-patch",\n "cmvs-wgpu",\n "cpal",')
patch(mobile, "    format::cmv::CmvIndex,\n", "")
patch(mobile, "stage: &Path, encoding: OutputEncoding)", "stage: &Path, encoding: OutputEncoding, cancelled: &dyn Fn() -> bool)")
patch(mobile, "let name = std::str::from_utf8(name)?;", """if cancelled() { return Err("cancelled".into()); }
        let name = std::str::from_utf8(name)?;""")
patch(mobile, "        let mut entries = BTreeMap::new();\n", "")
patch(mobile, "entries.insert(i, converted.bytes);", """if cancelled() { return Err("cancelled".into()); }
                write_new(&output.join(std::str::from_utf8(&entry.name)?), &converted.bytes)?;""")
patch(mobile, '        write_archive(&mut file, &index, &output.join(archive), &entries, &[])?;\n        println!("Rebuilt {archive}");', "")
data = (root / mobile).read_text()
(root / mobile).write_text(data[:data.index('    let mut report = String::from("name\\twidth')]+'    Ok(())\n}\n')

# Scope every override to the active bootstrap, never a process-global game.
(root / apple / "src/overlay.rs").write_text((here / "overlay.rs").read_text())
patch(core+"host/filesystem.rs", "    /// Open an existing file for reading.\n    fn open_read",
      "    fn aria_cache(&self) -> Option<&Path> { None }\n    /// Open an existing file for reading.\n    fn open_read")
patch(apple+"src/lib.rs", "mod inspect;", "mod inspect;\nmod overlay;")
patch(apple+"src/lib.rs", "    user: PathBuf,", "    user: PathBuf,\n    cache: Option<PathBuf>,")
# [Codex 2026-12-14] Use one Rust canonical root for key.cfg, boot, audio and resource checks.
# Foundation can give us /var/... while realpath returns /private/var/... .
patch(apple+"src/lib.rs", "fn open(c: Config) -> Result<Self> {", """fn open(mut c: Config) -> Result<Self> {
        c.root = c.root.canonicalize()?;""")
patch(apple+"src/lib.rs", "let boot = inspect::bootstrap(&c.root, c.profile.as_deref(), &c.encoding)?;", """let boot = if let Some(cache) = c.cache {
            let fs = overlay::Overlay { root: c.root.clone(), cache };
            cmvs_host::GameBootstrap::load(std::sync::Arc::new(fs), &c.root, Some("cmvs-20160201"),
                cmvs_host::EncodingPolicy::Explicit(cmvs_font::text_codec::parse("utf-8")?))?
        } else { inspect::bootstrap(&c.root, c.profile.as_deref(), &c.encoding)? };""")
with (root / apple / "src/ffi.rs").open("a") as f:
    f.write("""
#[unsafe(no_mangle)]
extern "C" fn aria_cancel_code(h: *mut Handle, code: u8) -> i32 {
    call(h, |h| {
        h.player()?.session.input.cancel_code(code);
        Ok(0)
    })
}
#[unsafe(no_mangle)]
extern "C" fn aria_prepare(h: *mut Handle, root: *const c_char, cache: *const c_char,
    ctx: *mut c_void, cancelled: extern "C" fn(*mut c_void) -> bool) -> i32 {
    call(h, |h| {
        let dir = cmvs_patch::prepare(Path::new(&string(root)?), Path::new(&string(cache)?), &|| cancelled(ctx))?;
        h.output(json!({"cache":dir}))
    })
}
""")
# Preserve both update mounts and the updated intcode. For translated scripts
# prefer the patch's code and text together in both preview and live lookup.
for indent, marker in [(16, 'if let Some(entry) = index.lookup(name)? {'),
                       (12, 'if let Some(entry) = open.index.lookup(name)? {')]:
    patch(core+"runtime/script_control.rs", marker, r'''if self.fs.aria_cache().is_some() && path.ends_with(b"update.cpz")
                    && matches!(name, b"intproc.ps3" | b"omake.ps3" | b"sn2504.ps3" | b"sn4014n.ps3") { continue; }
''' + " "*indent + marker)
marker = "        let tables =\n            std::iter::once((self.command, self.entries))"
resources = root / core / "host/resources.rs"
data = resources.read_text()
assert marker in data
resources.write_text(data.replace(marker, r"""        if let Some(cache) = self.archives.fs.aria_cache()
            && name.ends_with(b".pb3") && !name.iter().any(|b| b"/\\:".contains(b))
            && let Ok(file) = std::str::from_utf8(name) {
            match std::fs::read(cache.join(file)) {
                Ok(bytes) => return Ok(Some(ResourceRead { bytes, key: None })),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => (),
                Err(e) => return Err(e.into()),
            }
        }
""" + marker, 1))
patch(core+"host/movie.rs", "        relative.extend_from_slice(name);", r"""        if self.fs.aria_cache().is_some()
            && matches!(name, b"op.cmv" | b"op2.cmv" | b"c1.cmv" | b"c2.cmv" | b"c3.cmv" | b"c4.cmv")
            && self.root.join("Pk").join(std::str::from_utf8(name)?).is_file() {
            relative = b"Pk\\".to_vec();
        }
        relative.extend_from_slice(name);""")

# [Codex 2026-12-14] An iPhone has no Windows title-bar icon. The mobile
# Amatsutsumi distribution omits this one optional asset. Keep errors for
# invalid files, path escapes, permission failures and every other resource.
patch(core+"host/platform.rs", "                let bytes = assets.read(&name)?;", """                let bytes = match assets.read(&name) {
                    #[cfg(target_os = "ios")]
                    Err(e) if name.eq_ignore_ascii_case(b"amatsutsumi.ico") && e
                        .downcast_ref::<crate::host::filesystem::PathError>()
                        .is_some_and(|error| error.is_not_found()) => {
                        call.complete(0x4004)?;
                        return Ok(PlatformEvent::Applied);
                    }
                    other => other?,
                };""")

# [AGT-Neon 2026-12-14] Mobile CMVS packages (such as amatsutsumi-mobile.zip) omit PC key.cfg.
# KeyBindingPolicy::Optional previously fell back to all-zero KeyBindings::default(), leaving
# left-click (Action 0), right-click (Action 1), wheel backlog, and movie skip completely unbound.
# Fall back to standard CMVS key.cfg bindings when key.cfg is absent under optional policy.
patch(core+"host/input.rs",
      "Err(error) if !required && error.is_not_found() => return Ok(Self::default()),",
      """Err(error) if !required && error.is_not_found() => {
                return Ok(Self([
                    [1, 12, 22, 0, 0],  // 01: Confirm / Left-Click / Enter / Skip Movie
                    [3, 13, 25, 0, 0],  // 02: Cancel / Right-Click / Esc
                    [33, 8, 0, 0, 0],   // 03: Up
                    [34, 9, 0, 0, 0],   // 04: Down
                    [35, 10, 0, 0, 0],  // 05: Left
                    [36, 11, 0, 0, 0],  // 06: Right
                    [3, 26, 0, 0, 0],   // 07: Hide UI (Right / Space)
                    [23, 0, 0, 0, 0],   // 08: Shift
                    [24, 0, 0, 0, 0],   // 09: Ctrl Skip
                    [0; 5],             // 10
                    [4, 27, 0, 0, 0],   // 11: Backlog (Wheel Up / PgUp)
                    [0; 5], [0; 5], [0; 5],
                    [0, 25, 0, 0, 0],   // 15: Esc Menu
                    [4, 27, 0, 0, 0],   // 16: Scroll Up
                    [5, 28, 0, 0, 0],   // 17: Scroll Down
                    [0; 5], [0; 5], [0; 5],
                    [5, 0, 0, 0, 0],    // 21: Wheel Down Advance
                    [30, 0, 0, 0, 0],   // 22
                    [4, 33, 0, 0, 0],   // 23: Prev
                    [5, 34, 0, 0, 0],   // 24: Next
                ]));
            }""")
