#!/usr/bin/env bash
set -euo pipefail

# Build zero-GPL MIT Leaf / WHITE ALBUM 2 engine (`leaf.framework`) for iOS device or simulator
# from the pinned `engines/manifest.json` entry (`Project-Shinkirou/shinki-leaf`).
# Uses SDL2 software RGBA32 renderer + CoreAudio + prebuilt static FFmpeg from vcpkg cache.
#
# Usage:
#   ./scripts/build_leaf_ios.sh                   # default: aarch64-apple-ios (device)
#   ./scripts/build_leaf_ios.sh x86_64-apple-ios  # Intel macOS iOS Simulator
#   ./scripts/build_leaf_ios.sh aarch64-apple-ios-sim

TARGET="${1:-aarch64-apple-ios}"
case "${TARGET}" in
  aarch64-apple-ios)
    IS_SIMULATOR=0
    SDK_NAME="iphoneos"
    ARCH_FLAG="arm64"
    SUPPORTED_PLATFORM="iPhoneOS"
    VCPKG_TRIPLET="arm64-ios"
    SIM_ARCHIVE_NAME=""
    ;;
  x86_64-apple-ios)
    IS_SIMULATOR=1
    SDK_NAME="iphonesimulator"
    ARCH_FLAG="x86_64"
    SUPPORTED_PLATFORM="iPhoneSimulator"
    VCPKG_TRIPLET="x64-ios"
    SIM_ARCHIVE_NAME="leaf-ios-sim-x86_64.tar.gz"
    ;;
  aarch64-apple-ios-sim)
    IS_SIMULATOR=1
    SDK_NAME="iphonesimulator"
    ARCH_FLAG="arm64"
    SUPPORTED_PLATFORM="iPhoneSimulator"
    VCPKG_TRIPLET="arm64-ios-sim"
    SIM_ARCHIVE_NAME="leaf-ios-sim-arm64.tar.gz"
    ;;
  *)
    echo "Unsupported TARGET: ${TARGET}" >&2
    exit 1
    ;;
esac

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT_DIR}/engines/manifest.json"
WORK_DIR="${LILAS_ENGINE_WORK_DIR:-${ROOT_DIR}/build/engines/leaf}"
SRC_DIR="${WORK_DIR}/src"
CMAKE_BUILD_DIR="${WORK_DIR}/cmake-${TARGET}"
OUT_ENGINES_DIR="${ROOT_DIR}/out/engines"
if [[ "${IS_SIMULATOR}" -eq 1 ]]; then
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/SimFrameworks"
else
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/Frameworks"
fi

mkdir -p "${WORK_DIR}" "${OUT_ENGINES_DIR}" "${VENDOR_FW_DIR}"

read -r REPO COMMIT ASSET_NAME < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
e = next(x for x in m["engines"] if x["id"] == "leaf")
print(e["repo"], e["commit"], e["asset_name"])
' "${MANIFEST}")
if [[ -n "${SIM_ARCHIVE_NAME}" ]]; then
  ASSET_NAME="${SIM_ARCHIVE_NAME}"
fi

echo "[leaf] Target: ${TARGET} (${SUPPORTED_PLATFORM} / ${ARCH_FLAG})"
echo "[leaf] Repo:   ${REPO} @ ${COMMIT}"

if [[ ! -d "${SRC_DIR}/.git" ]]; then
  git clone --no-checkout "${REPO}" "${SRC_DIR}"
fi
(
  cd "${SRC_DIR}"
  git cat-file -e "${COMMIT}^{commit}" 2>/dev/null || git fetch --depth 1 origin "${COMMIT}" || git fetch origin "${COMMIT}"
  git checkout --force "${COMMIT}"
)

# Locate prebuilt static FFmpeg libraries from Shinki vcpkg cache (shared with artemis)
VCPKG_BASE="${SHINKI_EMU_WORK_ROOT:-${HOME}/.cache/shinki-krkr2-work}/vcpkg-installs"
FFMPEG_PREFIX="${FFMPEG_DIR:-}"
if [[ -z "${FFMPEG_PREFIX}" ]]; then
  FFMPEG_PREFIX="$(find "${VCPKG_BASE}" -maxdepth 3 -type d -path "*/${VCPKG_TRIPLET}-*/installed/${VCPKG_TRIPLET}" | head -n 1 || true)"
fi
if [[ -z "${FFMPEG_PREFIX}" || ! -f "${FFMPEG_PREFIX}/include/libavformat/avformat.h" ]]; then
  echo "::error::[leaf] Prebuilt vcpkg FFmpeg prefix missing for ${VCPKG_TRIPLET} under ${VCPKG_BASE} (set FFMPEG_DIR to override)" >&2
  exit 1
fi
echo "[leaf] Using static FFmpeg prefix: ${FFMPEG_PREFIX}"

# Idempotent iOS link closure patch on cloned shinki/CMakeLists.txt:
# Static iOS FFmpeg & SDL2 need zlib/bzip2/iconv and Apple Audio/UI frameworks.
python3 - "${SRC_DIR}/shinki/CMakeLists.txt" << 'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
txt = path.read_text(encoding="utf-8")
marker = "# [arias-ios-link-closure]"
if marker in txt:
    print("[leaf] iOS CMake link closure patch already applied")
    sys.exit(0)

old = '''if(APPLE)
    # Static FFmpeg needs the SDK libraries for VideoToolbox and Secure Transport.
    foreach(framework CoreFoundation CoreMedia CoreVideo Security VideoToolbox)
        find_library(leaf_${framework} NAMES ${framework} REQUIRED)
        target_link_libraries(leaf_codecs INTERFACE "${leaf_${framework}}")
    endforeach()
endif()'''

new = '''if(APPLE)
    # Static FFmpeg needs the SDK libraries for VideoToolbox and Secure Transport.
    foreach(framework CoreFoundation CoreMedia CoreVideo Security VideoToolbox AudioToolbox CoreAudio AVFoundation)
        find_library(leaf_${framework} NAMES ${framework} REQUIRED)
        target_link_libraries(leaf_codecs INTERFACE "${leaf_${framework}}")
    endforeach()
    # [arias-ios-link-closure] Static vcpkg FFmpeg on iOS also references system compression/charset libs
    # and vcpkg's static GNU libiconv/libcharset/liblzma when present.
    foreach(vcpkg_extra iconv charset lzma)
        find_library(leaf_vcpkg_${vcpkg_extra} NAMES ${vcpkg_extra} PATHS "${LEAF_FFMPEG_ROOT}/lib" NO_DEFAULT_PATH NO_CMAKE_FIND_ROOT_PATH)
        if(leaf_vcpkg_${vcpkg_extra})
            target_link_libraries(leaf_codecs INTERFACE "${leaf_vcpkg_${vcpkg_extra}}")
        endif()
    endforeach()
    target_link_libraries(leaf_codecs INTERFACE z bz2 iconv)
endif()'''

if old not in txt:
    raise SystemExit("[leaf] Expected APPLE framework block not found in shinki/CMakeLists.txt")
txt = txt.replace(old, new, 1)

old_rpath = '''if(APPLE)
    set(leaf_rpath "@loader_path")'''
new_rpath = '''if(IOS)
    foreach(ios_fw Foundation UIKit CoreGraphics QuartzCore GameController)
        find_library(leaf_ios_${ios_fw} NAMES ${ios_fw} REQUIRED)
        target_link_libraries(leaf_core PRIVATE "${leaf_ios_${ios_fw}}")
    endforeach()
endif()
if(APPLE)
    set(leaf_rpath "@loader_path")'''

if old_rpath not in txt:
    raise SystemExit("[leaf] Expected rpath block not found in shinki/CMakeLists.txt")
txt = txt.replace(old_rpath, new_rpath, 1)

path.write_text(txt, encoding="utf-8")
print("[leaf] Applied iOS CMake link closure patch")
PY

# Idempotent FFmpeg 3.x-5.0 compatibility shim (krkr2 vcpkg cache ships FFmpeg 3.3 / libavutil 55;
# upstream shinki-leaf targets FFmpeg 5.1+ AVChannelLayout). Newer FFmpeg 5.1+/6.x/7.x builds keep upstream code verbatim.
python3 - "${SRC_DIR}" << 'PY'
import pathlib, sys

root = pathlib.Path(sys.argv[1])

# 1) engine/wave_codec.cpp
p_wave = root / "engine/wave_codec.cpp"
tw = p_wave.read_text(encoding="utf-8")
if "# [arias-ffmpeg-compat]" not in tw and "// [arias-ffmpeg-compat]" not in tw:
    tw = tw.replace(
        "#include <algorithm>",
        "// [arias-ffmpeg-compat]\n#include <algorithm>\n#include <mutex>",
        1,
    )
    old_w1 = "if(self.format.tag==1)return;const auto* codec=avcodec_find_decoder(codec_id(self.format.tag));"
    new_w1 = (
        "if(self.format.tag==1)return;\n"
        "#if LIBAVCODEC_VERSION_MAJOR < 58\n"
        "    static std::once_flag avcodec_reg_once; std::call_once(avcodec_reg_once, []{ avcodec_register_all(); });\n"
        "#endif\n"
        "    const auto* codec=avcodec_find_decoder(codec_id(self.format.tag));"
    )
    assert old_w1 in tw, "wave_codec.cpp: old_w1 not found"
    tw = tw.replace(old_w1, new_w1, 1)

    old_w2 = "av_channel_layout_default(&context->ch_layout,self.format.channels);"
    new_w2 = (
        "\n#if LIBAVUTIL_VERSION_INT >= AV_VERSION_INT(57, 28, 100)\n"
        "    av_channel_layout_default(&context->ch_layout,self.format.channels);\n"
        "#else\n"
        "    context->channels=int(self.format.channels);context->channel_layout=av_get_default_channel_layout(int(self.format.channels));\n"
        "#endif\n"
    )
    assert old_w2 in tw, "wave_codec.cpp: old_w2 not found"
    tw = tw.replace(old_w2, new_w2, 1)

    old_w3 = "frame->ch_layout.nb_channels!=self.format.channels"
    new_w3 = (
        "(\n#if LIBAVUTIL_VERSION_INT >= AV_VERSION_INT(57, 28, 100)\n"
        "frame->ch_layout.nb_channels\n#else\nframe->channels\n#endif\n)!=int(self.format.channels)"
    )
    assert old_w3 in tw, "wave_codec.cpp: old_w3 not found"
    tw = tw.replace(old_w3, new_w3, 1)
    p_wave.write_text(tw, encoding="utf-8")
    print("[leaf] Patched engine/wave_codec.cpp for FFmpeg < 5.1 compatibility")

# 2) engine/movie_reader.cpp
p_mov = root / "engine/movie_reader.cpp"
tm = p_mov.read_text(encoding="utf-8")
if "// [arias-ffmpeg-compat]" not in tm:
    tm = tm.replace(
        "#include <limits>",
        "// [arias-ffmpeg-compat]\n#include <limits>\n#include <mutex>",
        1,
    )
    tm = tm.replace(
        "#include <libavutil/error.h>",
        "#include <libavutil/channel_layout.h>\n#include <libavutil/error.h>",
        1,
    )
    old_m1 = "struct ChannelLayout {AVChannelLayout value{};~ChannelLayout(){av_channel_layout_uninit(&value);}};"
    new_m1 = (
        "#if LIBAVUTIL_VERSION_INT >= AV_VERSION_INT(57, 28, 100)\n"
        "struct ChannelLayout {AVChannelLayout value{};~ChannelLayout(){av_channel_layout_uninit(&value);}};\n"
        "template<class T> inline int ff_channels(const T& obj){return obj.ch_layout.nb_channels;}\n"
        "#else\n"
        "template<class T> inline int ff_channels(const T& obj){return obj.channels;}\n"
        "#endif"
    )
    assert old_m1 in tm, "movie_reader.cpp: old_m1 not found"
    tm = tm.replace(old_m1, new_m1, 1)

    old_m2 = "    AVChannelLayout input_layout{};"
    new_m2 = (
        "#if LIBAVUTIL_VERSION_INT >= AV_VERSION_INT(57, 28, 100)\n"
        "    AVChannelLayout input_layout{};\n"
        "#else\n"
        "    std::uint64_t input_layout{};\n"
        "    int input_channels{};\n"
        "#endif"
    )
    assert old_m2 in tm, "movie_reader.cpp: old_m2 not found"
    tm = tm.replace(old_m2, new_m2, 1)

    old_m3 = "sws_freeContext(scaler);swr_free(&resampler);av_channel_layout_uninit(&input_layout);"
    new_m3 = (
        "sws_freeContext(scaler);swr_free(&resampler);\n"
        "#if LIBAVUTIL_VERSION_INT >= AV_VERSION_INT(57, 28, 100)\n"
        "        av_channel_layout_uninit(&input_layout);\n"
        "#endif"
    )
    assert old_m3 in tm, "movie_reader.cpp: old_m3 not found"
    tm = tm.replace(old_m3, new_m3, 1)

    old_m4 = "    void open(){"
    new_m4 = (
        "    void open(){\n"
        "#if LIBAVFORMAT_VERSION_MAJOR < 58\n"
        "        static std::once_flag avfmt_reg_once; std::call_once(avfmt_reg_once, []{ av_register_all(); });\n"
        "#endif"
    )
    assert old_m4 in tm, "movie_reader.cpp: old_m4 not found"
    tm = tm.replace(old_m4, new_m4, 1)

    tm = tm.replace("audio.stream->codecpar->ch_layout.nb_channels", "ff_channels(*audio.stream->codecpar)")
    tm = tm.replace("audio.context->ch_layout.nb_channels", "ff_channels(*audio.context)")
    tm = tm.replace("par->ch_layout.nb_channels", "ff_channels(*par)")
    tm = tm.replace("frame->ch_layout.nb_channels", "ff_channels(*frame)")

    old_avio = "if(io){av_freep(&io->buffer);avio_context_free(&io);}"
    new_avio = (
        "if(io){av_freep(&io->buffer);\n"
        "#if LIBAVFORMAT_VERSION_INT >= AV_VERSION_INT(57, 80, 100)\n"
        "        avio_context_free(&io);\n"
        "#else\n"
        "        av_freep(&io);\n"
        "#endif\n"
        "        }"
    )
    assert old_avio in tm, "movie_reader.cpp: old_avio not found"
    tm = tm.replace(old_avio, new_avio, 1)

    old_probe = "format->probesize=512*1024;format->max_analyze_duration=1000000;format->max_probe_packets=128;"
    new_probe = (
        "format->probesize=512*1024;format->max_analyze_duration=1000000;\n"
        "#if LIBAVFORMAT_VERSION_MAJOR >= 58\n"
        "        format->max_probe_packets=128;\n"
        "#endif"
    )
    assert old_probe in tm, "movie_reader.cpp: old_probe not found"
    tm = tm.replace(old_probe, new_probe, 1)

    old_crop = '        checked(av_frame_apply_cropping(input.get(),0),"cropping movie frame");'
    new_crop = (
        "#if LIBAVUTIL_VERSION_INT >= AV_VERSION_INT(56, 0, 100)\n"
        '        checked(av_frame_apply_cropping(input.get(),0),"cropping movie frame");\n'
        "#endif"
    )
    assert old_crop in tm, "movie_reader.cpp: old_crop not found"
    tm = tm.replace(old_crop, new_crop, 1)

    old_res = '''        ChannelLayout layout;
        if(frame.ch_layout.order==AV_CHANNEL_ORDER_UNSPEC || !av_channel_layout_check(&frame.ch_layout))av_channel_layout_default(&layout.value,frame.ch_layout.nb_channels);
        else checked(av_channel_layout_copy(&layout.value,&frame.ch_layout),"reading movie audio layout");
        if(!resampler || input_format!=frame.format || input_rate!=frame.sample_rate || av_channel_layout_compare(&input_layout,&layout.value)){
            swr_free(&resampler);av_channel_layout_uninit(&input_layout);checked(av_channel_layout_copy(&input_layout,&layout.value),"saving movie audio layout");
            ChannelLayout output;av_channel_layout_default(&output.value,int(info.audio_channels));
            checked(swr_alloc_set_opts2(&resampler,&output.value,AV_SAMPLE_FMT_S16,int(info.audio_rate),&layout.value,AVSampleFormat(frame.format),frame.sample_rate,0,nullptr),"creating movie audio converter");
            checked(swr_init(resampler),"initialising movie audio converter");input_format=AVSampleFormat(frame.format);input_rate=frame.sample_rate;resampler_flushed=false;
        }'''
    new_res = '''#if LIBAVUTIL_VERSION_INT >= AV_VERSION_INT(57, 28, 100)
        ChannelLayout layout;
        if(frame.ch_layout.order==AV_CHANNEL_ORDER_UNSPEC || !av_channel_layout_check(&frame.ch_layout))av_channel_layout_default(&layout.value,frame.ch_layout.nb_channels);
        else checked(av_channel_layout_copy(&layout.value,&frame.ch_layout),"reading movie audio layout");
        if(!resampler || input_format!=frame.format || input_rate!=frame.sample_rate || av_channel_layout_compare(&input_layout,&layout.value)){
            swr_free(&resampler);av_channel_layout_uninit(&input_layout);checked(av_channel_layout_copy(&input_layout,&layout.value),"saving movie audio layout");
            ChannelLayout output;av_channel_layout_default(&output.value,int(info.audio_channels));
            checked(swr_alloc_set_opts2(&resampler,&output.value,AV_SAMPLE_FMT_S16,int(info.audio_rate),&layout.value,AVSampleFormat(frame.format),frame.sample_rate,0,nullptr),"creating movie audio converter");
            checked(swr_init(resampler),"initialising movie audio converter");input_format=AVSampleFormat(frame.format);input_rate=frame.sample_rate;resampler_flushed=false;
        }
#else
        const std::uint64_t layout=frame.channel_layout?frame.channel_layout:std::uint64_t(av_get_default_channel_layout(frame.channels));
        if(!resampler || input_format!=frame.format || input_rate!=frame.sample_rate || input_layout!=layout || input_channels!=frame.channels){
            swr_free(&resampler);input_layout=layout;input_channels=frame.channels;
            const auto out_layout=av_get_default_channel_layout(int(info.audio_channels));
            resampler=swr_alloc_set_opts(nullptr,out_layout,AV_SAMPLE_FMT_S16,int(info.audio_rate),std::int64_t(layout),AVSampleFormat(frame.format),frame.sample_rate,0,nullptr);
            if(!resampler)throw std::bad_alloc();
            checked(swr_init(resampler),"initialising movie audio converter");input_format=AVSampleFormat(frame.format);input_rate=frame.sample_rate;resampler_flushed=false;
        }
#endif'''
    assert old_res in tm, "movie_reader.cpp: old_res not found"
    tm = tm.replace(old_res, new_res, 1)

    tm = tm.replace("?frame.ch_layout.nb_channels:1;", "?ff_channels(frame):1;")

    old_dur = "result.duration_us=frame->duration>0?av_rescale_q(frame->duration,codec.stream->time_base,microseconds):video_duration;"
    new_dur = (
        "#if LIBAVUTIL_VERSION_INT >= AV_VERSION_INT(57, 30, 100)\n"
        "            const auto frame_dur=frame->duration;\n"
        "#else\n"
        "            const auto frame_dur=frame->pkt_duration;\n"
        "#endif\n"
        "            result.duration_us=frame_dur>0?av_rescale_q(frame_dur,codec.stream->time_base,microseconds):video_duration;"
    )
    assert old_dur in tm, "movie_reader.cpp: old_dur not found"
    tm = tm.replace(old_dur, new_dur, 1)

    p_mov.write_text(tm, encoding="utf-8")
    print("[leaf] Patched engine/movie_reader.cpp for FFmpeg < 5.1 compatibility")

# 3) platform/sdl_audio.cpp & platform/native_host.cpp:
# On iOS, UIKit owns main() (not SDL_main), so SDL2 requires SDL_SetMainReady() before SDL_Init/SDL_InitSubSystem.
p_aud = root / "platform/sdl_audio.cpp"
if p_aud.is_file():
    ta = p_aud.read_text(encoding="utf-8")
    if "SDL_SetMainReady" not in ta:
        old_a = "if(SDL_InitSubSystem(SDL_INIT_AUDIO)!=0)"
        new_a = "SDL_SetMainReady();if(SDL_InitSubSystem(SDL_INIT_AUDIO)!=0)"
        assert old_a in ta, "sdl_audio.cpp: SDL_InitSubSystem not found"
        ta = ta.replace(old_a, new_a, 1)
        p_aud.write_text(ta, encoding="utf-8")
        print("[leaf] Patched platform/sdl_audio.cpp with SDL_SetMainReady() for iOS")

p_host = root / "platform/native_host.cpp"
if p_host.is_file():
    th = p_host.read_text(encoding="utf-8")
    if "SDL_SetMainReady" not in th and "SDL_Init(" in th:
        th = th.replace("if(SDL_Init(", "SDL_SetMainReady();if(SDL_Init(", 1)
        p_host.write_text(th, encoding="utf-8")
        print("[leaf] Patched platform/native_host.cpp with SDL_SetMainReady() for iOS")
PY

SDK_PATH="$(xcrun --sdk "${SDK_NAME}" --show-sdk-path)"
CC_BIN="$(xcrun --sdk "${SDK_NAME}" --find clang)"
CXX_BIN="$(xcrun --sdk "${SDK_NAME}" --find clang++)"
CMAKE_BIN="${CMAKE:-$(command -v cmake)}"
NINJA_BIN="$(command -v ninja || true)"

GENERATOR_ARGS=()
if [[ -n "${NINJA_BIN}" ]]; then
  GENERATOR_ARGS=(-G Ninja "-DCMAKE_MAKE_PROGRAM=${NINJA_BIN}")
else
  GENERATOR_ARGS=(-G "Unix Makefiles")
fi

BUILD_JOBS="${LILAS_LEAF_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
rm -rf "${CMAKE_BUILD_DIR}"

"${CMAKE_BIN}" \
  -S "${SRC_DIR}/shinki" \
  -B "${CMAKE_BUILD_DIR}" \
  "${GENERATOR_ARGS[@]}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT="${SDK_PATH}" \
  -DCMAKE_OSX_ARCHITECTURES="${ARCH_FLAG}" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
  -DCMAKE_C_COMPILER="${CC_BIN}" \
  -DCMAKE_CXX_COMPILER="${CXX_BIN}" \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
  -DLEAF_FFMPEG_ROOT="${FFMPEG_PREFIX}" \
  -DSDL_SHARED=OFF \
  -DSDL_STATIC=ON \
  -DSDL_TEST=OFF \
  -DSDL_TESTS=OFF \
  -DSDL_JOYSTICK=OFF \
  -DSDL_HAPTIC=OFF \
  -DSDL_HIDAPI=OFF \
  -DSDL_SENSOR=OFF \
  -DSDL_POWER=OFF \
  -DSDL_OPENGL=OFF \
  -DSDL_OPENGLES=OFF \
  -DSDL_VULKAN=OFF \
  -DSDL_METAL=OFF \
  -DSDL_RENDER_METAL=OFF

"${CMAKE_BIN}" --build "${CMAKE_BUILD_DIR}" --target leaf_core --parallel "${BUILD_JOBS}"

DYLIB_PATH="$(find "${CMAKE_BUILD_DIR}" -maxdepth 3 -name 'libshinki_emu_whitealbum2.dylib' -type f | head -n 1 || true)"
if [[ -z "${DYLIB_PATH}" || ! -f "${DYLIB_PATH}" ]]; then
  echo "::error::[leaf] Expected libshinki_emu_whitealbum2.dylib not found under ${CMAKE_BUILD_DIR}" >&2
  exit 1
fi

FW_DIR="${VENDOR_FW_DIR}/leaf.framework"
rm -rf "${FW_DIR}"
mkdir -p "${FW_DIR}"
cp "${DYLIB_PATH}" "${FW_DIR}/leaf"
chmod 0755 "${FW_DIR}/leaf"
xcrun strip -S -x "${FW_DIR}/leaf" || true
xcrun install_name_tool -id "@rpath/leaf.framework/leaf" "${FW_DIR}/leaf"

[[ -f "${SRC_DIR}/LICENSE" ]] && cp "${SRC_DIR}/LICENSE" "${FW_DIR}/LICENSE-LEAF"
[[ -f "${SRC_DIR}/THIRD_PARTY_NOTICES.md" ]] && cp "${SRC_DIR}/THIRD_PARTY_NOTICES.md" "${FW_DIR}/THIRD_PARTY_NOTICES.md"

cat > "${FW_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>leaf</string>
    <key>CFBundleIdentifier</key>
    <string>com.lilasgal.engine.leaf</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>leaf</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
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
xcrun otool -D "${FW_DIR}/leaf" | grep -Fq "@rpath/leaf.framework/leaf"
xcrun nm -gUj "${FW_DIR}/leaf" | grep -Fqx "_shinki_emu_query"
codesign --force --timestamp=none --sign - "${FW_DIR}"

ARCHIVE_PATH="${OUT_ENGINES_DIR}/${ASSET_NAME}"
rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
tar -C "${VENDOR_FW_DIR}" -czf "${ARCHIVE_PATH}" leaf.framework
shasum -a 256 "${ARCHIVE_PATH}" | tee "${ARCHIVE_PATH}.sha256"
ls -lh "${FW_DIR}/leaf" "${ARCHIVE_PATH}"
echo "[leaf] SUCCESS: ${ARCHIVE_PATH}"
