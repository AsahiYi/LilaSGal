#!/usr/bin/env bash
# [DSH 2026-12-10] ONS (ONScripter) iOS build skeleton — NOT FUNCTIONAL YET.
# Kick-off only: fills in once the fork exists (see docs/ONS-PLAN.md).
#
# Contract:
#   - produces LilaONS.framework exporting shinki_emu_query (Shinki ABI v3)
#   - GPL-2.0-or-later: standalone framework, source published, notices shipped
#   - never linked into the app binary or any other engine
#
# Usage: LILAS_ENGINE_TARGET=x86_64-apple-ios bash scripts/build_ons_ios.sh
set -euo pipefail

ENGINE_ID="ons"
FW_NAME="LilaONS"
SRC_DIR="${LILAS_ONS_SRC:-$HOME/LilaSGal/build/engines/ons/src}"
TARGET="${LILAS_ENGINE_TARGET:-aarch64-apple-ios}"

if [[ ! -d "$SRC_DIR" ]]; then
  echo "[ons] source tree missing: $SRC_DIR" >&2
  echo "[ons] clone the fork first (see docs/ONS-PLAN.md step 1)" >&2
  exit 2
fi

cat <<'MSG'
[ons] NOT IMPLEMENTED — skeleton only, none of the steps below have been done.
[ons] Exiting with code 2 so CI does not mistake this skeleton for a successful build.
[ons] The following steps still have to be implemented:
  1. build onscripter core for $TARGET (CMake or meson, per fork layout)
  2. add the shinki ABI v3 shim (query/open/control/frame) around it
  3. package as $FW_NAME.framework + tar.gz into out/engines/
  4. verify: nm -gU <fw> | grep shinki_emu_query
MSG
# [Muse 2026-12-11] 原文：exit 0
# 原因：源存在但步骤未实现时 exit 0 会让 CI 误判成功；改为 exit 2，与源缺失时一致
exit 2
