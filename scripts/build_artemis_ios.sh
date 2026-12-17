#!/usr/bin/env bash
set -euo pipefail

# Build zero-GPL MPL-2.0 Artemis Engine (`artemis.framework`) for iOS device or simulator
# from the pinned `engines/manifest.json` entry (`Project-Shinkirou/art3m1s-core`).
#
# Usage:
#   ./scripts/build_artemis_ios.sh                   # default: aarch64-apple-ios (device)
#   ./scripts/build_artemis_ios.sh x86_64-apple-ios  # Intel macOS iOS Simulator

TARGET="${1:-aarch64-apple-ios}"
case "${TARGET}" in
  aarch64-apple-ios)
    IS_SIMULATOR=0
    SUPPORTED_PLATFORM="iPhoneOS"
    VCPKG_TRIPLET="arm64-ios"
    SIM_ARCHIVE_NAME=""
    ;;
  x86_64-apple-ios)
    IS_SIMULATOR=1
    SUPPORTED_PLATFORM="iPhoneSimulator"
    VCPKG_TRIPLET="x64-ios"
    SIM_ARCHIVE_NAME="artemis-ios-sim-x86_64.tar.gz"
    ;;
  aarch64-apple-ios-sim)
    IS_SIMULATOR=1
    SUPPORTED_PLATFORM="iPhoneSimulator"
    VCPKG_TRIPLET="arm64-ios-sim"
    SIM_ARCHIVE_NAME="artemis-ios-sim-arm64.tar.gz"
    ;;
  *)
    echo "Unsupported TARGET: ${TARGET}" >&2
    exit 1
    ;;
esac

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT_DIR}/engines/manifest.json"
WORK_DIR="${LILAS_ENGINE_WORK_DIR:-${ROOT_DIR}/build/engines/artemis}"
SRC_DIR="${WORK_DIR}/src"
OUT_ENGINES_DIR="${ROOT_DIR}/out/engines"
if [[ "${IS_SIMULATOR}" -eq 1 ]]; then
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/SimFrameworks"
else
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/Frameworks"
fi

mkdir -p "${WORK_DIR}" "${OUT_ENGINES_DIR}" "${VENDOR_FW_DIR}"
export CARGO_TARGET_DIR="${WORK_DIR}/cargo-target"

read -r REPO COMMIT ASSET_NAME < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
e = next(x for x in m["engines"] if x["id"] == "artemis")
print(e["repo"], e["commit"], e["asset_name"])
' "${MANIFEST}")
if [[ -n "${SIM_ARCHIVE_NAME}" ]]; then
  ASSET_NAME="${SIM_ARCHIVE_NAME}"
fi

echo "[artemis] Target: ${TARGET} (${SUPPORTED_PLATFORM})"
echo "[artemis] Repo:   ${REPO} @ ${COMMIT}"

if [[ ! -d "${SRC_DIR}/.git" ]]; then
  git clone --no-checkout "${REPO}" "${SRC_DIR}"
fi
(
  cd "${SRC_DIR}"
  git cat-file -e "${COMMIT}^{commit}" 2>/dev/null || git fetch --depth 1 origin "${COMMIT}" || git fetch origin "${COMMIT}"
  git checkout --force "${COMMIT}"
)

# Guard MetalFX weak_framework for Intel iOS Simulator (target triple x86_64-apple-ios lacks "-sim")
python3 - "${SRC_DIR}" << 'PY'
import pathlib, sys
src = pathlib.Path(sys.argv[1])
for p in [src / "build.rs", src / "crates/art3m1s-render/build.rs"]:
    if not p.exists():
        continue
    txt = p.read_text(encoding="utf-8")
    old = 'let simulator = target.contains("ios-sim") || target.contains("simulator");'
    new = 'let simulator = target.contains("ios-sim") || target.contains("simulator") || target == "x86_64-apple-ios";'
    if old in txt:
        p.write_text(txt.replace(old, new), encoding="utf-8")
PY

# Route runtime shader requests that name the mobile GLSL programs
# (`system/shader/mb/*.glsl`, `sw/*.glsl`, ...) to the sibling `pc/*.hlsl`
# program shipped in the same archive: art3m1s-render's runtime shader ABI is
# the Direct3D9-shaped Artemis HLSL program, not native GLSL, so compiling the
# GLSL file directly fails with "Artemis HLSL has no void ps() function".
python3 - "${SRC_DIR}" << 'PY'
import pathlib, sys

root = pathlib.Path(sys.argv[1])
path = root / "src/runtime/events.rs"
text = path.read_text(encoding="utf-8")
marker = "art3m1s: pc-hlsl shader fallback"
if marker in text:
    print("[artemis] shader fallback patch already applied")
    sys.exit(0)

old = '''        let source = match self.resources.read_file(file) {
            Ok(source) => source,
            Err(error) => {
                crate::core_warn!("[shader] 读取失败 id={} file={}: {}", id, file, error);
                return;
            }
        };
        match self.gpu.register_hlsl_shader(id, &source) {
            Ok(_) => {
                crate::core_info!("[shader] 已加载 id={} file={}", id, file);
            }
            Err(error) => {
                crate::core_error!("[shader] 编译失败 id={} file={}: {}", id, file, error);
            }
        }
    }
'''

new = r'''        // art3m1s: pc-hlsl shader fallback. Mobile builds declare `[lyshader]`
        // against `system/shader/mb/*.glsl` (native GLSL for the phone GL
        // backends), while this runtime's shader ABI is the Direct3D9-shaped
        // Artemis HLSL program. Resolve such a request to the sibling
        // `pc/<name>.hlsl` program from the same archive first.
        let mut resolved = file.to_owned();
        let mut source = None;
        let mut read_error = None;
        for candidate in Self::shader_source_candidates(file) {
            match self.resources.read_file(&candidate) {
                Ok(bytes) => {
                    if candidate != file {
                        crate::core_info!(
                            "[shader] id={} 请求 {} 改用同级 HLSL {}",
                            id,
                            file,
                            candidate
                        );
                    }
                    resolved = candidate;
                    source = Some(bytes);
                    break;
                }
                Err(error) => read_error = Some(error),
            }
        }
        let Some(source) = source else {
            let detail = read_error.unwrap_or_else(|| format!("no readable candidate for {file}"));
            crate::core_warn!("[shader] 读取失败 id={} file={}: {}", id, resolved, detail);
            return;
        };
        match self.gpu.register_hlsl_shader(id, &source) {
            Ok(_) => {
                crate::core_info!("[shader] 已加载 id={} file={}", id, resolved);
            }
            Err(error) => {
                crate::core_error!("[shader] 编译失败 id={} file={}: {}", id, resolved, error);
            }
        }
    }

    /// Candidate archive paths for a runtime shader request, most preferred
    /// first. Native GLSL variants shipped for the mobile GL backends map to
    /// the equivalent Artemis HLSL program of the same name when present.
    fn shader_source_candidates(file: &str) -> Vec<String> {
        let mut candidates = Vec::new();
        let normalized = file.replace('\\', "/");
        let lower = normalized.to_ascii_lowercase();
        if let Some(stem_lower) = lower.strip_suffix(".glsl") {
            let stem = &normalized[..stem_lower.len()];
            for variant in ["/mb/", "/sw/", "/gles/", "/es/"] {
                if let Some(index) = stem_lower.rfind(variant) {
                    let head = &stem[..index];
                    let name = &stem[index + variant.len()..];
                    candidates.push(format!("{head}/pc/{name}.hlsl"));
                }
            }
        }
        candidates.push(file.to_owned());
        candidates
    }
'''

if old not in text:
    raise SystemExit("[artemis] shader fallback patch: load_shader block not found")
path.write_text(text.replace(old, new, 1), encoding="utf-8")
print("[artemis] shader fallback patch applied")
PY

# ── art3m1s P0 performance / memory patches (idempotent, marker-guarded) ──────
# 1. `pcm-budget-bytes` (crates/shinki-emu-art3m1s-core/src/audio/mixer.rs):
#    a decoded kira stereo `Frame` is two f32 (8 B), but upstream compared a
#    *decoded frame count* against a *byte* constant, so the mixer kept up to 8x
#    its declared budget (~268 MB) resident; hitting the 64-voice table returned
#    an error that killed the whole session. Now: byte-accurate budget, oldest
#    voice retired instead of failing, and a new line's voice replaces the
#    previous voice on the voice bus so rapid clicking cannot stack decoded
#    tracks. Over-budget/undecodable tracks fall back to silence, never a fatal.
# 2. `lyedit-prune` (src/compositor/lyedit.rs):
#    `LayerEditQueue::states` kept a full-size RGBA CPU copy (3.6-8.3 MB) per
#    edited layer until `Compositor::reset`; prune entries whose layer is gone
#    or re-pointed (rendering already ignored them).
# 3. `atlas-recycle` (src/text/glyph.rs):
#    the runtime renderer used `with_atlas_density(usize::MAX, 1)`; bound it to
#    12 pages (~9 MB each) by recycling the least recently used page that no
#    live message layer references, and only grow past the soft limit when every
#    page is live (glyphs are never dropped / never left pointing at a recycled
#    page).
# 4. `readback-staging` (crates/art3m1s-render/src/backend/metal/mod.rs):
#    reuse one grow-only shared staging buffer in `readback()` instead of
#    allocating a fresh multi-megabyte buffer for every rendered frame.
python3 - "${SRC_DIR}" << 'PY'
import pathlib
import sys

root = pathlib.Path(sys.argv[1])


def patch(rel, marker, edits):
    """Apply ordered (old, new) replacements to `rel`; idempotent via `marker`."""
    path = root / rel
    if not path.exists():
        raise SystemExit(f"[artemis] patch {marker}: missing file {rel}")
    text = path.read_text(encoding="utf-8")
    if marker in text:
        print(f"[artemis] {marker}: already applied")
        return
    for index, (old, new) in enumerate(edits):
        if old not in text:
            snippet = old.strip().splitlines()[0][:80] if old.strip() else "<empty>"
            raise SystemExit(
                f"[artemis] patch {marker}: anchor #{index} not found in {rel}: {snippet!r}"
            )
        text = text.replace(old, new, 1)
    path.write_text(text, encoding="utf-8")
    print(f"[artemis] {marker}: applied -> {rel}")


# ── 1. audio mixer: byte-accurate PCM budget, graceful voice eviction ─────────
MIXER = "crates/shinki-emu-art3m1s-core/src/audio/mixer.rs"
patch(
    MIXER,
    "art3m1s: pcm-budget-bytes",
    [
        (
            '''fn fail() -> NativeError {
    error::invalid(
        "SHINKI_EMU_ARTEMIS_AUDIO_MIXER",
        "audio mixer capacity or data limit exceeded",
    )
}
''',
            '''fn fail() -> NativeError {
    error::invalid(
        "SHINKI_EMU_ARTEMIS_AUDIO_MIXER",
        "audio mixer capacity or data limit exceeded",
    )
}
// art3m1s: pcm-budget-bytes. One kira `Frame` is two `f32`, so a decoded track
// costs `frames * size_of::<Frame>()` bytes. The previous code subtracted a
// decoded *frame* count from a *byte* constant (`32 * 1024 * 1024`), which let
// the mixer keep roughly 8x its declared budget resident (up to ~268 MB).
const MAX_PCM_BYTES: usize = 160 * 1024 * 1024;
const MAX_PCM_VOICES: usize = 64;

/// Decoded frames that still fit into the resident PCM byte budget.
fn pcm_frame_budget(voices: &[Voice]) -> usize {
    let frame_bytes = std::mem::size_of::<Frame>().max(1);
    let used_bytes = voices
        .iter()
        .filter(|voice| voice.handle.state() != PlaybackState::Stopped)
        .map(|voice| voice.frames)
        .sum::<usize>()
        .saturating_mul(frame_bytes);
    MAX_PCM_BYTES.saturating_sub(used_bytes) / frame_bytes
}

/// Stop a voice immediately; dropping its handle releases the decoded PCM.
fn retire_voice(mut voice: Voice) {
    voice.handle.stop(tween(0));
}

/// Decode `source` within the remaining PCM budget. A track that cannot be fully
/// decoded (over budget, oversized, corrupt) degrades to the short silent
/// placeholder instead of failing the whole session — the same "missing audio
/// plays silence" rule the media layer already applies.
fn decode_or_silence(
    source: &dyn MediaSource,
    stop: &AtomicBool,
    budget: usize,
    label: &str,
) -> NativeResult<Option<StaticSoundData>> {
    match decode(source, stop, budget) {
        Ok(Some(data)) => Ok(Some(data)),
        Ok(None) => Ok(None),
        Err(_) => {
            tracing::warn!(
                event = "shinki.emu.artemis.audio_decode_skipped",
                audio = label,
                "audio track could not be decoded within budget, playing silence"
            );
            Ok(Some(silent_data()))
        }
    }
}
''',
        ),
        (
            '''                    let used = voices.iter().map(|v| v.frames).sum::<usize>();
                    if voices.len() >= 64 {
                        return Err(fail());
                    }
                    let silent = matches!(sources.base, BaseSource::Silent);
                    let mut data = match &sources.base {
                        BaseSource::Silent => silent_data(),
                        BaseSource::Media(source) => {
                            let Some(data) = decode(
                                source.as_ref(),
                                &state.cancelled,
                                (32 * 1024 * 1024usize).saturating_sub(used),
                            )?
                            else {
                                return Ok(());
                            };
                            data
                        }
                    };
                    let intro_frames = data.frames.len();
                    if let Some(source) = sources.loop_file {
                        let Some(loop_data) = decode(
                            source.as_ref(),
                            &state.cancelled,
                            (32 * 1024 * 1024usize).saturating_sub(used + intro_frames),
                        )?
                        else {
                            return Ok(());
                        };
''',
            '''                    // art3m1s: pcm-budget-bytes. Retire the oldest voice instead of
                    // erroring out (which used to tear down the whole session), and let
                    // a new line's voice replace the previous voice on the voice bus so
                    // rapid clicking cannot stack several decoded tracks.
                    if voices.len() >= MAX_PCM_VOICES {
                        retire_voice(voices.remove(0));
                    }
                    if channel == Channel::Voice {
                        for voice in voices.iter_mut() {
                            if voice.channel == Channel::Voice && voice.id != id {
                                voice.handle.stop(tween(0));
                                voice.notify = false;
                            }
                        }
                    }
                    let silent = matches!(sources.base, BaseSource::Silent);
                    let label = id.clone().unwrap_or_default();
                    let mut data = match &sources.base {
                        BaseSource::Silent => silent_data(),
                        BaseSource::Media(source) => {
                            let budget = pcm_frame_budget(&voices);
                            let Some(data) =
                                decode_or_silence(source.as_ref(), &state.cancelled, budget, &label)?
                            else {
                                return Ok(());
                            };
                            data
                        }
                    };
                    let intro_frames = data.frames.len();
                    if let Some(source) = sources.loop_file {
                        let budget = pcm_frame_budget(&voices).saturating_sub(intro_frames);
                        let Some(loop_data) =
                            decode_or_silence(source.as_ref(), &state.cancelled, budget, &label)?
                        else {
                            return Ok(());
                        };
''',
        ),
    ],
)


# ── 2. [lyedit]: prune stale per-layer pixel copies ──────────────────────────
patch(
    "src/compositor/lyedit.rs",
    "art3m1s: lyedit-prune",
    [
        (
            '''pub(crate) fn process_pending(
    scene: &Scene,
    queue: &mut LayerEditQueue,
    provider: &mut dyn TextureProvider,
) {
    if queue.pending.is_empty() {
        return;
    }
''',
            '''pub(crate) fn process_pending(
    scene: &Scene,
    queue: &mut LayerEditQueue,
    provider: &mut dyn TextureProvider,
) {
    // art3m1s: lyedit-prune. `valid_overrides` already ignores edits whose layer is
    // gone or re-pointed, but their `EditedLayer::pixels` CPU copy (one full RGBA
    // image, 3.6-8.3 MB each) stayed in `states` until `Compositor::reset`. Drop
    // them here so a long session stops accumulating layer-sized buffers.
    queue.states.retain(|id, state| {
        scene
            .get(id)
            .and_then(|layer| layer.file.as_deref())
            .is_some_and(|file| file == state.base_file)
    });
    if queue.pending.is_empty() {
        return;
    }
''',
        ),
    ],
)


# ── 3. glyph atlas: bounded pages with safe recycling ────────────────────────
patch(
    "src/text/glyph.rs",
    "art3m1s: atlas-recycle",
    [
        (
            "const ATLAS_SZ: u32 = 1024;\n",
            '''const ATLAS_SZ: u32 = 1024;
/// art3m1s: atlas-recycle. Runtime (non-host) page budget. One page costs 4 MiB
/// of CPU pixels + 4 MiB of GPU texture + 1 MiB of alpha pixels, and the runtime
/// renderer used to allow unlimited pages (`with_atlas_density(usize::MAX, 1)`).
const RUNTIME_ATLAS_LIMIT: usize = 12;
''',
        ),
        (
            '''struct Atlas {
    name: String,
    rows: Vec<(u32, u32)>,
    cur: Vec<u32>,
    px: Vec<u8>,
    dirty: bool,
}
impl Atlas {
    fn new(index: usize) -> Self {
        Self {
            name: if index == 0 {
                ATLAS_NAME.to_string()
            } else {
                format!("{ATLAS_NAME}/{index}")
            },
            rows: vec![],
            cur: vec![],
            px: vec![0; (ATLAS_SZ * ATLAS_SZ * 4) as usize],
            dirty: false,
        }
    }
''',
            '''struct Atlas {
    name: String,
    rows: Vec<(u32, u32)>,
    cur: Vec<u32>,
    px: Vec<u8>,
    dirty: bool,
    /// art3m1s: atlas-recycle. Monotonic allocation stamp for LRU page reuse.
    last_use: u64,
}
impl Atlas {
    fn new(index: usize) -> Self {
        Self {
            name: if index == 0 {
                ATLAS_NAME.to_string()
            } else {
                format!("{ATLAS_NAME}/{index}")
            },
            rows: vec![],
            cur: vec![],
            px: vec![0; (ATLAS_SZ * ATLAS_SZ * 4) as usize],
            dirty: false,
            last_use: 0,
        }
    }
    /// art3m1s: atlas-recycle. Drop every glyph slot so the page can host new
    /// glyphs; `dirty` makes the next flush re-upload the cleared page.
    fn recycle(&mut self) {
        self.rows.clear();
        self.cur.clear();
        self.px.fill(0);
        self.dirty = true;
    }
''',
        ),
        (
            '''    atlases: Vec<Atlas>,
    atlas_limit: usize,
''',
            '''    atlases: Vec<Atlas>,
    atlas_limit: usize,
    atlas_clock: u64,
    atlas_recycles: u64,
''',
        ),
        (
            '''    pub fn new() -> Self {
        Self::with_atlas_density(usize::MAX, 1)
    }
''',
            '''    pub fn new() -> Self {
        Self::with_atlas_density(RUNTIME_ATLAS_LIMIT, 1)
    }
''',
        ),
        (
            '''            atlases: vec![Atlas::new(0)],
            atlas_limit,
''',
            '''            atlases: vec![Atlas::new(0)],
            atlas_limit,
            atlas_clock: 0,
            atlas_recycles: 0,
''',
        ),
        (
            '''    fn alloc_atlas_region(&mut self, w: u32, h: u32) -> Option<(usize, u32, u32)> {
        for (index, atlas) in self.atlases.iter_mut().enumerate() {
            if let Some((x, y)) = atlas.alloc(w, h) {
                return Some((index, x, y));
            }
        }
        let index = self.atlases.len();
        if index >= self.atlas_limit {
            return None;
        }
        let mut atlas = Atlas::new(index);
        let (x, y) = atlas
            .alloc(w, h)
            .expect("单个字形尺寸已在分配 atlas 前校验");
        self.atlases.push(atlas);
        crate::core_info!("[text] 字形 atlas 已扩展至 {} 页", self.atlases.len());
        Some((index, x, y))
    }
''',
            '''    fn alloc_atlas_region(&mut self, w: u32, h: u32) -> Option<(usize, u32, u32)> {
        // art3m1s: atlas-recycle. Bound the page count by recycling a page that no
        // live message layer points at; grow past the soft limit (instead of
        // dropping glyphs, which is what `atlas_limit == usize::MAX` did not do but
        // a hard cap would) only when every page is still on screen.
        self.atlas_clock = self.atlas_clock.wrapping_add(1);
        let stamp = self.atlas_clock;
        let mut reused = None;
        for (index, atlas) in self.atlases.iter_mut().enumerate() {
            if let Some((x, y)) = atlas.alloc(w, h) {
                atlas.last_use = stamp;
                reused = Some((index, x, y));
                break;
            }
        }
        if let Some(found) = reused {
            return Some(found);
        }
        let index = self.atlases.len();
        if index >= self.atlas_limit {
            let live = self.live_atlas_pages();
            let victim = self
                .atlases
                .iter()
                .enumerate()
                .filter(|(i, _)| *i > 0 && !live.get(*i).copied().unwrap_or(false))
                .min_by_key(|(_, atlas)| atlas.last_use)
                .map(|(i, _)| i);
            if let Some(victim) = victim {
                self.atlases[victim].recycle();
                self.atlases[victim].last_use = stamp;
                self.cache.retain(|_, entry| entry.0 != victim);
                self.atlas_recycles = self.atlas_recycles.wrapping_add(1);
                if self.atlas_recycles <= 4 || self.atlas_recycles % 256 == 0 {
                    crate::core_info!(
                        "[text] 字形 atlas 回收第 {} 页（累计 {} 次，共 {} 页）",
                        victim,
                        self.atlas_recycles,
                        self.atlases.len()
                    );
                }
                let (x, y) = self.atlases[victim]
                    .alloc(w, h)
                    .expect("单个字形尺寸已在分配 atlas 前校验");
                return Some((victim, x, y));
            }
            crate::core_info!(
                "[text] 字形 atlas {} 页均在用，临时再扩一页",
                self.atlases.len()
            );
        }
        let mut atlas = Atlas::new(index);
        atlas.last_use = stamp;
        let (x, y) = atlas
            .alloc(w, h)
            .expect("单个字形尺寸已在分配 atlas 前校验");
        self.atlases.push(atlas);
        crate::core_info!("[text] 字形 atlas 已扩展至 {} 页", self.atlases.len());
        Some((index, x, y))
    }

    /// art3m1s: atlas-recycle. Which atlas pages are still referenced by live text.
    fn live_atlas_pages(&self) -> Vec<bool> {
        let mut live = vec![false; self.atlases.len()];
        for layer in self.state.layers.values() {
            for glyph in &layer.text_buffer {
                Self::mark_live_page(&mut live, glyph);
            }
            for ruby in &layer.rubies {
                for glyph in &ruby.glyphs {
                    Self::mark_live_page(&mut live, glyph);
                }
            }
        }
        if let Some((page, _, _)) = self.white_patch
            && let Some(slot) = live.get_mut(page)
        {
            *slot = true;
        }
        live
    }

    fn mark_live_page(live: &mut [bool], glyph: &GlyphInfo) {
        if let Some(slot) = live.get_mut(glyph.texture_id.0 as usize) {
            *slot = true;
        }
    }
''',
        ),
    ],
)


# ── 4. Metal readback: reuse one persistent staging buffer ───────────────────
METAL = "crates/art3m1s-render/src/backend/metal/mod.rs"
patch(
    METAL,
    "art3m1s: readback-staging",
    [
        (
            '''    yuv_uploads: HashMap<String, MetalYuvUpload>,
    video_leases: HashMap<u64, TextureId>,
''',
            '''    yuv_uploads: HashMap<String, MetalYuvUpload>,
    video_leases: HashMap<u64, TextureId>,
    /// art3m1s: readback-staging. Reused shared staging buffer for `readback()`;
    /// the old code allocated a fresh multi-megabyte buffer (a synchronous XPC
    /// allocation inside the iOS Simulator) for every rendered frame.
    readback_staging: Option<Buffer>,
    readback_staging_len: usize,
''',
        ),
        (
            '''            yuv_uploads: HashMap::new(),
            video_leases: HashMap::new(),
''',
            '''            yuv_uploads: HashMap::new(),
            video_leases: HashMap::new(),
            readback_staging: None,
            readback_staging_len: 0,
''',
        ),
        (
            '''        let staging = self
            .device
            .newBufferWithLength_options(expected, MTLResourceOptions::StorageModeShared)
            .ok_or_else(|| "failed to create Metal readback buffer".to_string())?;
        let command_buffer = self
''',
            '''        // art3m1s: readback-staging. Grow-only reuse of a single shared staging
        // buffer instead of allocating one per rendered frame.
        if self.readback_staging_len < expected || self.readback_staging.is_none() {
            let fresh = self
                .device
                .newBufferWithLength_options(expected, MTLResourceOptions::StorageModeShared)
                .ok_or_else(|| "failed to create Metal readback buffer".to_string())?;
            self.readback_staging = Some(fresh);
            self.readback_staging_len = expected;
        }
        let staging = self
            .readback_staging
            .as_ref()
            .ok_or_else(|| "Metal readback buffer unavailable".to_string())?
            .clone();
        let command_buffer = self
''',
        ),
    ],
)
PY

# Locate prebuilt static FFmpeg libraries from Shinki vcpkg cache
VCPKG_BASE="${SHINKI_EMU_WORK_ROOT:-${HOME}/.cache/shinki-krkr2-work}/vcpkg-installs"
FFMPEG_PREFIX="${FFMPEG_DIR:-}"
if [[ -z "${FFMPEG_PREFIX}" ]]; then
  FFMPEG_PREFIX="$(find "${VCPKG_BASE}" -maxdepth 3 -type d -path "*/${VCPKG_TRIPLET}-*/installed/${VCPKG_TRIPLET}" | head -n 1 || true)"
fi
if [[ -z "${FFMPEG_PREFIX}" || ! -d "${FFMPEG_PREFIX}/lib/pkgconfig" ]]; then
  echo "::error::[artemis] Prebuilt vcpkg FFmpeg prefix missing for ${VCPKG_TRIPLET} under ${VCPKG_BASE}" >&2
  exit 1
fi

export IPHONEOS_DEPLOYMENT_TARGET="17.0"
export PKG_CONFIG_ALLOW_CROSS=1
export PKG_CONFIG_PATH="${FFMPEG_PREFIX}/lib/pkgconfig"
export FFMPEG_DIR="${FFMPEG_PREFIX}"
CLANG_BIN="$(xcrun --sdk macosx --find clang)"
export LIBCLANG_PATH="${LIBCLANG_PATH:-$(dirname "$(dirname "${CLANG_BIN}")")/lib}"

RUST_TOOLCHAIN="${LILAS_RUST_TOOLCHAIN:-1.99.1}"
(
  cd "${SRC_DIR}"
  cargo "+${RUST_TOOLCHAIN}" build --release \
    --manifest-path crates/shinki-emu-art3m1s-core/Cargo.toml \
    --target "${TARGET}"
)

DYLIB_PATH="${CARGO_TARGET_DIR}/${TARGET}/release/libshinki_emu_art3m1s_core.dylib"
test -f "${DYLIB_PATH}"

FW_DIR="${VENDOR_FW_DIR}/artemis.framework"
rm -rf "${FW_DIR}"
mkdir -p "${FW_DIR}"
cp "${DYLIB_PATH}" "${FW_DIR}/artemis"
chmod 0755 "${FW_DIR}/artemis"
xcrun strip -x "${FW_DIR}/artemis" || true
xcrun install_name_tool -id "@rpath/artemis.framework/artemis" "${FW_DIR}/artemis"

cp "${SRC_DIR}/LICENSE" "${FW_DIR}/LICENSE-ARTEMIS"
cp "${SRC_DIR}/crates/shinki-emu-art3m1s-core/THIRD_PARTY_NOTICES.md" "${FW_DIR}/THIRD_PARTY_NOTICES.md"

cat > "${FW_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>artemis</string>
    <key>CFBundleIdentifier</key>
    <string>com.lilasgal.engine.artemis</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>artemis</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>0.4.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>MinimumOSVersion</key>
    <string>17.0</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>${SUPPORTED_PLATFORM}</string>
    </array>
</dict>
</plist>
EOF

plutil -lint "${FW_DIR}/Info.plist"
xcrun otool -D "${FW_DIR}/artemis" | grep -Fq "@rpath/artemis.framework/artemis"
xcrun nm -gUj "${FW_DIR}/artemis" | grep -Fqx "_shinki_emu_query"

ARCHIVE_PATH="${OUT_ENGINES_DIR}/${ASSET_NAME}"
rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
tar -C "${VENDOR_FW_DIR}" -czf "${ARCHIVE_PATH}" artemis.framework
shasum -a 256 "${ARCHIVE_PATH}" | tee "${ARCHIVE_PATH}.sha256"
ls -lh "${FW_DIR}/artemis" "${ARCHIVE_PATH}"
echo "[artemis] SUCCESS: ${ARCHIVE_PATH}"
