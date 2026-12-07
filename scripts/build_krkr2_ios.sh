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

echo "[krkr2] Patching krkr2 C++ sources for r26 (WaitVSync/Show fix, PassThrough Show, vomOverlay RGBA->Metal, safe teardown, and full X-Ray diagnostics)..."
python3 - "${SRC_DIR}" << 'PY'
import pathlib, sys

root = pathlib.Path(sys.argv[1])

def patch_one(rel: str, replacements: list[tuple[str, str, str]]) -> None:
    p = root / rel
    txt = p.read_text(encoding="utf-8")
    for label, old, new in replacements:
        count = txt.count(old)
        if count != 1:
            raise SystemExit(f"{rel}: expected exactly 1 match for {label}, found {count}")
        txt = txt.replace(old, new, 1)
        print(f"[krkr2] Patched {rel}: {label}")
    p.write_text(txt, encoding="utf-8")

# 1. WindowIntf.cpp:
#    - Always call DrawDevice->Show() under embedded host even if WaitVSync is true
#      (UpdateVSyncThread is #if 0 and DeliverDrawDeviceShow is never called).
#    - Notify embedded host->frame_changed() AFTER DrawDevice->Show() so NativeSession::ready()
#      receives any newly allocated DrawBuffer texture before marking changed_.
#    - Log SetWaitVSync, SetDrawDeviceObject, and first 12 UpdateContent calls.
patch_one(
    "cpp/core/visual/WindowIntf.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"
#include <exception>""",
            """#include "tjsCommHead.h"
#include <exception>
#include <spdlog/spdlog.h>""",
        ),
        (
            "Log SetDrawDeviceObject",
            """        DrawDevice = tmpDrawDevice;
        DrawDevice->SetWindowInterface(const_cast<tTJSNI_BaseWindow *>(this));
        ResetDrawDevice();""",
            """        DrawDevice = tmpDrawDevice;
        DrawDevice->SetWindowInterface(const_cast<tTJSNI_BaseWindow *>(this));
        spdlog::info("SHINKI_EMU_KRKR_DBG SetDrawDeviceObject win={} dd={}",
            static_cast<const void *>(this), static_cast<const void *>(DrawDevice));
        ResetDrawDevice();""",
        ),
        (
            "Always Show() under embedded host and notify frame_changed after Show()",
            """        DrawDevice->Update();

        if(!WaitVSync)
            DrawDevice->Show();

        EndUpdate();""",
            """        DrawDevice->Update();

        const auto host = TVPGetEmbeddedSessionHost();
        if(!WaitVSync || host)
            DrawDevice->Show();

        if(host) {
            static int s_updLog = 0;
            if(s_updLog < 12) {
                ++s_updLog;
                spdlog::info("SHINKI_EMU_KRKR_DBG UpdateContent #{} win={} waitVSync={} dd={}",
                    s_updLog, static_cast<const void *>(this), WaitVSync, static_cast<const void *>(DrawDevice));
            }
            host->frame_changed(host->context, this);
        }

        EndUpdate();""",
        ),
        (
            "Log SetWaitVSync",
            """void tTJSNI_BaseWindow::SetWaitVSync(bool enable) {
    WaitVSync = enable;
    UpdateVSyncThread();
}""",
            """void tTJSNI_BaseWindow::SetWaitVSync(bool enable) {
    WaitVSync = enable;
    spdlog::info("SHINKI_EMU_KRKR_DBG SetWaitVSync win={} enable={}",
        static_cast<const void *>(this), enable);
    UpdateVSyncThread();
}""",
        ),
    ],
)

# 2. PassThroughDrawDevice.cpp:
#    - Mirror BasicDrawDevice::Show() by pushing DrawBuffer texture to form->UpdateDrawBuffer().
patch_one(
    "cpp/core/visual/impl/PassThroughDrawDevice.cpp",
    [
        (
            "Include WindowImpl, TVPWindow, and spdlog",
            """#include "WindowIntf.h"
#include "DebugIntf.h\"""",
            """#include "WindowIntf.h"
#include "WindowImpl.h"
#include "TVPWindow.h"
#include "DebugIntf.h"
#include <spdlog/spdlog.h>""",
        ),
        (
            "Forward DrawBuffer texture in PassThroughDrawDevice::Show()",
            """void tTVPPassThroughDrawDevice::Show() {
    if(Drawer) {
        // TVPDrawCursor();
        Drawer->Show();
    }
}""",
            """void tTVPPassThroughDrawDevice::Show() {
    if(Window) {
        iWindowLayer *form = Window->getForm();
        if(form && !Managers.empty()) {
            iTVPBaseBitmap *buf = Managers.back()->GetDrawBuffer();
            if(buf) {
                static int s_ptShowLog = 0;
                if(s_ptShowLog < 4) {
                    ++s_ptShowLog;
                    spdlog::info("SHINKI_EMU_KRKR_DBG PassThroughShow #{} tex={}",
                        s_ptShowLog, static_cast<const void *>(buf->GetTexture()));
                }
                form->UpdateDrawBuffer(buf->GetTexture());
            }
        }
    }
    if(Drawer) {
        // TVPDrawCursor();
        Drawer->Show();
    }
}""",
        ),
    ],
)

# 3. LayerManager.cpp:
#    - Log first 10 UpdateToDrawDevice() calls (primary visibility/opacity, child counts, update rects, DrawBuffer).
patch_one(
    "cpp/core/visual/LayerManager.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"

#include "tjsArray.h\"""",
            """#include "tjsCommHead.h"
#include <spdlog/spdlog.h>

#include "tjsArray.h\"""",
        ),
        (
            "Log first 10 UpdateToDrawDevice snapshots",
            """void tTVPLayerManager::UpdateToDrawDevice() {
    // drawdevice -> layer
    if(!Primary)
        return;
    Primary->CompleteForWindow(this);
}""",
            """void tTVPLayerManager::UpdateToDrawDevice() {
    // drawdevice -> layer
    static int s_lmLog = 0;
    if(s_lmLog < 10) {
        ++s_lmLog;
        spdlog::info(
            "SHINKI_EMU_KRKR_DBG LayerMgr::Update #{} primary={} vis={} opa={} kids={} visKids={} updRects={} drawBuf={} ({}x{})",
            s_lmLog,
            static_cast<const void *>(Primary),
            Primary ? Primary->GetVisible() : false,
            Primary ? Primary->GetOpacity() : -1,
            Primary ? static_cast<int>(Primary->GetCount()) : -1,
            Primary ? static_cast<int>(Primary->GetVisibleChildrenCount()) : -1,
            static_cast<int>(UpdateRegion.GetCount()),
            static_cast<const void *>(DrawBuffer),
            DrawBuffer ? static_cast<int>(DrawBuffer->GetWidth()) : 0,
            DrawBuffer ? static_cast<int>(DrawBuffer->GetHeight()) : 0);
    }
    if(!Primary)
        return;
    Primary->CompleteForWindow(this);
}""",
        ),
    ],
)

# 4. VideoOvlImpl.cpp:
#    - Log VideoOverlay::Open / Play / Stop / EC_COMPLETE and Open exceptions.
patch_one(
    "cpp/core/visual/impl/VideoOvlImpl.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"

#include <algorithm>""",
            """#include "tjsCommHead.h"
#include <spdlog/spdlog.h>

#include <algorithm>""",
        ),
        (
            "Log VideoOverlay::Open entry",
            """void tTJSNI_VideoOverlay::Open(const ttstr &_name) {
    // open

    // first, close
    Close();""",
            """void tTJSNI_VideoOverlay::Open(const ttstr &_name) {
    // open
    spdlog::info("SHINKI_EMU_KRKR_DBG VideoOverlay::Open name={} mode={}",
        _name.AsStdString(), static_cast<int>(Mode));

    // first, close
    Close();""",
        ),
        (
            "Log VideoOverlay::Open failure",
            """    } catch(...) {
        if(istream)
            istream->Release();
        Close();
        throw;
    }""",
            """    } catch(...) {
        spdlog::error("SHINKI_EMU_KRKR_DBG VideoOverlay::Open FAILED name={} mode={}",
            _name.AsStdString(), static_cast<int>(Mode));
        if(istream)
            istream->Release();
        Close();
        throw;
    }""",
        ),
        (
            "Log VideoOverlay::Play and Stop",
            """void tTJSNI_VideoOverlay::Play() {
    // start playing
    if(VideoOverlay) {
        VideoOverlay->Play();
        ClearWndProcMessages();
        if(Mode != vomMFEVR)
            SetStatus(ssPlay);
    }
}
//---------------------------------------------------------------------------
void tTJSNI_VideoOverlay::Stop() {
    // stop playing
    if(VideoOverlay) {
        VideoOverlay->Stop();
        ClearWndProcMessages();
        if(Mode != vomMFEVR)
            SetStatus(ssStop);
    }
}""",
            """void tTJSNI_VideoOverlay::Play() {
    // start playing
    spdlog::info("SHINKI_EMU_KRKR_DBG VideoOverlay::Play mode={} hasOvl={}",
        static_cast<int>(Mode), VideoOverlay != nullptr);
    if(VideoOverlay) {
        VideoOverlay->Play();
        ClearWndProcMessages();
        if(Mode != vomMFEVR)
            SetStatus(ssPlay);
    }
}
//---------------------------------------------------------------------------
void tTJSNI_VideoOverlay::Stop() {
    // stop playing
    spdlog::info("SHINKI_EMU_KRKR_DBG VideoOverlay::Stop mode={} hasOvl={}",
        static_cast<int>(Mode), VideoOverlay != nullptr);
    if(VideoOverlay) {
        VideoOverlay->Stop();
        ClearWndProcMessages();
        if(Mode != vomMFEVR)
            SetStatus(ssStop);
    }
}""",
        ),
        (
            "Log VideoOverlay::EC_COMPLETE",
            """                        case EC_COMPLETE:
                            if(Status == ssPlay) {""",
            """                        case EC_COMPLETE:
                            spdlog::info("SHINKI_EMU_KRKR_DBG VideoOverlay::EC_COMPLETE status={} loop={}",
                                static_cast<int>(Status), Loop);
                            if(Status == ssPlay) {""",
        ),
    ],
)

# 5. KRMoviePlayer.cpp:
#    - Under TVPGetEmbeddedSessionHost(), convert vomOverlay YUV420P frames to RGBA via sws_scale
#      and present them through the owner window's UpdateDrawBuffer() + host->frame_changed(),
#      so fullscreen/overlay movies are visible on Metal instead of disappearing into Cocos2d GL.
patch_one(
    "cpp/core/movie/ffmpeg/KRMoviePlayer.cpp",
    [
        (
            "Include EmbeddedSession, RenderManager, spdlog, unordered_map",
            """#include "cocos2d/YUVSprite.h"

extern std::thread::id TVPMainThreadID;

NS_KRMOVIE_BEGIN""",
            """#include "cocos2d/YUVSprite.h"
#include "EmbeddedSession.h"
#include "RenderManager.h"
#include <spdlog/spdlog.h>
#include <unordered_map>

extern std::thread::id TVPMainThreadID;

NS_KRMOVIE_BEGIN

static std::unordered_map<const VideoPresentOverlay *, tTJSNI_Window *> s_embeddedOverlayWin;
static std::unordered_map<const VideoPresentOverlay *, iTVPTexture2D *> s_embeddedOverlayTex;""",
        ),
        (
            "Release cached embedded RGBA video texture on ClearNode",
            """void VideoPresentOverlay::ClearNode() {
    if(m_pRootNode) {
        m_pRootNode->removeFromParent(), m_pRootNode = nullptr;
        m_pSprite = nullptr;
    }
}""",
            """void VideoPresentOverlay::ClearNode() {
    auto it = s_embeddedOverlayTex.find(this);
    if(it != s_embeddedOverlayTex.end()) {
        if(it->second) it->second->Release();
        s_embeddedOverlayTex.erase(it);
    }
    if(m_pRootNode) {
        m_pRootNode->removeFromParent(), m_pRootNode = nullptr;
        m_pSprite = nullptr;
    }
}""",
        ),
        (
            "Present vomOverlay frames via sws_scale RGBA texture under embedded host",
            """    if(!pic.rgba) {
        return;
    }
    if(!Visible) {
        m_pRootNode->setVisible(false);
        return;
    } else {
        m_pRootNode->setVisible(true);
    }""",
            """    if(!pic.rgba) {
        return;
    }
    if(const auto host = TVPGetEmbeddedSessionHost()) {
        if(!Visible) {
            if(m_pRootNode) m_pRootNode->setVisible(false);
            return;
        }
        if(pic.width > 0 && pic.height > 0 && pic.data[0] && pic.data[1] && pic.data[2]) {
            tTJSNI_Window *win = nullptr;
            auto wit = s_embeddedOverlayWin.find(this);
            if(wit != s_embeddedOverlayWin.end()) win = wit->second;
            if(!win) win = TVPWindowLayer::TVPGetActiveWindow();
            iWindowLayer *form = win ? win->getForm() : nullptr;
            if(win && form) {
                tjs_int winW = 0, winH = 0;
                if(auto dd = win->GetDrawDevice()) dd->GetSrcSize(winW, winH);
                if(winW <= 0 || winH <= 0) form->GetSize(winW, winH);
                if(winW <= 0 || winH <= 0) { winW = pic.width; winH = pic.height; }
                const tTVPRect &rc = GetBounds();
                int dstX = rc.left, dstY = rc.top, dstW = rc.get_width(), dstH = rc.get_height();
                if(dstW <= 0 || dstH <= 0) { dstX = 0; dstY = 0; dstW = winW; dstH = winH; }
                if(dstX < 0) { dstW += dstX; dstX = 0; }
                if(dstY < 0) { dstH += dstY; dstY = 0; }
                if(dstX + dstW > winW) dstW = winW - dstX;
                if(dstY + dstH > winH) dstH = winH - dstY;
                if(dstW > 0 && dstH > 0) {
                    iTVPTexture2D *&tex = s_embeddedOverlayTex[this];
                    if(!tex || static_cast<int>(tex->GetWidth()) != winW || static_cast<int>(tex->GetHeight()) != winH) {
                        if(tex) tex->Release();
                        tex = TVPGetRenderManager()->CreateTexture2D(
                            nullptr, 0, static_cast<unsigned int>(winW), static_cast<unsigned int>(winH),
                            TVPTextureFormat::RGBA);
                    }
                    if(tex) {
                        auto *dstBase = static_cast<uint8_t *>(tex->GetScanLineForWrite(0));
                        int dstPitch = tex->GetPitch();
                        if(dstBase && dstPitch >= winW * 4) {
                            if(dstX != 0 || dstY != 0 || dstW != winW || dstH != winH) {
                                memset(dstBase, 0, static_cast<size_t>(dstPitch) * static_cast<size_t>(winH));
                            }
                            img_convert_ctx = sws_getCachedContext(
                                img_convert_ctx,
                                pic.width, pic.height, AV_PIX_FMT_YUV420P,
                                dstW, dstH, AV_PIX_FMT_RGBA,
                                SWS_BILINEAR, nullptr, nullptr, nullptr);
                            if(img_convert_ctx) {
                                const uint8_t *srcData[4] = { pic.data[0], pic.data[1], pic.data[2], nullptr };
                                int srcStride[4] = { pic.width, pic.width / 2, pic.width / 2, 0 };
                                uint8_t *dstData[4] = { dstBase + dstY * dstPitch + dstX * 4, nullptr, nullptr, nullptr };
                                int dstStride[4] = { dstPitch, 0, 0, 0 };
                                sws_scale(img_convert_ctx, srcData, srcStride, 0, pic.height, dstData, dstStride);
                                static int s_mvFrameLog = 0;
                                if(s_mvFrameLog < 3) {
                                    ++s_mvFrameLog;
                                    spdlog::info("SHINKI_EMU_KRKR_DBG MoviePresent #{} src={}x{} dst=({},{},{}x{}) win={}x{}",
                                        s_mvFrameLog, pic.width, pic.height, dstX, dstY, dstW, dstH, winW, winH);
                                }
                                form->UpdateDrawBuffer(tex);
                                host->frame_changed(host->context, win);
                            }
                        }
                    }
                }
            }
        }
        return;
    }
    if(!Visible) {
        m_pRootNode->setVisible(false);
        return;
    } else {
        m_pRootNode->setVisible(true);
    }""",
        ),
        (
            "Request window redraw on VideoPresentOverlay::Stop under embedded host",
            """void KRMovie::VideoPresentOverlay::Stop() {
    if(m_pSprite)
        m_pSprite->setVisible(false);
    TVPMoviePlayer::Stop();
}""",
            """void KRMovie::VideoPresentOverlay::Stop() {
    if(m_pSprite)
        m_pSprite->setVisible(false);
    TVPMoviePlayer::Stop();
    if(TVPGetEmbeddedSessionHost()) {
        auto wit = s_embeddedOverlayWin.find(this);
        if(wit != s_embeddedOverlayWin.end() && wit->second) {
            wit->second->RequestUpdate();
        }
    }
}""",
        ),
        (
            "Track owner window in MoviePlayerOverlay and log BuildGraph/OnPlayEvent",
            """MoviePlayerOverlay::~MoviePlayerOverlay() {
    assert(std::this_thread::get_id() == TVPMainThreadID);
    delete m_pPlayer;
    m_pPlayer = nullptr;
}

void MoviePlayerOverlay::SetWindow(tTJSNI_Window *window) {
    ClearNode();
    m_pOwnerWindow = window;""",
            """MoviePlayerOverlay::~MoviePlayerOverlay() {
    assert(std::this_thread::get_id() == TVPMainThreadID);
    s_embeddedOverlayWin.erase(this);
    delete m_pPlayer;
    m_pPlayer = nullptr;
}

void MoviePlayerOverlay::SetWindow(tTJSNI_Window *window) {
    ClearNode();
    m_pOwnerWindow = window;
    s_embeddedOverlayWin[this] = window;
    spdlog::info("SHINKI_EMU_KRKR_DBG MoviePlayerOverlay::SetWindow win={}", static_cast<const void *>(window));""",
        ),
        (
            "Log MoviePlayerOverlay::BuildGraph and OnPlayEvent",
            """void MoviePlayerOverlay::BuildGraph(tTJSNI_VideoOverlay *callbackwin,
                                    IStream *stream, const tjs_char *streamname,
                                    const tjs_char *type, uint64_t size) {
    m_pCallbackWin = callbackwin;
    m_pPlayer->SetCallback([this](auto &&PH1, auto &&PH2) {
        OnPlayEvent(std::forward<decltype(PH1)>(PH1),
                    std::forward<decltype(PH2)>(PH2));
    });
    m_pPlayer->OpenFromStream(stream, streamname, type, size);
}""",
            """void MoviePlayerOverlay::BuildGraph(tTJSNI_VideoOverlay *callbackwin,
                                    IStream *stream, const tjs_char *streamname,
                                    const tjs_char *type, uint64_t size) {
    spdlog::info("SHINKI_EMU_KRKR_DBG MoviePlayerOverlay::BuildGraph size={}", size);
    m_pCallbackWin = callbackwin;
    m_pPlayer->SetCallback([this](auto &&PH1, auto &&PH2) {
        OnPlayEvent(std::forward<decltype(PH1)>(PH1),
                    std::forward<decltype(PH2)>(PH2));
    });
    m_pPlayer->OpenFromStream(stream, streamname, type, size);
}""",
        ),
        (
            "Log MoviePlayerOverlay::OnPlayEvent",
            """void MoviePlayerOverlay::OnPlayEvent(KRMovieEvent msg, void *p) {
    if(msg == KRMovieEvent::Ended) {""",
            """void MoviePlayerOverlay::OnPlayEvent(KRMovieEvent msg, void *p) {
    spdlog::info("SHINKI_EMU_KRKR_DBG MoviePlayerOverlay::OnPlayEvent msg={}", static_cast<int>(msg));
    if(msg == KRMovieEvent::Ended) {""",
        ),
    ],
)

# 6. ThreadImpl.cpp:
#    - Log ANY worker thread exception immediately instead of silently hiding it until teardown!
patch_one(
    "cpp/core/utils/impl/ThreadImpl.cpp",
    [
        (
            "Include spdlog",
            """#include <thread>
#include "tjsError.h\"""",
            """#include <thread>
#include "tjsError.h"
#include <spdlog/spdlog.h>""",
        ),
        (
            "Log background worker thread exceptions immediately",
            """    try {
        if(!_this->Terminated) _this->Execute();
    } catch(const TJS::eTJSSilent &) {
        _this->Terminated = true;
    } catch(...) {
        _this->Terminated = true;
        TVPRecordWorkerFailure(std::current_exception());
    }
    try { TVPOnThreadExited(); }
    catch(...) { TVPRecordWorkerFailure(std::current_exception()); }""",
            """    try {
        if(!_this->Terminated) _this->Execute();
    } catch(const TJS::eTJSSilent &) {
        _this->Terminated = true;
    } catch(const TJS::eTJS &e) {
        _this->Terminated = true;
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXCEPTION tjs={}", e.getMessage().AsStdString());
        TVPRecordWorkerFailure(std::current_exception());
    } catch(const std::exception &e) {
        _this->Terminated = true;
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXCEPTION std={}", e.what());
        TVPRecordWorkerFailure(std::current_exception());
    } catch(...) {
        _this->Terminated = true;
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXCEPTION unknown");
        TVPRecordWorkerFailure(std::current_exception());
    }
    try { TVPOnThreadExited(); }
    catch(const std::exception &e) {
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXIT_EXCEPTION std={}", e.what());
        TVPRecordWorkerFailure(std::current_exception());
    } catch(...) {
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXIT_EXCEPTION unknown");
        TVPRecordWorkerFailure(std::current_exception());
    }""",
        ),
    ],
)

# 7. WaveMixer.cpp:
#    - Guard null/empty OpenAL device list + fix NUL stride in Init() and log SHINKI_EMU_KRKR_AUDIO_INIT.
#    - Null-guard TVPAudioRenderer in ~tTVPSoundBuffer().
#    - Warn instead of throwing in TVPReleaseAudioRenderer() if any stream remained open, preventing session poison.
patch_one(
    "cpp/core/sound/win32/WaveMixer.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"
#include <stdexcept>""",
            """#include "tjsCommHead.h"
#include <stdexcept>
#include <spdlog/spdlog.h>""",
        ),
        (
            "Null-guard TVPAudioRenderer in ~tTVPSoundBuffer",
            """tTVPSoundBuffer::~tTVPSoundBuffer() {
    tTVPSoundBuffer::Stop();
    TVPAudioRenderer->ReleaseStream(this);
    DestroyTVPAudioConverter(_cvt);
}""",
            """tTVPSoundBuffer::~tTVPSoundBuffer() {
    tTVPSoundBuffer::Stop();
    if(TVPAudioRenderer) TVPAudioRenderer->ReleaseStream(this);
    DestroyTVPAudioConverter(_cvt);
}""",
        ),
        (
            "Guard empty OpenAL device enumeration and log Init result",
            """    bool Init() override {
        ALboolean enumeration =
            alcIsExtensionPresent(nullptr, "ALC_ENUMERATION_EXT");
        if(enumeration == AL_FALSE) {
            // enumeration not supported
            _device = alcOpenDevice(nullptr);
        } else {
            // enumeration supported
            const ALCchar *devices =
                alcGetString(nullptr, ALC_DEVICE_SPECIFIER);
            std::vector<std::string> alldev;
            ttstr log(TJS_W("(info) Sound Driver/Device found : "));
            while(*devices) {
                TVPAddImportantLog(log + devices);
                alldev.emplace_back(devices);
                devices += alldev.back().length();
            }
            _device = alcOpenDevice(alldev[0].c_str());
        }
        if(!_device)
            return false;

        _context = alcCreateContext(_device, nullptr);
        alcMakeContextCurrent(_context);

        return true;
    }""",
            """    bool Init() override {
        ALboolean enumeration =
            alcIsExtensionPresent(nullptr, "ALC_ENUMERATION_EXT");
        size_t devCount = 0;
        if(enumeration == AL_FALSE) {
            // enumeration not supported
            _device = alcOpenDevice(nullptr);
        } else {
            // enumeration supported
            const ALCchar *devices =
                alcGetString(nullptr, ALC_DEVICE_SPECIFIER);
            std::vector<std::string> alldev;
            ttstr log(TJS_W("(info) Sound Driver/Device found : "));
            if(devices) {
                while(*devices) {
                    TVPAddImportantLog(log + devices);
                    alldev.emplace_back(devices);
                    devices += alldev.back().length() + 1;
                }
            }
            devCount = alldev.size();
            _device = alldev.empty() ? alcOpenDevice(nullptr) : alcOpenDevice(alldev[0].c_str());
        }
        if(!_device) {
            spdlog::error("SHINKI_EMU_KRKR_AUDIO_INIT FAILED enum={} devCount={}", enumeration != AL_FALSE, devCount);
            return false;
        }

        _context = alcCreateContext(_device, nullptr);
        alcMakeContextCurrent(_context);
        spdlog::info("SHINKI_EMU_KRKR_AUDIO_INIT OK enum={} devCount={} ctx={}",
            enumeration != AL_FALSE, devCount, static_cast<const void *>(_context));

        return _context != nullptr;
    }""",
        ),
        (
            "Avoid poisoning session when releasing audio renderer with lingering streams",
            """void TVPReleaseAudioRenderer() {
    if(!TVPAudioRenderer) return;
    if(TVPAudioRenderer->HasStreams()) throw std::runtime_error("KrKr2 audio renderer still owns streams");
    delete TVPAudioRenderer;
    TVPAudioRenderer = nullptr;
}""",
            """void TVPReleaseAudioRenderer() {
    if(!TVPAudioRenderer) return;
    if(TVPAudioRenderer->HasStreams()) {
        spdlog::warn("SHINKI_EMU_KRKR_AUDIO_RELEASE_LEAKED_STREAMS releasing renderer safely");
    }
    delete TVPAudioRenderer;
    TVPAudioRenderer = nullptr;
}""",
        ),
    ],
)

# 8. WaveIntf.cpp:
#    - Log first 10 TVPCreateWaveDecoder calls + any format lookup failure.
patch_one(
    "cpp/core/sound/WaveIntf.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"

#include <algorithm>""",
            """#include "tjsCommHead.h"
#include <spdlog/spdlog.h>

#include <algorithm>""",
        ),
        (
            "Log TVPCreateWaveDecoder calls and failures",
            """    for(; i >= 0; i--) {
        tTVPWaveDecoder *decoder;
        decoder = TVPWaveDecoderManager.Creators[i]->Create(storagename, ext);
        if(decoder)
            return decoder;
    }

    TVPThrowExceptionMessage(TVPUnknownWaveFormat, storagename);""",
            """    for(; i >= 0; i--) {
        tTVPWaveDecoder *decoder;
        decoder = TVPWaveDecoderManager.Creators[i]->Create(storagename, ext);
        if(decoder) {
            static int s_waveDecLog = 0;
            if(s_waveDecLog < 10) {
                ++s_waveDecLog;
                spdlog::info("SHINKI_EMU_KRKR_DBG WaveDecoder #{} OK storage={} ext={} creatorIdx={}",
                    s_waveDecLog, storagename.AsStdString(), ext.AsStdString(), i);
            }
            return decoder;
        }
    }

    spdlog::error("SHINKI_EMU_KRKR_DBG WaveDecoder UNKNOWN storage={} ext={} creators={}",
        storagename.AsStdString(), ext.AsStdString(), TVPWaveDecoderManager.Creators.size());
    TVPThrowExceptionMessage(TVPUnknownWaveFormat, storagename);""",
        ),
    ],
)

# 9. ScriptMgnIntf.cpp:
#    - Log patch.tjs / startup.tjs / AfterStartup.tjs execution & errors.
patch_one(
    "cpp/core/base/ScriptMgnIntf.cpp",
    [
        (
            "Log patch.tjs execution and errors",
            """        ttstr patch = TVPGetAppPath() + "patch.tjs";
        if(TVPIsExistentStorageNoSearch(patch))
            TVPExecuteStorage(patch);""",
            """        ttstr patch = TVPGetAppPath() + "patch.tjs";
        const bool hasPatch = TVPIsExistentStorageNoSearch(patch);
        spdlog::info("SHINKI_EMU_KRKR_DBG patch.tjs exists={} path={}", hasPatch, patch.AsStdString());
        if(hasPatch)
            TVPExecuteStorage(patch);""",
        ),
        (
            "Log patch.tjs error before modal",
            """    if(!strPatchError.IsEmpty()) {
        ttstr msg =""",
            """    if(!strPatchError.IsEmpty()) {
        spdlog::error("SHINKI_EMU_KRKR_DBG patch.tjs error={}", strPatchError.AsStdString());
        ttstr msg =""",
        ),
        (
            "Log startup.tjs fallback and AfterStartup.tjs",
            """        } catch(...) {
            if(!TVPIsExistentStorage(TJS_W("system/Initialize.tjs"))) {
                throw;
            }
        }
        if(!TVPStartupSuccess) {
            // try direct execute initialize.tjs to compatible for
            // some patch
            TVPExecuteStorage(TJS_W("system/Initialize.tjs"));
            TVPStartupSuccess = true;
        }
        spdlog::info("Startup script ended.");
        try {
            ttstr patch = TVPGetAppPath() + "AfterStartup.tjs";
            if(TVPIsExistentStorageNoSearch(patch))
                TVPExecuteStorage(patch);
        } catch(...) {
        }""",
            """        } catch(...) {
            spdlog::warn("SHINKI_EMU_KRKR_DBG startup.tjs threw; checking system/Initialize.tjs fallback");
            if(!TVPIsExistentStorage(TJS_W("system/Initialize.tjs"))) {
                throw;
            }
        }
        if(!TVPStartupSuccess) {
            // try direct execute initialize.tjs to compatible for
            // some patch
            spdlog::info("SHINKI_EMU_KRKR_DBG executing fallback system/Initialize.tjs");
            TVPExecuteStorage(TJS_W("system/Initialize.tjs"));
            TVPStartupSuccess = true;
        }
        spdlog::info("Startup script ended.");
        try {
            ttstr patch = TVPGetAppPath() + "AfterStartup.tjs";
            const bool hasAfter = TVPIsExistentStorageNoSearch(patch);
            spdlog::info("SHINKI_EMU_KRKR_DBG AfterStartup.tjs exists={}", hasAfter);
            if(hasAfter)
                TVPExecuteStorage(patch);
        } catch(...) {
            spdlog::warn("SHINKI_EMU_KRKR_DBG AfterStartup.tjs threw");
        }""",
        ),
    ],
)

# 10. Application.cpp:
#     - Log every ShowException() text (with full TJS trace) and silent aborts.
patch_one(
    "cpp/core/environ/Application.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"

#include <algorithm>""",
            """#include "tjsCommHead.h"
#include <spdlog/spdlog.h>

#include <algorithm>""",
        ),
        (
            "Log ShowException text",
            """void tTVPApplication::ShowException(const ttstr &e) {
    TVPShowSimpleMessageBox(e, TVPGetErrorDialogTitle());""",
            """void tTVPApplication::ShowException(const ttstr &e) {
    spdlog::error("SHINKI_EMU_KRKR_APP_EXCEPTION {}", e.AsStdString());
    TVPShowSimpleMessageBox(e, TVPGetErrorDialogTitle());""",
        ),
        (
            "Log silent abort in StartApplication",
            """    } catch(const EAbort &) {
    } catch(const TJS::eTJSSilent &) {
        return false;
        // nothing to do""",
            """    } catch(const EAbort &) {
        spdlog::warn("SHINKI_EMU_KRKR_DBG StartApplication caught EAbort");
    } catch(const TJS::eTJSSilent &) {
        spdlog::warn("SHINKI_EMU_KRKR_DBG StartApplication caught eTJSSilent");
        return false;
        // nothing to do""",
        ),
    ],
)

# 11. MainScene.cpp:
#     - Skip built-in cocos2d _gameMenu overlay in embedded Shinki mode + null-guard toggles.
#     - Use pWin->SetVisible(true) (capital S) in doStartup() so _currentWindowLayer is guaranteed set.
#     - Log doStartup completion and first 8 pointer button events.
patch_one(
    "cpp/core/environ/cocos2d/MainScene.cpp",
    [
        (
            "Skip _gameMenu in KRKR2_SHINKI_EMU mode",
            """    GLubyte handlerOpacity =
        pGlobalCfgMgr->GetValue<float>("menu_handler_opa", 0.15f) * 255;
    _gameMenu = TVPGameMainMenu::create(handlerOpacity);
    GameNode->addChild(_gameMenu, GAME_MENU_ORDER);
    _gameMenu->shrinkWithTime(1);""",
            """#if !defined(KRKR2_SHINKI_EMU)
    GLubyte handlerOpacity =
        pGlobalCfgMgr->GetValue<float>("menu_handler_opa", 0.15f) * 255;
    _gameMenu = TVPGameMainMenu::create(handlerOpacity);
    GameNode->addChild(_gameMenu, GAME_MENU_ORDER);
    _gameMenu->shrinkWithTime(1);
#endif""",
        ),
        (
            "Use SetVisible(true) in doStartup so _currentWindowLayer is initialized",
            """    TVPWindowLayer *pWin = TVPWindowLayer::_lastWindowLayer;
    while(pWin) {
        pWin->setVisible(true);
        pWin = pWin->_prevWindow;
    }""",
            """    TVPWindowLayer *pWin = TVPWindowLayer::_lastWindowLayer;
    while(pWin) {
        pWin->SetVisible(true);
        pWin = pWin->_prevWindow;
    }
    spdlog::info("SHINKI_EMU_KRKR_DBG doStartup done activeWin={} lastWinLayer={}",
        static_cast<const void *>(TVPWindowLayer::TVPGetActiveWindow()),
        static_cast<const void *>(TVPWindowLayer::_lastWindowLayer));""",
        ),
        (
            "Null-guard _gameMenu hide",
            """            _gameMenu->setVisible(false);""",
            """            if(_gameMenu)
                _gameMenu->setVisible(false);""",
        ),
        (
            "Null-guard _gameMenu show",
            """            _gameMenu->setVisible(true);""",
            """            if(_gameMenu)
                _gameMenu->setVisible(true);""",
        ),
        (
            "Log first 8 pointer button events",
            """void TVPDispatchWindowPointerButton(int button, bool pressed, float x, float y, bool cancelled) {
    if(button < mbLeft || button > mbX2) return;
    auto window = TVPWindowLayer::TVPGetActiveWindow();""",
            """void TVPDispatchWindowPointerButton(int button, bool pressed, float x, float y, bool cancelled) {
    if(button < mbLeft || button > mbX2) return;
    auto window = TVPWindowLayer::TVPGetActiveWindow();
    static int s_ptrLog = 0;
    if(s_ptrLog < 8) {
        ++s_ptrLog;
        spdlog::info("SHINKI_EMU_KRKR_DBG PointerBtn #{} btn={} pressed={} x={:.1f} y={:.1f} cancel={} activeWin={}",
            s_ptrLog, button, pressed, x, y, cancelled, static_cast<const void *>(window));
    }""",
        ),
    ],
)

# 12. TVPWindow.cpp:
#     - Skip redundant cocos2d DrawSprite GL texture upload in embedded host mode.
patch_one(
    "cpp/core/environ/impl/TVPWindow.cpp",
    [
        (
            "Skip redundant cocos2d DrawSprite upload under embedded host",
            """    if(const auto host = TVPGetEmbeddedSessionHost())
        host->frame_ready(host->context, tjsNativeInstance, tex, LayerWidth, LayerHeight);""",
            """    if(const auto host = TVPGetEmbeddedSessionHost()) {
        host->frame_ready(host->context, tjsNativeInstance, tex, LayerWidth, LayerHeight);
        return;
    }""",
        ),
    ],
)

# 13. NativeSession.cpp:
#     - Switch embedded iOS renderer to krkr2's built-in NEON software renderer ("software").
#     - Mark changed_ immediately when frame_changed fires with a bound texture; log first 4 ready() binds.
#     - Add 4-point lightweight heartbeat at 2s / 5s / 10s / 20s in advance().
#     - Clear TJSExecutionCancelled BEFORE TVPSystemUninit(), run Cocos2d unschedule/clear_scene
#       BEFORE TVPReleaseAudioRenderer(), and log exact TJS/std exception messages on shutdown errors.
patch_one(
    "shinki/native/NativeSession.cpp",
    [
        (
            "Include tjsError.h and heartbeat state",
            """#include "tjs2/tjsExecutionControl.h"
#include <spdlog/spdlog.h>""",
            """#include "tjs2/tjsExecutionControl.h"
#include "tjs2/tjsError.h"
#include <spdlog/spdlog.h>""",
        ),
        (
            "Select built-in software renderer for CPU->Metal presentation",
            """NativeSession::NativeSession(const ShinkiKrkrBootOptions &options)
    : callbacks_(options.callbacks),
      host_{this, "opengl", changed, ready, exit, fullscreen, caption} {}""",
            """static std::uint64_t s_hbTicks = 0;
static std::uint64_t s_hbElapsedNs = 0;
static int s_hbStage = 0;

NativeSession::NativeSession(const ShinkiKrkrBootOptions &options)
    : callbacks_(options.callbacks),
      host_{this, "software", changed, ready, exit, fullscreen, caption} {}""",
        ),
        (
            "Propagate frame_changed directly when texture is already bound and log ready() texture binds",
            """void NativeSession::changed(void *context, tTJSNI_BaseWindow *window) {
    auto &self = *static_cast<NativeSession *>(context);
    if(!self.window_ || self.window_ == window) self.dirty_ = true;
}
void NativeSession::ready(void *context, tTJSNI_BaseWindow *window, iTVPTexture2D *texture,
                          unsigned int width, unsigned int height) {
    auto &self = *static_cast<NativeSession *>(context);
    // Follow the original active game window, not the Cocos selector or UI.
    if(auto active = TVPGetCurrentWindowNative(); active && window != active) return;
    if(self.texture_ != texture) {
        texture->AddRef();
        if(self.texture_) self.texture_->Release();
        self.texture_ = texture;
        self.dirty_ = true;
    }""",
            """void NativeSession::changed(void *context, tTJSNI_BaseWindow *window) {
    auto &self = *static_cast<NativeSession *>(context);
    if(!self.window_ || self.window_ == window) {
        self.dirty_ = true;
        if(self.texture_) self.changed_ = true;
    }
}
void NativeSession::ready(void *context, tTJSNI_BaseWindow *window, iTVPTexture2D *texture,
                          unsigned int width, unsigned int height) {
    auto &self = *static_cast<NativeSession *>(context);
    // Follow the original active game window, not the Cocos selector or UI.
    if(auto active = TVPGetCurrentWindowNative(); active && window != active) return;
    if(self.texture_ != texture) {
        texture->AddRef();
        if(self.texture_) self.texture_->Release();
        self.texture_ = texture;
        self.dirty_ = true;
        static int s_readyBindLog = 0;
        if(s_readyBindLog < 6) {
            ++s_readyBindLog;
            spdlog::info("SHINKI_EMU_KRKR_DBG NativeSession::ready bind #{} tex={} logical={}x{} texSize={}x{}",
                s_readyBindLog, static_cast<const void *>(texture), width, height,
                texture->GetWidth(), texture->GetHeight());
        }
    }""",
        ),
        (
            "Allow software renderer, reset heartbeat, and log active RenderManager name",
            """    if(TVPGetRenderManager()->IsSoftware()) throw std::runtime_error("SHINKI_EMU_KRKR_NATIVE_GPU_REQUIRED");
    const auto info = frame_info();
    spdlog::info("SHINKI_EMU_KRKR_NATIVE_READY raster={}x{} stage={}x{} stride={} focused={} renderer={}",
        info.width, info.height, info.logical_width, info.logical_height, info.stride,
        ::Application->GetActivating(), reinterpret_cast<const char *>(glGetString(GL_RENDERER)));""",
            """    s_hbTicks = 0;
    s_hbElapsedNs = 0;
    s_hbStage = 0;
    const auto info = frame_info();
    const char *rm_name = TVPGetRenderManager()->GetName();
    spdlog::info("SHINKI_EMU_KRKR_NATIVE_READY raster={}x{} stage={}x{} stride={} focused={} renderer={}",
        info.width, info.height, info.logical_width, info.logical_height, info.stride,
        ::Application->GetActivating(), rm_name ? rm_name : "unknown");""",
        ),
        (
            "Add 4-point lightweight heartbeat in NativeSession::advance()",
            """    ShinkiKrkrAdvanceResult result{};
    result.state = exited_ ? 2 : 0;
    result.exit_code = exit_code_;
    result.reset_clock = input_.take_reset_clock();
    result.frame_changed = changed_ && !exited_;
    return result;""",
            """    ++s_hbTicks;
    s_hbElapsedNs += elapsed;
    static constexpr std::uint64_t kHbTargetsNs[4] = {
        2000000000ULL, 5000000000ULL, 10000000000ULL, 20000000000ULL
    };
    if(s_hbStage < 4 && s_hbElapsedNs >= kHbTargetsNs[s_hbStage]) {
        ++s_hbStage;
        unsigned int drawCount = 0;
        std::uint64_t vmemBytes = 0;
        if(auto rm = TVPGetRenderManager()) rm->GetRenderStat(drawCount, vmemBytes);
        spdlog::info(
            "SHINKI_EMU_KRKR_HEARTBEAT t={:.1f}s ticks={} activeWin={} winCount={} drawCount={} vmemKB={} dirty={} changed={} suspended={}",
            static_cast<double>(s_hbElapsedNs) / 1e9,
            s_hbTicks,
            static_cast<const void *>(TVPGetCurrentWindowNative()),
            TVPGetWindowCount(),
            drawCount,
            vmemBytes >> 10,
            dirty_,
            changed_,
            input_.suspended());
    }
    ShinkiKrkrAdvanceResult result{};
    result.state = exited_ ? 2 : 0;
    result.exit_code = exit_code_;
    result.reset_clock = input_.take_reset_clock();
    result.frame_changed = changed_ && !exited_;
    return result;""",
        ),
        (
            "Fix shutdown ordering (clear Cocos2d scene before releasing audio) and log exact TJS/std exceptions",
            """    std::exception_ptr failure;
    const auto cleanup = [&](auto &&call) {
        try { call(); } catch(...) { if(!failure) failure = std::current_exception(); }
    };
    if(texture_) { cleanup([&] { texture_->Release(); }); texture_ = nullptr; }
    if(installed_ && !TVPSystemUninitCalled) cleanup([] { TVPSystemUninit(); });
    if(installed_) cleanup([] { delete Application; Application = nullptr; });
    cleanup([] { TVPReleaseAudioRenderer(); });
    if(launched_) {
        auto director = cocos2d::Director::getInstance();
        cleanup([&] { director->getScheduler()->unscheduleAll(); });
        cleanup([&] {
            if(auto scene = director->getRunningScene()) scene->removeAllChildrenWithCleanup(true);
        });
        cleanup([] { TVPUninitUIExtension(); });
        cleanup([] { cocos2d::PoolManager::getInstance()->getCurrentPool()->clear(); });
        cleanup([] { iTVPTexture2D::RecycleProcess(); });
        cleanup([] { TVPReleaseRenderManagers(); });
    }
    if(launched_) cleanup([] {
        auto director = cocos2d::Director::getInstance();
        director->end();
        director->mainLoop(0);
    });
    app_.reset();
    modal_.reset();
    TJS::TJSExecutionCancelled = nullptr;
    TJS::TJSExecutionCancellationContext = nullptr;""",
            """    // Disable TJS execution cancellation before uninit so script finalizers
    // can release WaveSoundBuffer streams and native objects cleanly.
    TJS::TJSExecutionCancelled = nullptr;
    TJS::TJSExecutionCancellationContext = nullptr;
    std::exception_ptr failure;
    const auto cleanup = [&](const char *step, auto &&call) {
        try {
            call();
        } catch(const TJS::eTJS &ex) {
            spdlog::error("SHINKI_EMU_KRKR_NATIVE_SHUTDOWN_FAILED step={} tjs={}", step, ex.getMessage().AsStdString());
            if(!failure) failure = std::current_exception();
        } catch(const std::exception &ex) {
            spdlog::error("SHINKI_EMU_KRKR_NATIVE_SHUTDOWN_FAILED step={} err={}", step, ex.what());
            if(!failure) failure = std::current_exception();
        } catch(...) {
            spdlog::error("SHINKI_EMU_KRKR_NATIVE_SHUTDOWN_FAILED step={} err=unknown", step);
            if(!failure) failure = std::current_exception();
        }
    };
    if(texture_) { cleanup("texture_release", [&] { texture_->Release(); }); texture_ = nullptr; }
    if(installed_ && !TVPSystemUninitCalled) cleanup("system_uninit", [] { TVPSystemUninit(); });
    if(installed_) cleanup("delete_application", [] { delete Application; Application = nullptr; });
    if(launched_) {
        auto director = cocos2d::Director::getInstance();
        cleanup("unschedule_all", [&] { director->getScheduler()->unscheduleAll(); });
        cleanup("clear_scene", [&] {
            if(auto scene = director->getRunningScene()) scene->removeAllChildrenWithCleanup(true);
        });
    }
    cleanup("release_audio", [] { TVPReleaseAudioRenderer(); });
    if(launched_) {
        cleanup("uninit_ui_ext", [] { TVPUninitUIExtension(); });
        cleanup("clear_pool", [] { cocos2d::PoolManager::getInstance()->getCurrentPool()->clear(); });
        cleanup("recycle_textures", [] { iTVPTexture2D::RecycleProcess(); });
        cleanup("release_render_managers", [] { TVPReleaseRenderManagers(); });
    }
    if(launched_) cleanup("director_end", [] {
        auto director = cocos2d::Director::getInstance();
        director->end();
        director->mainLoop(0);
    });
    app_.reset();
    modal_.reset();""",
        ),
    ],
)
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
