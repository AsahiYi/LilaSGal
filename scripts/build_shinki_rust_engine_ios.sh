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
  aarch64-apple-ios)
    TARGET_KIND="device"
    SIM_ARCHIVE_SUFFIX=""
    ;;
  x86_64-apple-ios)
    TARGET_KIND="simulator"
    SIM_ARCHIVE_SUFFIX="x86_64"
    ;;
  aarch64-apple-ios-sim)
    TARGET_KIND="simulator"
    SIM_ARCHIVE_SUFFIX="arm64"
    ;;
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
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-${WORK_DIR}/cargo-target}"
if [[ -d "$HOME/.cargo/bin" ]]; then
  export PATH="$HOME/.cargo/bin:$PATH"
fi
if [[ -z "${SHINKI_EMU_WORK_ROOT:-}" && -d "$HOME/.cache/shinki-krkr2-work" ]]; then
  export SHINKI_EMU_WORK_ROOT="$HOME/.cache/shinki-krkr2-work"
fi

# [Muse 2026-12-11] 构建前磁盘余量检查：引擎构建吃磁盘（cargo-target、vcpkg 动辄数 GB），
# 磁盘满会在构建中途以奇怪错误失败；<20GB 直接拒绝并提示清理路径。
if [[ "${LILAS_SKIP_DISK_CHECK:-0}" != "1" ]]; then
  _DISK_AVAIL_KB="$(df -k -P "${WORK_DIR}" | awk 'NR==2 {print $4}')"
  if [[ -n "${_DISK_AVAIL_KB}" ]] && [[ "${_DISK_AVAIL_KB}" -lt 20971520 ]]; then
    echo "::error::[${ENGINE_ID}] 磁盘可用空间不足 20GB（当前约 $(( _DISK_AVAIL_KB / 1048576 ))GB），拒绝构建；请先清理 build/engines/*/cargo-target、~/.cache/vcpkg、build/engines 旧目录后再试。" >&2
    exit 1
  fi
  unset _DISK_AVAIL_KB
fi

# [DSH-PATCH-E6 20261209] vcpkg 的 vcpkg-tool-meson 要求 python >= 3.10，系统只有 3.9；
# 本地装了 standalone CPython 3.12，放到 PATH 最前面，并显式告知 vcpkg。
if [[ -x "$HOME/tools/py312/bin/python3" ]]; then
  export PATH="$HOME/tools/py312/bin:$PATH"
  export VCPKG_PYTHON3="$HOME/tools/py312/bin/python3"
  export PYTHON3="$HOME/tools/py312/bin/python3"
  echo "[${ENGINE_ID}] python3=$(command -v python3) ($(python3 -V 2>&1))"
fi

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
  # [DSH-PATCH-E7] offline-safe: only fetch when the pinned commit is missing
  git cat-file -e "${COMMIT}^{commit}" 2>/dev/null || git fetch --depth 1 origin "${COMMIT}" || git fetch origin "${COMMIT}"
  git checkout --force "${COMMIT}"
  if [[ -f ".gitmodules" ]]; then
    if [[ ! -f "vendor/kira/Cargo.toml" && -d "/Volumes/Build/kira_src" ]]; then
      mkdir -p vendor
      rsync -a "/Volumes/Build/kira_src/" "vendor/kira/"
    fi
    if [[ ! -f "vendor/kira/Cargo.toml" ]]; then
      git submodule sync --recursive || true
      git submodule update --init --recursive --depth 1 || git submodule update --init --recursive || true
    fi
  fi
)

# [DSH-PATCH-E1 20261208] macOS 自带 python3 只有 3.9，部分引擎仓库的 .shinki/core-ci.py
# 用了 3.10 的 match/case → SyntaxError。这里在 checkout 之后把它降级成 if/elif（语义等价）。
# [Muse 2026-12-11] 原文：if [[ -f "${SRC_DIR}/.shinki/core-ci.py" ]]; then
# 原因：该外层 if 曾把 E2/E5/E8/E9/E10 全部包住，core-ci.py 缺失时六个补丁静默跳过；
#   各补丁现已移出嵌套、各自独立判断，E1 自己的守卫移到 E1 heredoc 之前（文本未变，仅移动位置）
# [DSH-PATCH-E10 20261209] siglus: clamp wgpu limits to the adapter's advertised limits
# [Muse 2026-12-11] M6 迁移：heredoc 改成 patches/siglus/0010-wgpu-limits-adapter.patch，
#   先 git apply --check 再应用，失败报错退出（与 E1/E9 的严格做法一致）。
#   patch 生成依据：GitHub 连接器在 manifest pin 的 siglus_rs commit
#   3cdd4a80a2247ef61a24bd86a907af0213067a0c 上读到的
#   crates/siglus_scene_vm/src/render/mod.rs 真实内容（blob sha caaf727…，
#   锚点 "required_limits: wgpu::Limits::default()," 全文件恰好 1 处），
#   在 /tmp 临时 git 仓库里生成并跑 git apply --check 验证通过后才入库。
#   原文（被替换掉的 heredoc）：
#   python3 - "${SRC_DIR}/crates/siglus_scene_vm/src/render/mod.rs" <<'PY_E10'
#   import pathlib, sys
#   p = pathlib.Path(sys.argv[1])
#   t = p.read_text(encoding="utf-8")
#   old = "                required_limits: wgpu::Limits::default(),\n"
#   new = ("                // [DSH-PATCH-E10] iOS simulator Metal exposes max_inter_stage_shader_variables=15;\n"
#          "                // requesting the generic defaults aborts device creation, so ask for exactly\n"
#          "                // what this adapter advertises.\n"
#          "                required_limits: adapter.limits(),\n")
#   if t.count(old) != 1:
#       print("::error::[engine] siglus limits anchor not found; cannot apply DSH-PATCH-E10")
#       raise SystemExit(1)
#   p.write_text(t.replace(old, new, 1), encoding="utf-8")
#   print("[engine] siglus wgpu limits clamped to adapter (DSH-PATCH-E10)")
#   PY_E10
if [[ -f "${SRC_DIR}/crates/siglus_scene_vm/src/render/mod.rs" ]]; then
  _E10_PATCH="${ROOT_DIR}/patches/siglus/0010-wgpu-limits-adapter.patch"
  if [[ ! -f "${_E10_PATCH}" ]]; then
    echo "::error::[engine] E10 patch missing: ${_E10_PATCH}" >&2
    exit 1
  fi
  (cd "${SRC_DIR}" && git apply --check "${_E10_PATCH}" && git apply "${_E10_PATCH}") || {
    echo "::error::[engine] cannot apply DSH-PATCH-E10 (patches/siglus/0010-wgpu-limits-adapter.patch)" >&2
    exit 1
  }
  unset _E10_PATCH
  echo "[engine] siglus wgpu limits clamped to adapter (DSH-PATCH-E10)"
fi

# [DSH-PATCH-SIGLUS-READBACK 20261218] frames.rs: poll the frame readback before checking the
# 5s deadline — on slow simulator hosts a long engine step can outlive the window while the
# GPU map already finished; checking first avoids a false SHINKI_EMU_SIGLUS_READBACK_TIMEOUT.
if [[ -f "${SRC_DIR}/shinki/shinki-emu-siglus_rs/src/frames.rs" ]]; then
  _READBACK_PATCH="${ROOT_DIR}/patches/siglus/0011-frames-readback-deadline.patch"
  if [[ ! -f "${_READBACK_PATCH}" ]]; then
    echo "::error::[engine] siglus readback patch missing: ${_READBACK_PATCH}" >&2
    exit 1
  fi
  (cd "${SRC_DIR}" && git apply --check "${_READBACK_PATCH}" && git apply "${_READBACK_PATCH}") || {
    echo "::error::[engine] cannot apply siglus readback patch (patches/siglus/0011-frames-readback-deadline.patch)" >&2
    exit 1
  }
  unset _READBACK_PATCH
  echo "[engine] siglus readback: completion poll now runs before the 5s deadline check"
fi

# [AGT-Neon 20261219] siglus: support SceneZH.pck/GameexeZH.dat, Scene.chs/Gameexe.chs, and Steam language_code="zh"
if [[ -f "${SRC_DIR}/crates/siglus_scene_vm/src/resource.rs" ]]; then
  _CHS_PATCH="${ROOT_DIR}/patches/siglus/0012-chinese-variants-and-steam-zh.patch"
  if [[ ! -f "${_CHS_PATCH}" ]]; then
    echo "::error::[engine] siglus Chinese patch missing: ${_CHS_PATCH}" >&2
    exit 1
  fi
  (cd "${SRC_DIR}" && git apply --check "${_CHS_PATCH}" && git apply "${_CHS_PATCH}") || {
    echo "::error::[engine] cannot apply siglus Chinese patch (patches/siglus/0012-chinese-variants-and-steam-zh.patch)" >&2
    exit 1
  }
  unset _CHS_PATCH
  echo "[engine] siglus Chinese variants + Steam ZH language_code applied (0012)"
fi

# [AGT-Neon 20261219] softpal (sena-rs): clamp wgpu required_limits to adapter.limits() for iOS Simulator Metal
if [[ -f "${SRC_DIR}/crates/pal-vm/src/renderer/wgpu_backend.rs" ]]; then
  _SOFTPAL_PATCH="${ROOT_DIR}/patches/softpal/0001-wgpu-limits-adapter.patch"
  if [[ ! -f "${_SOFTPAL_PATCH}" ]]; then
    echo "::error::[engine] softpal wgpu patch missing: ${_SOFTPAL_PATCH}" >&2
    exit 1
  fi
  (cd "${SRC_DIR}" && git apply --check "${_SOFTPAL_PATCH}" && git apply "${_SOFTPAL_PATCH}") || {
    echo "::error::[engine] cannot apply softpal wgpu patch (patches/softpal/0001-wgpu-limits-adapter.patch)" >&2
    exit 1
  }
  unset _SOFTPAL_PATCH
  echo "[engine] softpal wgpu limits clamped to adapter (0001)"
fi

# [AGT-Neon 20261219] fvp (rfvp): non-panicking GPU readback/texture fallback + 30s deadline + panic payload diagnostics
if [[ -f "${SRC_DIR}/crates/rfvp/src/app/embedded/session.rs" ]]; then
  _FVP_PATCH="${ROOT_DIR}/patches/fvp/0001-readback-and-panic-diagnostics.patch"
  if [[ ! -f "${_FVP_PATCH}" ]]; then
    echo "::error::[engine] fvp patch missing: ${_FVP_PATCH}" >&2
    exit 1
  fi
  (cd "${SRC_DIR}" && git apply --check "${_FVP_PATCH}" && git apply "${_FVP_PATCH}") || {
    echo "::error::[engine] cannot apply fvp patch (patches/fvp/0001-readback-and-panic-diagnostics.patch)" >&2
    exit 1
  }
  unset _FVP_PATCH
  echo "[engine] fvp readback resilience + panic diagnostics applied (0001)"
fi

# [AGT-Neon 20261219] Rewrite private Project-Shinkirou/cpal.git (65ac8a6) in siglus Cargo.toml & Cargo.lock to public RustAudio/cpal.git
if [[ "${ENGINE_ID}" == "siglus" ]]; then
python3 - "${SRC_DIR}" <<'PY_LOCK'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
for manifest in list(root.rglob("Cargo.toml")) + list(root.rglob("Cargo.lock")):
    t = manifest.read_text(encoding="utf-8")
    if "Project-Shinkirou/cpal.git" in t:
        manifest.write_text(t.replace("https://github.com/Project-Shinkirou/cpal.git", "https://github.com/RustAudio/cpal.git"), encoding="utf-8")
        print(f"[engine] rewrote cpal URL to RustAudio/cpal.git in {manifest}")
PY_LOCK
fi

# [DSH-PATCH-E9 20261209] cross-build guard: some engines compare host != expected_host only
if [[ -f "${SRC_DIR}/.shinki/core-ci.py" ]]; then
python3 - "${SRC_DIR}/.shinki/core-ci.py" <<'PY_E9'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = ('    if host != expected_host:\n'
       '        parser.error(f"{target} requires a {expected_host} runner, found {host}")\n')
new = ('    # [DSH-PATCH-E9] allow Intel-mac cross builds for iOS targets\n'
       '    cross_ok = host == "x86_64-apple-darwin" and (apple_mobile or expected_host.startswith("aarch64-apple-darwin"))\n'
       '    if host != expected_host and not cross_ok:\n'
       '        parser.error(f"{target} requires a {expected_host} runner, found {host}")\n')
if t.count(old) == 1:
    p.write_text(t.replace(old, new, 1), encoding="utf-8")
    print("[engine] cross guard relaxed for Intel-mac iOS builds (DSH-PATCH-E9)")
else:
    print("[engine] E9 simple cross guard not present in this core-ci.py; skipping")
PY_E9
# [Muse 2026-12-11] 新增 else 分支：core-ci.py 缺失时原先静默跳过补丁，改为报错退出（各补丁独立判断，不再依赖 E1 外层 if）
else
  echo "::error::[engine] .shinki/core-ci.py missing; cannot apply DSH-PATCH-E9" >&2
  exit 1
fi

# [DSH-PATCH-E8 20261209] core-ci.py 会无条件 rustup toolchain install + target add；
# 本机已装好 1.99.1 toolchain，网络一抖就整套构建失败。改成失败即降级。
if [[ -f "${SRC_DIR}/.shinki/core-ci.py" ]]; then
python3 - "${SRC_DIR}/.shinki/core-ci.py" <<'PY_E8'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
lines = p.read_text(encoding="utf-8").split("\n")
idx = None
for i, l in enumerate(lines):
    if '"toolchain", "install"' in l:
        idx = i
        break
if idx is None:
    for i, l in enumerate(lines):
        if '"rustup", "target", "add"' in l:
            idx = i
            break
if idx is None:
    print("[engine] rustup install/target line not present in this core-ci.py; skipping E8")
    raise SystemExit(0)
if any("DSH-PATCH-E8" in l for l in lines):
    print("[engine] E8 already applied")
    raise SystemExit(0)
indent = lines[idx][:len(lines[idx]) - len(lines[idx].lstrip())]
block = [indent + "try:"]
block.append(indent + "    " + lines[idx].strip())
if idx + 1 < len(lines) and "target" in lines[idx + 1] and "add" in lines[idx + 1]:
    block.append(indent + "    " + lines[idx + 1].strip())
    del lines[idx + 1]
block.append(indent + "except Exception:  # [DSH-PATCH-E8]")
block.append(indent + '    print("[engine] rustup step failed; assuming toolchain/target are already installed")')
lines[idx:idx + 1] = block
p.write_text("\n".join(lines), encoding="utf-8")
print("[engine] rustup install made non-fatal (DSH-PATCH-E8)")
PY_E8
# [Muse 2026-12-11] 新增 else 分支：core-ci.py 缺失时原先静默跳过补丁，改为报错退出（各补丁独立判断，不再依赖 E1 外层 if）
else
  echo "::error::[engine] .shinki/core-ci.py missing; cannot apply DSH-PATCH-E8" >&2
  exit 1
fi

# [DSH-PATCH-E5 20261209] core-ci.py 的 verify_cross_macos 把产物硬校验成 thin ARM64，
# 交叉编 x86_64 模拟器时必失败；这里改成按请求目标校验架构。
if [[ -f "${SRC_DIR}/.shinki/core-ci.py" ]]; then
python3 - "${SRC_DIR}/.shinki/core-ci.py" <<'PY_E5'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
call_old = '    verify_cross_macos(image, target_env)'
call_new = '    verify_cross_macos(image, target_env, target)'
sig_old = 'def verify_cross_macos(image, env):'
sig_new = 'def verify_cross_macos(image, env, target="aarch64-apple-darwin"):'
arch_old = '    if archs.stdout.split() != ["arm64"]:\n        raise RuntimeError(f"expected a thin ARM64 Mach-O image: {image}")'
arch_new = ('    _expected_arch = "arm64" if target.startswith("aarch64") else "x86_64"\n'
            '    if archs.stdout.split() != [_expected_arch]:\n'
            '        raise RuntimeError(f"expected a thin {_expected_arch} Mach-O image: {image}")')
if t.count(call_old) == 1 and t.count(sig_old) == 1 and t.count(arch_old) == 1:
    t = t.replace(call_old, call_new, 1).replace(sig_old, sig_new, 1).replace(arch_old, arch_new, 1)
    p.write_text(t, encoding="utf-8")
    print("[engine] verify_cross_macos now target-aware (DSH-PATCH-E5)")
else:
    print("[engine] verify_cross_macos not present in this core-ci.py; skipping E5")
PY_E5
# [Muse 2026-12-11] 新增 else 分支：core-ci.py 缺失时原先静默跳过补丁，改为报错退出（各补丁独立判断，不再依赖 E1 外层 if）
else
  echo "::error::[engine] .shinki/core-ci.py missing; cannot apply DSH-PATCH-E5" >&2
  exit 1
fi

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
       '        "aarch64-apple-darwin", "aarch64-apple-ios", "aarch64-apple-ios-sim", "x86_64-apple-ios")')
if t.count(old) == 1:
    p.write_text(t.replace(old, new, 1), encoding="utf-8")
    print("[engine] core-ci.py cross-build guard relaxed for iOS (DSH-PATCH-E2)")
else:
    print("[engine] E2 cross_macos guard not present in this core-ci.py; skipping E2")
PY_E2
# [Muse 2026-12-11] 新增 else 分支：core-ci.py 缺失时原先静默跳过补丁，改为报错退出（各补丁独立判断，不再依赖 E1 外层 if）
else
  echo "::error::[engine] .shinki/core-ci.py missing; cannot apply DSH-PATCH-E2" >&2
  exit 1
fi

# [Muse 2026-12-11] E1 自己的守卫（从原外层 if 移至此处，文本未变）：E1 本身已是严格做法，不动其补丁逻辑；
# 原外层 if 包住 E2/E5/E8/E9/E10 时 core-ci.py 缺失会使六个补丁全部静默跳过，现各补丁已独立判断。
if [[ -f "${SRC_DIR}/.shinki/core-ci.py" ]]; then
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

# [Muse 2026-12-11] M6 版本核对：本模板的 MinimumOSVersion 原文是 16.0，App 的部署目标是 iOS 17.0
# （ios/project.yml 全局与 target 两处 deploymentTarget 均为 "17.0"），framework 随 App 打包、
# App 本身装不到 iOS 16 上，所以 16.0 的下限实际永远够不着，统一改成 17.0；CFBundleShortVersionString
# 的 1.0.0 是本引擎 framework 自身的版本，有意不与 App 版本（0.2.2）同步——App 版本唯一来源是
# ios/project.yml 的 MARKETING_VERSION / CURRENT_PROJECT_VERSION，经 $(...) 进 Info.plist。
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
    <string>17.0</string>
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
  ASSET_NAME="${FW_NAME}-ios-sim-${SIM_ARCHIVE_SUFFIX}.tar.gz"
fi
ARCHIVE_PATH="${OUT_ENGINES_DIR}/${ASSET_NAME}"
rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
tar -C "${VENDOR_FW_DIR}" -czf "${ARCHIVE_PATH}" "${FW_NAME}.framework"
shasum -a 256 "${ARCHIVE_PATH}" | tee "${ARCHIVE_PATH}.sha256"
ls -lh "${ARCHIVE_PATH}"
echo "[${ENGINE_ID}] SUCCESS: ${ARCHIVE_PATH}"
