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
VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/Frameworks"

mkdir -p "${WORK_DIR}" "${OUT_ENGINES_DIR}" "${VENDOR_FW_DIR}"
export CARGO_TARGET_DIR="${WORK_DIR}/cargo-target"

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

rm -rf "${REPORT_DIR}" "${LOG_FILE}"
mkdir -p "${REPORT_DIR}"

echo "[${ENGINE_ID}] Building iOS arm64 cdylib via upstream .shinki/core-ci.py..."
(
  cd "${SRC_DIR}"
  python3 -B .shinki/core-ci.py \
    --target aarch64-apple-ios \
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
        <string>iPhoneOS</string>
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

ARCHIVE_PATH="${OUT_ENGINES_DIR}/${ASSET_NAME}"
rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
tar -C "${VENDOR_FW_DIR}" -czf "${ARCHIVE_PATH}" "${FW_NAME}.framework"
shasum -a 256 "${ARCHIVE_PATH}" | tee "${ARCHIVE_PATH}.sha256"
ls -lh "${ARCHIVE_PATH}"
echo "[${ENGINE_ID}] SUCCESS: ${ARCHIVE_PATH}"
