#!/bin/bash
# [Codex 2026-12-14] Build an independent, dlopen-only Shinki v3 framework.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
case "$1" in
  simulator)
    sdk=iphonesimulator; platform=iPhoneSimulator; vendor=SimFrameworks
    arch=$(uname -m); triple="$arch-apple-ios17.0-simulator"
    if [[ $arch == arm64 ]]; then target=aarch64-apple-ios-sim; else target=x86_64-apple-ios; fi ;;
  device)
    sdk=iphoneos; platform=iPhoneOS; vendor=Frameworks; arch=arm64
    target=aarch64-apple-ios; triple=arm64-apple-ios17.0 ;;
  *) echo "Usage: $0 simulator|device"; exit 1 ;;
esac
work=$root/build/engines/cmvs
mkdir -p "$work"
src="${CMVS_SOURCE:-$work/upstream}"
revision=$(jq -er '.engines[] | select(.id=="cmvs") | .commit' engines/manifest.json)
repo=$(jq -er '.engines[] | select(.id=="cmvs") | .repo' engines/manifest.json)
if [[ ! -d "$src/.git" ]]; then git clone --no-checkout "$repo" "$src"; fi
git -C "$src" cat-file -e "$revision^{commit}" || git -C "$src" fetch origin "$revision"
tree=$(mktemp -d "$work/export.XXXXXXXX")
trap 'rm -rf "$tree"' EXIT
git -C "$src" archive "$revision" | tar -xf - -C "$tree"
python3 engines/cmvs/prepare.py "$tree"
export CARGO_TARGET_DIR="${CMVS_TARGET:-$work/target}"
(cd "$tree" && cargo build --locked --release -j 3 -p cmvs-apple --target "$target")

fw="$root/ios/Vendor/$vendor/LilaCMVS.framework"
mkdir -p "$fw"
xcrun --sdk "$sdk" clang++ -target "$triple" -isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)" \
  -std=c++17 -fobjc-arc -O2 -dynamiclib -fvisibility=hidden -Wl,-dead_strip \
  -Wl,-exported_symbol,_shinki_emu_query -install_name @rpath/LilaCMVS.framework/LilaCMVS \
  -Iios/LilaSGal/Engine -I"$tree/platforms/apple/native/include" engines/cmvs/shim.mm \
  "$CARGO_TARGET_DIR/$target/release/libcmvs_apple.a" -lz -framework Metal -framework QuartzCore \
  -framework CoreGraphics -framework Security -framework SystemConfiguration -framework AudioToolbox \
  -framework CoreAudio -framework AVFAudio -framework CoreFoundation -framework Foundation -framework CoreText \
  -o "$fw/LilaCMVS"
python3 - "$fw/Info.plist" "$platform" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump(dict(CFBundleExecutable="LilaCMVS", CFBundleIdentifier="com.lilasgal.engine.cmvs",
        CFBundleInfoDictionaryVersion="6.0", CFBundleName="LilaCMVS", CFBundlePackageType="FMWK",
        CFBundleShortVersionString="0.1.0", CFBundleVersion="1", MinimumOSVersion="17.0",
        CFBundleSupportedPlatforms=[sys.argv[2]]), f)
PY
# [Codex 2026-12-14] iOS PingFangUI lacks usable outlines in the Rust parser.
# Pin both the unmodified SC face and its SIL license. No game fonts are shipped.
fetch_font_asset() {
  local file="$work/$1" hash=$2 url=$3
  if [[ ! -f "$file" || "$(shasum -a 256 "$file" | cut -d' ' -f1)" != "$hash" ]]; then
    curl --fail --location --retry 3 --max-time 180 "https://raw.githubusercontent.com/notofonts/noto-cjk/Sans2.004/$url" -o "$tree/$1"
    test "$(shasum -a 256 "$tree/$1" | cut -d' ' -f1)" = "$hash"
    cp "$tree/$1" "$file"
  fi
  cp "$file" "$fw/"
}
fetch_font_asset Noto.otf 2c76254f6fc379fddfce0a7e84fb5385bb135d3e399294f6eeb6680d0365b74b Sans/OTF/SimplifiedChinese/NotoSansCJKsc-Regular.otf
fetch_font_asset OFL.txt 6a73f9541c2de74158c0e7cf6b0a58ef774f5a780bf191f2d7ec9cc53efe2bf2 LICENSE
cp "$tree"/{LICENSE-MIT,LICENSE-APACHE,THIRD_PARTY_NOTICES.txt} "$fw/"
(cd "$tree" && bash platforms/apple/notices.sh "$fw/DEPENDENCIES.txt" "$target")
test "$(xcrun nm -gUj "$fw/LilaCMVS")" = "_shinki_emu_query"
codesign --force --sign - "$fw"
codesign --verify --strict "$fw"
mkdir -p out
asset="LilaCMVS-ios-$arch.tar.gz"
if [[ $sdk == iphonesimulator ]]; then asset="LilaCMVS-ios-sim-$arch.tar.gz"; fi
tar -C "$root/ios/Vendor/$vendor" -czf "out/$asset" LilaCMVS.framework
