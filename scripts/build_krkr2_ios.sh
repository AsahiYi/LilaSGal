#!/usr/bin/env bash
set -euo pipefail

# Build compliant BSD/MIT KiriKiri2 (`krkr2.framework`) for iOS arm64 from pinned
# `engines/manifest.json` entry (Project-Shinkirou/krkr2, zero GPL, zero FMOD).
#
# Output:
#   - ios/Vendor/Frameworks/krkr2.framework/
#   - out/engines/krkr2-ios-arm64.tar.gz (+ .sha256)

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT_DIR}/engines/manifest.json"
WORK_DIR="${LILAS_ENGINE_WORK_DIR:-${ROOT_DIR}/build/engines/krkr2}"
SRC_DIR="${WORK_DIR}/src"
REPORT_DIR="${WORK_DIR}/report"
OUT_ENGINES_DIR="${ROOT_DIR}/out/engines"
VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/Frameworks"

mkdir -p "${WORK_DIR}" "${OUT_ENGINES_DIR}" "${VENDOR_FW_DIR}"

read -r REPO COMMIT ASSET_NAME < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
e = next(x for x in m["engines"] if x["id"] == "krkr")
print(e["repo"], e["commit"], e["asset_name"])
' "${MANIFEST}")

echo "[krkr2] Repo:   ${REPO}"
echo "[krkr2] Commit: ${COMMIT}"

if [[ ! -d "${SRC_DIR}/.git" ]]; then
  echo "[krkr2] Cloning upstream repository with submodules..."
  git clone --no-checkout "${REPO}" "${SRC_DIR}"
fi

(
  cd "${SRC_DIR}"
  git fetch --depth 1 origin "${COMMIT}" || git fetch origin "${COMMIT}"
  git checkout --force "${COMMIT}"
  git submodule sync --recursive
  git submodule update --init --recursive --depth 1 || git submodule update --init --recursive
)

echo "[krkr2] Patching shinki/static_link.rs to retain all built-in NCB plugins via -force_load on iOS..."
python3 - "${SRC_DIR}/shinki/static_link.rs" << 'PY'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
old = """    let mut inputs = if static_build {
        vec![LinkInput::Archive(0)]
    } else {
        vec![LinkInput::Whole(true), LinkInput::Archive(0), LinkInput::Whole(false)]
    };"""
new = """    // Retain all CMake-propagated NCB plugin registrars (motionplayer, layerExDraw,
    // KAGParserEx, ScriptsEx, TextRender, getSample, psbfile, psdfile, fstat, etc.)
    // on iOS static closure builds as well as Android dynamic builds.
    let mut inputs = vec![LinkInput::Whole(true), LinkInput::Archive(0), LinkInput::Whole(false)];"""
if old not in txt:
    raise SystemExit("Expected static_build inputs block not found in shinki/static_link.rs")
p.write_text(txt.replace(old, new, 1), encoding="utf-8")
print("[krkr2] Patched shinki/static_link.rs OK (Archive(0) force-loaded on iOS).")
PY

echo "[krkr2] Patching RenderManager_ogl.cpp to restore FBO/viewport after glReadPixels and invalidate readback PixelData on GPU writes..."
python3 - "${SRC_DIR}/cpp/core/visual/ogl/RenderManager_ogl.cpp" << 'PY'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")

patches = [
    (
        "GetPoint FBO restore",
        """        unsigned long clr = 0;
        TVPSetRenderTarget(texture);
        glViewport(0, 0, internalW, internalH);
        glPixelStorei(GL_PACK_ALIGNMENT, 4);
        glReadPixels(x * _scaleW, y * _scaleH, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE,
                     &clr);
        return clr;""",
        """        unsigned long clr = 0;
        const bool hadFBO = _CurrentFBOValid;
        const GLuint prevTarget = _CurrentRenderTarget;
        TVPSetRenderTarget(texture);
        glViewport(0, 0, internalW, internalH);
        glPixelStorei(GL_PACK_ALIGNMENT, 4);
        glReadPixels(x * _scaleW, y * _scaleH, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE,
                     &clr);
        if(hadFBO && prevTarget) {
            TVPSetRenderTarget(prevTarget);
        } else {
            _RestoreGLStatues();
        }
        return clr;""",
    ),
    (
        "AsTarget read-only PixelData invalidation",
        """    void AsTarget() override {
        SyncPixel();
        TVPSetRenderTarget(texture);
    }""",
        """    void AsTarget() override {
        SyncPixel();
        if(PixelData) {
            delete[] PixelData;
            PixelData = nullptr;
            PixelDataCounter = 0;
        }
        TVPSetRenderTarget(texture);
    }""",
    ),
    (
        "RestoreNormalSize FBO restore",
        """        method->Apply();
        TVPSetRenderTarget(newtex);""",
        """        const bool hadFBO = _CurrentFBOValid;
        const GLuint prevTarget = _CurrentRenderTarget;
        const GLuint oldTex = texture;
        method->Apply();
        TVPSetRenderTarget(newtex);""",
    ),
    (
        "RestoreNormalSize FBO restore epilogue",
        """        _totalVMemSize += internalW * internalH * getPixelSize();
        _scaleW = _scaleH = 1;
        return true;""",
        """        _totalVMemSize += internalW * internalH * getPixelSize();
        _scaleW = _scaleH = 1;
        if(hadFBO && prevTarget && prevTarget != oldTex) {
            TVPSetRenderTarget(prevTarget);
        } else if(!hadFBO) {
            _RestoreGLStatues();
        }
        return true;""",
    ),
    (
        "GetScanLineForRead FBO & viewport restore",
        """            TVPSetRenderTarget(texture);
            glViewport(0, 0, internalW, internalH);
            glPixelStorei(GL_PACK_ALIGNMENT,
                          4); // always dword aligned
            glReadPixels(0, 0, internalW, internalH, GL_RGBA, GL_UNSIGNED_BYTE,
                         PixelData);
        }""",
        """            const bool hadFBO = _CurrentFBOValid;
            const GLuint prevTarget = _CurrentRenderTarget;
            TVPSetRenderTarget(texture);
            glViewport(0, 0, internalW, internalH);
            glPixelStorei(GL_PACK_ALIGNMENT,
                          4); // always dword aligned
            glReadPixels(0, 0, internalW, internalH, GL_RGBA, GL_UNSIGNED_BYTE,
                         PixelData);
            if(hadFBO && prevTarget) {
                TVPSetRenderTarget(prevTarget);
            } else {
                _RestoreGLStatues();
            }
        }""",
    ),
]

for label, old, new in patches:
    count = txt.count(old)
    if count != 1:
        raise SystemExit(f"Expected exactly 1 match for {label}, found {count}")
    txt = txt.replace(old, new, 1)
    print(f"[krkr2] Patched RenderManager_ogl.cpp: {label}")

p.write_text(txt, encoding="utf-8")
PY

echo "[krkr2] Patching RenderUtils.h so _postUpdate has external linkage across translation units..."
python3 - "${SRC_DIR}/cpp/core/environ/RenderUtils.h" << 'PY'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
old = "static inline void (*_postUpdate)() = nullptr;"
new = "inline void (*_postUpdate)() = nullptr;"
if txt.count(old) != 1:
    raise SystemExit(f"Expected 1 match for _postUpdate in RenderUtils.h, found {txt.count(old)}")
p.write_text(txt.replace(old, new, 1), encoding="utf-8")
print("[krkr2] Patched RenderUtils.h OK (_postUpdate now shared across RenderManager_ogl.cpp and MainScene.cpp).")
PY

echo "[krkr2] Patching vcpkg cocos2dx port so Director::~Director() does not call exit(0) on embedded iOS..."
python3 - "${SRC_DIR}/vcpkg/ports/cocos2dx" << 'PY'
import pathlib, sys

port_dir = pathlib.Path(sys.argv[1])
patch_file = port_dir / "patch" / "fix-ios-embedded-no-exit.patch"
patch_content = """diff --git a/cocos/base/CCDirector.cpp b/cocos/base/CCDirector.cpp
--- a/cocos/base/CCDirector.cpp
+++ b/cocos/base/CCDirector.cpp
@@ -197,9 +197,6 @@ Director::~Director()
     ScriptEngineManager::destroyInstance();
 #endif
 
-#if (CC_TARGET_PLATFORM == CC_PLATFORM_IOS)
-    exit(0);
-#endif
 }
 
 void Director::setDefaultValues(void)
"""
patch_file.write_text(patch_content, encoding="utf-8", newline="\n")

portfile = port_dir / "portfile.cmake"
txt = portfile.read_text(encoding="utf-8")
marker = "        patch/remove-oppo-game-tuning.patch"
replacement = marker + "\n        patch/fix-ios-embedded-no-exit.patch"
if "fix-ios-embedded-no-exit.patch" not in txt:
    if txt.count(marker) != 1:
        raise SystemExit(f"Expected 1 match for remove-oppo-game-tuning.patch in portfile.cmake, found {txt.count(marker)}")
    portfile.write_text(txt.replace(marker, replacement, 1), encoding="utf-8")
print("[krkr2] Patched vcpkg/ports/cocos2dx OK (embedded iOS Director::~Director() no longer calls exit(0)).")
PY

if command -v ccache >/dev/null 2>&1; then
  echo "[krkr2] Enabling ccache compiler launchers in shinki/build.rs..."
  python3 - "${SRC_DIR}/shinki/build.rs" << 'PY'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
anchor = '        ("KRKR2_SHINKI_EMU".into(), "ON".into()),'
addition = anchor + """
        ("CMAKE_C_COMPILER_LAUNCHER".into(), "ccache".into()),
        ("CMAKE_CXX_COMPILER_LAUNCHER".into(), "ccache".into()),
        ("CMAKE_OBJC_COMPILER_LAUNCHER".into(), "ccache".into()),
        ("CMAKE_OBJCXX_COMPILER_LAUNCHER".into(), "ccache".into()),"""
if "CMAKE_CXX_COMPILER_LAUNCHER" not in txt:
    if txt.count(anchor) != 1:
        raise SystemExit(f"Expected 1 match for KRKR2_SHINKI_EMU in shinki/build.rs, found {txt.count(anchor)}")
    p.write_text(txt.replace(anchor, addition, 1), encoding="utf-8")
print("[krkr2] Enabled ccache in shinki/build.rs OK.")
PY
fi

echo "[krkr2] Running upstream verified iOS arm64 build (.shinki/core-ci.py)..."
rm -rf "${REPORT_DIR}"
mkdir -p "${REPORT_DIR}"

(
  cd "${SRC_DIR}"
  python3 -B .shinki/core-ci.py \
    --target aarch64-apple-ios \
    --mode signed-input \
    --out "${REPORT_DIR}"
)

DYLIB_PATH="$(python3 -c '
import json, pathlib, sys
jsonl = pathlib.Path(sys.argv[1]) / "cargo.jsonl"
dylibs = []
for line in jsonl.read_text(encoding="utf-8").splitlines():
    msg = json.loads(line)
    if msg.get("reason") == "compiler-artifact" and "cdylib" in msg.get("target", {}).get("crate_types", []):
        dylibs.extend(p for p in msg.get("filenames", []) if p.endswith(".dylib"))
if len(dylibs) != 1:
    raise SystemExit(f"Expected 1 cdylib, got: {dylibs}")
print(dylibs[0])
' "${REPORT_DIR}")"

echo "[krkr2] Built dylib: ${DYLIB_PATH}"
xcrun otool -D "${DYLIB_PATH}"

FW_DIR="${VENDOR_FW_DIR}/krkr2.framework"
rm -rf "${FW_DIR}"
mkdir -p "${FW_DIR}/cores/krkr2/Resources"

cp "${DYLIB_PATH}" "${FW_DIR}/krkr2"
chmod 0755 "${FW_DIR}/krkr2"

# NativeOwner.cpp (SHINKI_EMU_STATIC_CORE && __APPLE__) resolves:
#   module_path.parent_path() / "cores/krkr2/Resources"
if [[ ! -d "${SRC_DIR}/ui/cocos-studio" ]]; then
  echo "Expected ui/cocos-studio resources missing in ${SRC_DIR}" >&2
  exit 1
fi
cp -R "${SRC_DIR}/ui/cocos-studio/." "${FW_DIR}/cores/krkr2/Resources/"

# Preserve upstream license notices inside the framework bundle
cp "${SRC_DIR}/LICENSE" "${FW_DIR}/LICENSE-KRKR2"
if [[ -f "${SRC_DIR}/MODIFICATIONS.md" ]]; then
  cp "${SRC_DIR}/MODIFICATIONS.md" "${FW_DIR}/MODIFICATIONS.md"
fi

cat > "${FW_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>krkr2</string>
    <key>CFBundleIdentifier</key>
    <string>com.lilasgal.engine.krkr2</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>krkr2</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>1.5.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>MinimumOSVersion</key>
    <string>16.0</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>iPhoneOS</string>
    </array>
</dict>
</plist>
EOF

echo "[krkr2] Verifying packaged framework..."
xcrun otool -D "${FW_DIR}/krkr2"
NM_OUT="$(xcrun nm -gUj "${FW_DIR}/krkr2")"
grep -Fqx "_shinki_emu_query" <<< "${NM_OUT}"
test -d "${FW_DIR}/cores/krkr2/Resources"
plutil -lint "${FW_DIR}/Info.plist"

echo "[krkr2] Verifying built-in NCB plugins survived iOS linking (UTF-8 / UTF-16LE)..."
python3 - "${FW_DIR}/krkr2" << 'PY'
import pathlib, sys

raw = pathlib.Path(sys.argv[1]).read_bytes()
required = [
    "motionplayer.dll",
    "emoteplayer.dll",
    "layerExDraw.dll",
    "KAGParserEx.dll",
    "ScriptsEx.dll",
    "TextRender.dll",
    "getSample.dll",
    "psbfile.dll",
    "fstat.dll",
]
missing = []
for name in required:
    found_u8 = name.encode("utf-8") in raw
    found_u16 = name.encode("utf-16le") in raw
    if found_u8 or found_u16:
        print(f"  [OK] Plugin present in krkr2.framework: {name} (utf8={found_u8}, utf16le={found_u16})")
    else:
        print(f"::error::Built krkr2.framework is missing built-in plugin {name} (dead-stripped!)", file=sys.stderr)
        missing.append(name)
if missing:
    raise SystemExit(f"Missing built-in krkr2 plugins: {missing}")
PY

ARCHIVE_PATH="${OUT_ENGINES_DIR}/${ASSET_NAME}"
rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
tar -C "${VENDOR_FW_DIR}" -czf "${ARCHIVE_PATH}" krkr2.framework
shasum -a 256 "${ARCHIVE_PATH}" | tee "${ARCHIVE_PATH}.sha256"
ls -lh "${ARCHIVE_PATH}"
echo "[krkr2] SUCCESS: ${ARCHIVE_PATH}"
