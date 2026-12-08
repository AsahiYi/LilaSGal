#!/usr/bin/env bash
set -euo pipefail

# Build a compliant Rust Shinki ABI v3 engine into an isolated embedded iOS arm64
# `.framework` from the pinned entry in `engines/manifest.json`.
#
# Usage:
#   ./scripts/build_shinki_rust_engine_ios.sh siglus
#   ./scripts/build_shinki_rust_engine_ios.sh ethornell
#   ./scripts/build_shinki_rust_engine_ios.sh fvp
#   ./scripts/build_shinki_rust_engine_ios.sh softpal

ENGINE_ID="${1:-}"
# [DSH-PATCH-E3 20261209] explicit target: device (default) or simulator x86_64
TARGET="${LILAS_ENGINE_TARGET:-aarch64-apple-ios}"
case "${TARGET}" in
  aarch64-apple-ios) TARGET_KIND="device" ;;
  x86_64-apple-ios)  TARGET_KIND="simulator" ;;
  *) echo "unsupported LILAS_ENGINE_TARGET=${TARGET}" >&2; exit 1 ;;
esac
if [[ -z "${ENGINE_ID}" ]]; then
  echo "Usage: $0 <siglus|ethornell|fvp|softpal>" >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT_DIR}/engines/manifest.json"
WORK_DIR="${LILAS_ENGINE_WORK_DIR:-${ROOT_DIR}/build/engines/${ENGINE_ID}}"
SRC_DIR="${WORK_DIR}/src"
REPORT_DIR="${WORK_DIR}/report"
LOG_FILE="${WORK_DIR}/build.log"
OUT_ENGINES_DIR="${ROOT_DIR}/out/engines"
if [[ "${TARGET_KIND}" == "simulator" ]]; then
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/SimFrameworks"
else
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/Frameworks"
fi
if [[ "${TARGET_KIND}" == "simulator" ]]; then
  PLATFORM_NAME="iPhoneSimulator"
else
  PLATFORM_NAME="iPhoneOS"
fi

mkdir -p "${WORK_DIR}" "${OUT_ENGINES_DIR}" "${VENDOR_FW_DIR}"
export CARGO_TARGET_DIR="${WORK_DIR}/cargo-target"

# [DSH-PATCH-E4 20261209] ethornell 的依赖链里有 ruffle_core，其 build.rs 需要 javac
# 生成 playerglobal；VM 上只有 /usr/bin/java 存根，这里接本地 Temurin JDK。
if [[ -d "$HOME/tools/jdk/Contents/Home" ]]; then
  export JAVA_HOME="$HOME/tools/jdk/Contents/Home"
  export PATH="$JAVA_HOME/bin:$PATH"
  echo "[${ENGINE_ID}] JAVA_HOME=${JAVA_HOME}"
fi


emit_failure_diagnostics() {
  local rc=$?
  echo "[${ENGINE_ID}] Failed with exit code ${rc}. Emitting diagnostics:" >&2
  if [[ -f "${LOG_FILE}" ]]; then
    local err_lines
    err_lines="$(grep -E "(error(\[E[0-9]+\])?:|RuntimeError|Traceback|panicked at|FAILED|fatal:|Expected )" "${LOG_FILE}" | tail -n 25 || true)"
    if [[ -n "${err_lines}" ]]; then
      while IFS= read -r line; do
        echo "::error::[${ENGINE_ID}] ${line}"
      done <<< "${err_lines}"
    else
      tail -n 25 "${LOG_FILE}" | while IFS= read -r line; do
        echo "::error::[${ENGINE_ID}] ${line}"
      done
    fi
  fi
  exit "${rc}"
}
trap emit_failure_diagnostics ERR

read -r REPO COMMIT FW_NAME ASSET_NAME < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
e = next(x for x in m["engines"] if x["id"] == sys.argv[2])
print(e["repo"], e["commit"], e["framework_name"], e["asset_name"])
' "${MANIFEST}" "${ENGINE_ID}")

echo "[${ENGINE_ID}] Repo:      ${REPO}"
echo "[${ENGINE_ID}] Commit:    ${COMMIT}"
echo "[${ENGINE_ID}] Framework: ${FW_NAME}.framework"

if [[ ! -d "${SRC_DIR}/.git" ]]; then
  git clone --no-checkout "${REPO}" "${SRC_DIR}"
fi

(
  cd "${SRC_DIR}"
  git fetch --depth 1 origin "${COMMIT}" || git fetch origin "${COMMIT}"
  git checkout --force "${COMMIT}"
  if [[ -f ".gitmodules" ]]; then
    git submodule sync --recursive
    git submodule update --init --recursive --depth 1 || git submodule update --init --recursive
  fi
)

# [DSH-PATCH-E1 20261208] macOS 自带 python3 只有 3.9，部分引擎仓库的 .shinki/core-ci.py
# 用了 3.10 的 match/case → SyntaxError。这里在 checkout 之后把它降级成 if/elif（语义等价）。
if [[ -f "${SRC_DIR}/.shinki/core-ci.py" ]]; then
# [DSH-PATCH-E2 20261209] x86_64 macOS 交叉编 iOS：core-ci.py 只允许 cross macOS，
# 这里把 iOS 目标也纳入 cross 白名单（同一台 Intel Mac 上编 aarch64-apple-ios 已验证可行）。
if [[ -f "${SRC_DIR}/.shinki/core-ci.py" ]]; then
python3 - "${SRC_DIR}/.shinki/core-ci.py" <<'PY_E2'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = '    cross_macos = host == "x86_64-apple-darwin" and target == "aarch64-apple-darwin"'
new = ('    # [DSH-PATCH-E2] also allow iOS targets when the host is an Intel Mac\n'
       '    cross_macos = host == "x86_64-apple-darwin" and target in (\n'
       '        "aarch64-apple-darwin", "aarch64-apple-ios", "x86_64-apple-ios")')
if t.count(old) != 1:
    print("[engine] core-ci.py cross guard not found; skipping E2")
    raise SystemExit(0)
p.write_text(t.replace(old, new, 1), encoding="utf-8")
print("[engine] core-ci.py cross-build guard relaxed for iOS (DSH-PATCH-E2)")
PY_E2
fi

python3 - "${SRC_DIR}/.shinki/core-ci.py" <<'PY_E1'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if 'match message.get("reason")' not in t:
    print("[engine] core-ci.py already py3.9-compatible")
    raise SystemExit(0)
old = '''            match message.get("reason"):
                case "build-script-executed":
                    reports[message["package_id"]] = Path(message["out_dir"]) / "core-build.json"
                case "compiler-artifact" if "cdylib" in message["target"]["crate_types"]:
                    if Path(message["manifest_path"]).resolve() == ROOT / MANIFEST:
                        images = [Path(name) for name in message["filenames"] if Path(name).suffix == extension]
                        if library is not None or len(images) != 1 or not images[0].is_file():
                            raise RuntimeError("Expected exactly one adapter cdylib in the Cargo report")
                        library = message["package_id"], images[0]
                case "build-finished":
                    finished = message["success"]
'''
new = '''            reason = message.get("reason")
            if reason == "build-script-executed":
                reports[message["package_id"]] = Path(message["out_dir"]) / "core-build.json"
            elif reason == "compiler-artifact" and "cdylib" in message["target"]["crate_types"]:
                if Path(message["manifest_path"]).resolve() == ROOT / MANIFEST:
                    images = [Path(name) for name in message["filenames"] if Path(name).suffix == extension]
                    if library is not None or len(images) != 1 or not images[0].is_file():
                        raise RuntimeError("Expected exactly one adapter cdylib in the Cargo report")
                    library = message["package_id"], images[0]
            elif reason == "build-finished":
                finished = message["success"]
'''
if t.count(old) != 1:
    raise SystemExit("core-ci.py match block not found exactly once")
p.write_text(t.replace(old, new, 1), encoding="utf-8")
print("[engine] core-ci.py downgraded to py3.9 syntax (match -> if/elif)")
PY_E1
fi

rm -rf "${REPORT_DIR}" "${LOG_FILE}"
mkdir -p "${REPORT_DIR}"

echo "[${ENGINE_ID}] Building iOS arm64 cdylib via upstream .shinki/core-ci.py..."
(
  cd "${SRC_DIR}"
  python3 -B .shinki/core-ci.py \
    --target "${TARGET}" \
    --mode signed-input \
    --out "${REPORT_DIR}"
) 2>&1 | tee "${LOG_FILE}"

DYLIB_PATH="$(python3 -c '
import json, pathlib, sys
jsonl = pathlib.Path(sys.argv[1]) / "cargo.jsonl"
preferred = []
fallback = []
for line in jsonl.read_text(encoding="utf-8").splitlines():
    msg = json.loads(line)
    if msg.get("reason") == "compiler-artifact" and "cdylib" in msg.get("target", {}).get("crate_types", []):
        name = msg.get("target", {}).get("name", "")
        imgs = [p for p in msg.get("filenames", []) if p.endswith(".dylib")]
        if name.startswith("shinki_emu_") or name.startswith("shinki-emu-"):
            preferred.extend(imgs)
        else:
            fallback.extend(imgs)
cands = preferred or fallback
if not cands:
    raise SystemExit("No adapter cdylib found in cargo.jsonl")
print(cands[-1])
' "${REPORT_DIR}")"

echo "[${ENGINE_ID}] Built dylib: ${DYLIB_PATH}"

FW_DIR="${VENDOR_FW_DIR}/${FW_NAME}.framework"
rm -rf "${FW_DIR}"
mkdir -p "${FW_DIR}"

cp "${DYLIB_PATH}" "${FW_DIR}/${FW_NAME}"
chmod 0755 "${FW_DIR}/${FW_NAME}"

# Ensure Mach-O LC_ID_DYLIB matches @rpath/<fw>.framework/<fw> for iOS signing & dlopen
xcrun install_name_tool -id "@rpath/${FW_NAME}.framework/${FW_NAME}" "${FW_DIR}/${FW_NAME}"

# Preserve upstream license and attribution notices inside the framework bundle
for doc in LICENSE LICENSE-MPL-2.0 LICENSE-MIT LICENSE-APACHE MODIFICATIONS.md THIRD_PARTY_NOTICES.md; do
  if [[ -f "${SRC_DIR}/${doc}" ]]; then
    cp "${SRC_DIR}/${doc}" "${FW_DIR}/${doc}"
  fi
done

cat > "${FW_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${FW_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>com.lilasgal.engine.${FW_NAME//_/-}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${FW_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>MinimumOSVersion</key>
    <string>16.0</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>${PLATFORM_NAME}</string>
    </array>
</dict>
</plist>
EOF

echo "[${ENGINE_ID}] Verifying packaged framework (SIGPIPE-safe)..."
OTOOL_OUT="$(xcrun otool -D "${FW_DIR}/${FW_NAME}")"
echo "${OTOOL_OUT}"
grep -Fq "@rpath/${FW_NAME}.framework/${FW_NAME}" <<< "${OTOOL_OUT}"

NM_OUT="$(xcrun nm -gUj "${FW_DIR}/${FW_NAME}")"
grep -Fqx "_shinki_emu_query" <<< "${NM_OUT}"

plutil -lint "${FW_DIR}/Info.plist"

if [[ "${TARGET_KIND}" == "simulator" ]]; then
  ASSET_NAME="${FW_NAME}-ios-sim-x86_64.tar.gz"
fi
ARCHIVE_PATH="${OUT_ENGINES_DIR}/${ASSET_NAME}"
rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
tar -C "${VENDOR_FW_DIR}" -czf "${ARCHIVE_PATH}" "${FW_NAME}.framework"
shasum -a 256 "${ARCHIVE_PATH}" | tee "${ARCHIVE_PATH}.sha256"
ls -lh "${ARCHIVE_PATH}"
echo "[${ENGINE_ID}] SUCCESS: ${ARCHIVE_PATH}"
