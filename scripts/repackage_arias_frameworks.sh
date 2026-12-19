#!/usr/bin/env bash
set -euo pipefail

# Losslessly repackage AriaS dynamic engine frameworks from legacy names
# (krkr2, artemis, siglus_rs, ethornell_rs, rfvp, sena_rs, LilaCMVS, LilaONS, crysirror)
# into unified AriaS*.framework bundles, strip debug/local symbols safely (`strip -S -x`)
# while preserving exported ABI entrypoints (`_shinki_emu_query` / `_arias_engine_query`),
# and re-sign with ad-hoc signatures for iOS sideload / LiveContainer compatibility.
#
# Usage:
#   ./scripts/repackage_arias_frameworks.sh <src_dir> <dst_dir> [--no-strip]
#
# Source frameworks are NEVER modified in place.

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <src_dir> <dst_dir> [--no-strip]" >&2
  exit 1
fi

SRC_DIR="$1"
DST_DIR="$2"
DO_STRIP=1
if [[ "${3:-}" == "--no-strip" ]]; then
  DO_STRIP=0
fi

if [[ ! -d "${SRC_DIR}" ]]; then
  echo "Error: source framework directory not found: ${SRC_DIR}" >&2
  exit 1
fi

map_framework_name() {
  case "$1" in
    krkr2|AriaSKrKr)            echo "AriaSKrKr" ;;
    artemis|AriaSArtemis)       echo "AriaSArtemis" ;;
    siglus_rs|AriaSSiglus)      echo "AriaSSiglus" ;;
    ethornell_rs|AriaSEthornell) echo "AriaSEthornell" ;;
    rfvp|AriaSFVP)              echo "AriaSFVP" ;;
    sena_rs|AriaSSoftPAL)       echo "AriaSSoftPAL" ;;
    LilaCMVS|AriaSCMVS)         echo "AriaSCMVS" ;;
    LilaONS|AriaSONS)           echo "AriaSONS" ;;
    crysirror|AriaSUnified)     echo "AriaSUnified" ;;
    leaf|AriaSLeaf)             echo "AriaSLeaf" ;;
    *)                          echo "$1" ;;
  esac
}

mkdir -p "${DST_DIR}"

shopt -s nullglob
SRC_LIST=("${SRC_DIR}"/*.framework)
shopt -u nullglob

if [[ "${#SRC_LIST[@]}" -eq 0 ]]; then
  echo "Warning: no *.framework found in ${SRC_DIR}" >&2
  exit 0
fi

total_before=0
total_after=0
count=0

for src_fw in "${SRC_LIST[@]}"; do
  orig_base="$(basename "${src_fw}" .framework)"
  new_base="$(map_framework_name "${orig_base}")"
  dst_fw="${DST_DIR}/${new_base}.framework"

  rm -rf "${dst_fw}"
  cp -R "${src_fw}" "${dst_fw}"
  rm -rf "${dst_fw}/_CodeSignature"

  plist="${dst_fw}/Info.plist"
  orig_exec="${orig_base}"
  if [[ -f "${plist}" ]]; then
    plist_exec="$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "${plist}" 2>/dev/null || true)"
    if [[ -n "${plist_exec}" ]] && [[ -f "${dst_fw}/${plist_exec}" ]]; then
      orig_exec="${plist_exec}"
    fi
  fi

  if [[ ! -f "${dst_fw}/${orig_exec}" ]]; then
    echo "Error: framework binary not found at ${dst_fw}/${orig_exec}" >&2
    exit 1
  fi

  if [[ "${orig_exec}" != "${new_base}" ]]; then
    mv "${dst_fw}/${orig_exec}" "${dst_fw}/${new_base}"
  fi

  bin_path="${dst_fw}/${new_base}"
  before_bytes="$(stat -f%z "${bin_path}")"
  total_before=$((total_before + before_bytes))

  # Update Info.plist metadata cleanly
  new_id_lower="$(printf '%s' "${new_base}" | tr '[:upper:]' '[:lower:]')"
  if [[ -f "${plist}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable ${new_base}" "${plist}" 2>/dev/null \
      || /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string ${new_base}" "${plist}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleName ${new_base}" "${plist}" 2>/dev/null \
      || /usr/libexec/PlistBuddy -c "Add :CFBundleName string ${new_base}" "${plist}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.lilasgal.engine.${new_id_lower}" "${plist}" 2>/dev/null \
      || /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string com.lilasgal.engine.${new_id_lower}" "${plist}"
  fi

  # Rewrite Mach-O LC_ID_DYLIB so @rpath resolves cleanly under the AriaS* name
  install_name_tool -id "@rpath/${new_base}.framework/${new_base}" "${bin_path}"

  # Safe symbol strip: remove debug + local symbols ONLY, preserving all global dynamic exports
  if [[ "${DO_STRIP}" == "1" ]]; then
    strip -S -x "${bin_path}"
  fi

  # Hard safety check: ABI entrypoint MUST remain exported for dlsym()
  if ! nm -gU "${bin_path}" | grep -Eq '(_shinki_emu_query|_arias_engine_query)'; then
    echo "FATAL: ${new_base} missing exported ABI entrypoint after repackaging/strip!" >&2
    exit 1
  fi

  # Ad-hoc re-sign for sideload / LiveContainer compatibility
  codesign --force --timestamp=none --sign - "${dst_fw}"

  after_bytes="$(stat -f%z "${bin_path}")"
  total_after=$((total_after + after_bytes))
  count=$((count + 1))

  saved_mb="$(awk -v b="${before_bytes}" -v a="${after_bytes}" 'BEGIN { printf "%.2f", (b - a) / 1048576.0 }')"
  before_mb="$(awk -v b="${before_bytes}" 'BEGIN { printf "%.2f", b / 1048576.0 }')"
  after_mb="$(awk -v a="${after_bytes}" 'BEGIN { printf "%.2f", a / 1048576.0 }')"
  echo "  [OK] ${orig_base}.framework -> ${new_base}.framework (${before_mb} MB -> ${after_mb} MB, saved ${saved_mb} MB)"
done

total_before_mb="$(awk -v b="${total_before}" 'BEGIN { printf "%.2f", b / 1048576.0 }')"
total_after_mb="$(awk -v a="${total_after}" 'BEGIN { printf "%.2f", a / 1048576.0 }')"
total_saved_mb="$(awk -v b="${total_before}" -v a="${total_after}" 'BEGIN { printf "%.2f", (b - a) / 1048576.0 }')"
echo "Repackaged ${count} frameworks: ${total_before_mb} MB -> ${total_after_mb} MB (saved ${total_saved_mb} MB)"
