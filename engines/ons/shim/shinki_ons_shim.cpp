// [Muse 2026-12-11] 新建，依据：docs/ONS-PLAN.md 步骤 3；接口逐字对照
// ios/LilaSGal/Engine/shinki_emu_abi_v3.h（Shinki ABI v3）。
// 状态：骨架，可在 Linux 上 g++ -fsyntax-only 单独语法检查；未定义
// LILAONS_HAVE_ONS 时不链接任何上游符号（open 返回 CORE_ERROR）。
// 上游接线点（均已在 2026-12-11 的上游检查中核实）：
//   - 入口：src/onsyuri/onscripter_main.cpp，全局 `ONScripter ons;`，
//     main() 依次调 ons.openScript() / ons.init() / ons.executeLabel()
//     （阻塞主循环）。fork 需把这段改成库入口 lilaons_run_engine()
//     （声明见下），跑在引擎线程里；不要在宿主线程调它。
//   - 画面：ONScripter 经 SDL_Window + SDL_Texture + GlesRenderer
//     （USE_GLES，renderer/gles_renderer.h）画到 GLES；CPU RGBA 帧靠桩层
//     对离屏 FBO 做 glReadPixels 回读（见 lilaons_host.h 的最小渲染路径）。
//   - 暂停：GlesRenderer 已有 pause()/resume()，CONTROL_PAUSE/RESUME 置
//     标志位，由桩层的事件泵消费。
//   - 视频：阶段 1 用上游已有的 ons.setVideoOff() 关闭（--no-video 同款）。
//   - 单实例：上游全局 ons 决定了同进程只允许一个会话；reentrant=false。
//     二次 open() 在 close() 前返回 INVALID_STATE（与 krkr2 的重入教训一致）。

#include "shinki_ons_shim.h"
#include "lilaons_host.h"

#include <atomic>
#include <cctype>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <filesystem>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

// ---------------------------------------------------------------------------
// Small helpers (ABI-exact, no host assumptions)
// ---------------------------------------------------------------------------

ShinkiEmuBytes bytes_of(const char *s) {
    ShinkiEmuBytes b;
    b.data = reinterpret_cast<const uint8_t *>(s);
    b.len = s ? std::strlen(s) : 0;
    return b;
}

void set_error(ShinkiEmuError *err, const char *code, const char *msg) {
    if (!err) return;
    std::memset(err, 0, sizeof(*err));
    if (code) {
        std::size_t n = std::strlen(code);
        if (n > sizeof(err->code) - 1) n = sizeof(err->code) - 1;
        std::memcpy(err->code, code, n);
        err->code_len = static_cast<uint32_t>(n);
    }
    if (msg) {
        std::size_t n = std::strlen(msg);
        if (n > sizeof(err->message) - 1) n = sizeof(err->message) - 1;
        std::memcpy(err->message, msg, n);
        err->message_len = static_cast<uint32_t>(n);
    }
}

std::string bytes_to_string(const ShinkiEmuBytes &b) {
    if (!b.data || b.len == 0) return std::string();
    // Bounded copy: a game path longer than 4096 bytes is rejected by open().
    std::size_t n = b.len > 4096 ? 4096 : b.len;
    return std::string(reinterpret_cast<const char *>(b.data), n);
}

const char *cstr_or_empty(const ShinkiEmuBytes &b, char *scratch, std::size_t cap) {
    if (!b.data || b.len == 0) {
        scratch[0] = '\0';
        return scratch;
    }
    std::size_t n = b.len < cap - 1 ? b.len : cap - 1;
    std::memcpy(scratch, b.data, n);
    scratch[n] = '\0';
    return scratch;
}

// ---------------------------------------------------------------------------
// Session state
// ---------------------------------------------------------------------------

struct Session {
    uint64_t session_epoch = 0;
    uint64_t context_epoch = 0;
    uint64_t output_epoch = 0;
    std::string game_path;
    std::string save_dir; // "<game_path>/savedata" until the host passes one.
    ShinkiEmuSurfaceInfo surface{};
    std::atomic<uint32_t> state{ShinkiEmuSESSION_RUNNING};
    std::atomic<bool> cancelled{false};
    std::atomic<bool> paused{false};
    ShinkiEmuError last_error{};

    // Input queue: CoreApi.input (host thread) -> engine thread's SDL pump.
    std::mutex input_mu;
    std::deque<lilaons_input_event> input_queue;

    // Frame double buffer: stub present (engine thread) -> frame() (host).
    std::mutex frame_mu;
    std::vector<uint8_t> front; // latest complete RGBA frame, top-down.
    std::vector<uint8_t> back;  // being filled by the stub, then swapped in.
    uint64_t generation = 0;    // increments on every present.
    uint64_t timestamp_ns = 0;

    std::thread engine_thread;
    bool thread_started = false;
};

// One live session per process: upstream keeps a global `ONScripter ons;`
// (onscripter_main.cpp), so a second concurrent session cannot exist.
// Guarded by g_session_mu; open() fails INVALID_STATE while one is live.
std::mutex g_session_mu;
Session *g_session = nullptr;

const ShinkiEmuDiagnostics *g_diagnostics = nullptr;

// Formats the core claims, mirroring rust/lilas-core/src/detector.rs
// (onscripter rule, 80 points). The Swift host currently reads only
// `configuration` from describe(); formats are informational + probe-
// consistent, not load-bearing.
const char *kFormats[] = {"0.txt", "00.txt", "nscript.dat", "nscr_sec.dat"};
ShinkiEmuBytes kFormatBytes[4];

void init_format_bytes() {
    for (int i = 0; i < 4; ++i) kFormatBytes[i] = bytes_of(kFormats[i]);
}

// ---------------------------------------------------------------------------
// Engine thread (step 2/3 wiring point)
// ---------------------------------------------------------------------------

#ifdef LILAONS_HAVE_ONS
// Provided by the fork's patched onscripter_main.cpp (replaces main()).
// Must construct the global `ons`, apply root/save-dir/encoding options,
// run openScript()/init()/executeLabel(), and return 0 only when the game
// exits normally. Must NOT call exit() (the host owns the process).
extern "C" int lilaons_run_engine(const char *root_path, const char *save_dir,
                                  const char *encoding);
#endif

void run_engine(Session *s) {
#ifdef LILAONS_HAVE_ONS
    int rc = lilaons_run_engine(s->game_path.c_str(), s->save_dir.c_str(), "gbk");
    if (s->cancelled.load()) {
        s->state.store(ShinkiEmuSESSION_FINISHED);
    } else if (rc != 0) {
        std::lock_guard<std::mutex> lk(s->frame_mu);
        set_error(&s->last_error, "lilaons.engine_failed",
                  "ONScripter engine thread exited with an error");
        s->state.store(ShinkiEmuSESSION_FAILED);
    } else {
        s->state.store(ShinkiEmuSESSION_FINISHED);
    }
#else
    // Skeleton build: no upstream symbols are linked, so there is nothing
    // to run. Report failure (never success) so the host cannot mistake
    // this skeleton for a working engine.
    (void)s;
    set_error(&s->last_error, "lilaons.not_linked",
              "LilaONS skeleton build: upstream ONScripter is not linked "
              "(LILAONS_HAVE_ONS undefined). Build the fork first; see "
              "docs/ONS-PLAN.md step 2-3.");
    s->state.store(ShinkiEmuSESSION_FAILED);
#endif
}

// ---------------------------------------------------------------------------
// CoreApi implementations (signatures copied from shinki_emu_abi_v3.h)
// ---------------------------------------------------------------------------

ShinkiEmuStatus core_initialize(const ShinkiEmuDiagnostics *diag,
                                ShinkiEmuError *err) {
    // Idempotent: the host may call initialize more than once; keep the
    // latest diagnostics sink. No IO, no workers here.
    g_diagnostics = diag;
    (void)err;
    return ShinkiEmuOK;
}

ShinkiEmuStatus core_describe(ShinkiEmuDescriptor *desc, ShinkiEmuError *err) {
    if (!desc) {
        set_error(err, "lilaons.invalid_argument", "describe: null descriptor");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    init_format_bytes();
    std::memset(desc, 0, sizeof(*desc));
    desc->header.size = static_cast<uint32_t>(sizeof(*desc));
    desc->header.version = ShinkiEmuABI_VERSION;
    desc->family_id = bytes_of(LILAONS_FAMILY_ID);
    desc->plugin_id = bytes_of(LILAONS_PLUGIN_ID);
    desc->version = bytes_of(LILAONS_VERSION);
    // CPU surface only. No CAP_TEXT_HOOK (no text replacement yet),
    // no CAP_RENDER_EXTENT: the raster size is the game's native size
    // (ons.getWidth()/getHeight() after init), not host-chosen.
    desc->capabilities = ShinkiEmuCAP_CPU_SURFACE;
    desc->formats = kFormatBytes;
    desc->format_count = 4;
    desc->configuration = nullptr;
    desc->configuration_count = 0;
    // TODO(step 3b): declare one enum field "ons.encoding" (sjis/gbk/utf8,
    // default gbk — upstream defaults to GBK2UTF16 when no -enc is given)
    // once the host's enum-value convention is confirmed against a shipped
    // Rust engine's describe. Until then the engine always uses gbk.
    desc->display_name = bytes_of(LILAONS_DISPLAY_NAME);
    desc->family_name = bytes_of(LILAONS_FAMILY_NAME);
    desc->render.min = {0, 0};
    desc->render.max = {0, 0};
    desc->render.default_ = {0, 0};
    desc->render.flags = 0;
    desc->render.reserved = 0;
    return ShinkiEmuOK;
}

bool is_ons_script_name(const std::string &lower) {
    return lower == "0.txt" || lower == "00.txt" || lower == "nscript.dat" ||
           lower == "nscr_sec.dat" || lower == "nscript.___" ||
           lower == "onscript.nt2" || lower == "onscript.nt3";
}

ShinkiEmuStatus core_probe(ShinkiEmuBytes game_path, ShinkiEmuProbeResult *out,
                           ShinkiEmuError *err) {
    if (!out) {
        set_error(err, "lilaons.invalid_argument", "probe: null result");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    std::memset(out, 0, sizeof(*out));
    std::string dir = bytes_to_string(game_path);
    if (dir.empty()) return ShinkiEmuNO_MATCH;
    // Probe strings borrow module storage until the next ordinary module
    // call (ABI header). The host serializes ordinary calls, so file-static
    // buffers are sufficient; never return pointers into `dir`.
    static char s_game_id[256];
    static char s_format[32];
    namespace fs = std::filesystem;
    std::error_code ec;
    if (!fs::is_directory(dir, ec)) return ShinkiEmuNO_MATCH;
    std::string matched;
    for (const auto &entry : fs::directory_iterator(dir, ec)) {
        if (ec) break;
        std::string name = entry.path().filename().string();
        std::string lower;
        lower.reserve(name.size());
        for (char c : name) {
            lower.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
        }
        if (is_ons_script_name(lower)) {
            matched = name;
            break;
        }
    }
    if (matched.empty()) return ShinkiEmuNO_MATCH;
    std::string base = fs::path(dir).filename().string();
    if (base.empty()) base = dir;
    std::snprintf(s_game_id, sizeof(s_game_id), "%s", base.c_str());
    std::snprintf(s_format, sizeof(s_format), "%s", matched.c_str());
    out->game_id = bytes_of(s_game_id);
    out->format = bytes_of(s_format);
    out->confidence_permyriad = 8000; // matches detector.rs onscripter 80.
    out->reserved = 0;
    return ShinkiEmuOK;
}

ShinkiEmuStatus core_open(const ShinkiEmuOpenRequest *req,
                          ShinkiEmuOpenResult *out, ShinkiEmuError *err) {
    if (!req || !out) {
        set_error(err, "lilaons.invalid_argument", "open: null request/result");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    if (req->header.version != ShinkiEmuABI_VERSION) {
        set_error(err, "lilaons.invalid_argument",
                  "open: unsupported ABI version in request header");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    std::string game_path = bytes_to_string(req->game_path);
    if (game_path.empty()) {
        set_error(err, "lilaons.invalid_argument", "open: empty game_path");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    std::lock_guard<std::mutex> glk(g_session_mu);
    if (g_session != nullptr) {
        // Upstream global `ons` => one session per process (see header).
        set_error(err, "lilaons.invalid_state",
                  "open: a LilaONS session is already live; close it first");
        return ShinkiEmuINVALID_STATE;
    }
    std::memset(out, 0, sizeof(*out));
    Session *s = new (std::nothrow) Session();
    if (!s) {
        set_error(err, "lilaons.capacity", "open: out of memory");
        return ShinkiEmuCAPACITY;
    }
    s->session_epoch = req->session_epoch;
    s->context_epoch = req->session_epoch;
    s->output_epoch = req->session_epoch;
    s->game_path = game_path;
    s->save_dir = game_path + "/savedata";
    // Raster size: host window when given, else a clearly-marked placeholder
    // (800x600) replaced by ons.getWidth()/getHeight() once the engine has
    // run init() — the linked build fills the real size in run_engine's
    // first present, before frame() ever reports READY.
    uint32_t w = req->window.drawable_width != 0 ? req->window.drawable_width : 800;
    uint32_t h = req->window.drawable_height != 0 ? req->window.drawable_height : 600;
    s->surface.kind = ShinkiEmuSURFACE_CPU;
    s->surface.pixel_format = ShinkiEmuPIXEL_RGBA8;
    s->surface.color = ShinkiEmuCOLOR_SRGB;
    s->surface.alpha = ShinkiEmuALPHA_OPAQUE;
    s->surface.rows = ShinkiEmuROWS_TOP_DOWN;
    s->surface.logical = {w, h};
    s->surface.raster = {w, h};
    s->surface.stride = static_cast<uint64_t>(w) * 4;
    s->front.assign(static_cast<std::size_t>(w) * h * 4, 0);
    s->back.assign(static_cast<std::size_t>(w) * h * 4, 0);
    out->session = static_cast<ShinkiEmuSession>(s);
    out->context_epoch = s->context_epoch;
    out->output_epoch = s->output_epoch;
    out->surface = s->surface;
    g_session = s;
    // The engine thread starts now; in a skeleton build it immediately
    // reports FAILED with lilaons.not_linked (see run_engine). A failed
    // open leaves a null session per the ABI, so report that here too:
    // start the thread, then check whether it already failed.
    s->engine_thread = std::thread(run_engine, s);
    s->thread_started = true;
#ifndef LILAONS_HAVE_ONS
    s->engine_thread.join();
    s->thread_started = false;
    set_error(err, "lilaons.not_linked",
              "LilaONS skeleton build: upstream ONScripter is not linked "
              "(LILAONS_HAVE_ONS undefined). Build the fork first; see "
              "docs/ONS-PLAN.md step 2-3.");
    delete s;
    g_session = nullptr;
    return ShinkiEmuCORE_ERROR;
#endif
    return ShinkiEmuOK;
}

ShinkiEmuStatus core_input(ShinkiEmuSession session,
                           const ShinkiEmuInputEvent *events, size_t count,
                           ShinkiEmuError *err) {
    if (!session) {
        set_error(err, "lilaons.invalid_argument", "input: null session");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    if (count > 0 && !events) {
        set_error(err, "lilaons.invalid_argument", "input: null events");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    Session *s = static_cast<Session *>(session);
    if (s->state.load() == ShinkiEmuSESSION_FAILED ||
        s->state.load() == ShinkiEmuSESSION_FINISHED) {
        set_error(err, "lilaons.invalid_state", "input: session is finished");
        return ShinkiEmuINVALID_STATE;
    }
    std::lock_guard<std::mutex> lk(s->input_mu);
    for (std::size_t i = 0; i < count; ++i) {
        const ShinkiEmuInputEvent &e = events[i];
        lilaons_input_event rec{};
        // Physical keys use winit code names (KeyA, Enter, Space, Escape);
        // logical keys hold UTF-8 text. The SDL stub maps these to
        // ONScripter keys (Enter/Space = advance, Escape = menu); the full
        // table lives in the stub (step 2) — the shim only queues.
        char keybuf[32];
        switch (e.kind) {
            case ShinkiEmuINPUT_KEY:
                rec.kind = LILAONS_INPUT_KEY;
                std::snprintf(rec.key, sizeof(rec.key), "%s",
                              cstr_or_empty(e.physical_key, keybuf, sizeof(keybuf)));
                rec.pressed = e.pressed != 0;
                rec.repeat = e.repeat != 0;
                break;
            case ShinkiEmuINPUT_POINTER_MOVE:
                rec.kind = LILAONS_INPUT_POINTER_MOVE;
                rec.x = e.x;
                rec.y = e.y;
                break;
            case ShinkiEmuINPUT_POINTER_BUTTON:
                rec.kind = LILAONS_INPUT_POINTER_BUTTON;
                // Coordinates are pixels in the displayed frame (ABI header);
                // the stub maps frame -> game coordinates once.
                rec.x = e.x;
                rec.y = e.y;
                rec.button = e.button; // 1 primary / 2 secondary / 3 middle.
                rec.pressed = e.pressed != 0;
                break;
            case ShinkiEmuINPUT_WHEEL:
                rec.kind = LILAONS_INPUT_WHEEL;
                rec.x = e.x; // fractional line detents, not pixels.
                rec.y = e.y;
                break;
            default:
                continue; // Unknown kinds (incl. WINDOW) are dropped, not fatal.
        }
        // Bounded queue: a flooded host must not grow memory without bound.
        // Dropping the oldest input on overflow is the conservative choice
        // for a visual novel (no input is better than OOM).
        if (s->input_queue.size() >= 256) s->input_queue.pop_front();
        s->input_queue.push_back(rec);
    }
    return ShinkiEmuOK;
}

ShinkiEmuStatus core_control(ShinkiEmuSession session, uint32_t command,
                             ShinkiEmuError *err) {
    if (!session) {
        set_error(err, "lilaons.invalid_argument", "control: null session");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    Session *s = static_cast<Session *>(session);
    switch (command) {
        case ShinkiEmuCONTROL_PAUSE:
            s->paused.store(true);
            s->state.store(ShinkiEmuSESSION_PAUSED);
            return ShinkiEmuOK;
        case ShinkiEmuCONTROL_RESUME:
            s->paused.store(false);
            s->state.store(ShinkiEmuSESSION_RUNNING);
            return ShinkiEmuOK;
        case ShinkiEmuCONTROL_RETRY:
            // No restart support yet: upstream `ons` is a global and
            // re-entering executeLabel() in-process is unproven (same class
            // of risk as krkr2's session-2 failure). The host offers End
            // only; a real retry needs the step-3 re-entry experiment.
            set_error(err, "lilaons.invalid_state",
                      "control: retry is not supported by LilaONS yet");
            return ShinkiEmuINVALID_STATE;
        default:
            set_error(err, "lilaons.invalid_argument",
                      "control: unknown command (no core-defined menu yet)");
            return ShinkiEmuINVALID_ARGUMENT;
    }
}

ShinkiEmuStatus core_state(ShinkiEmuSession session,
                           ShinkiEmuSessionState *out, ShinkiEmuError *err) {
    if (!session || !out) {
        set_error(err, "lilaons.invalid_argument", "state: null session/state");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    Session *s = static_cast<Session *>(session);
    std::memset(out, 0, sizeof(*out));
    // Report the stored state as-is: a cancelled-but-still-running session
    // is not a failure by itself — close() performs the teardown right
    // after cancel(), and run_engine records FAILED only on a real error.
    uint32_t st = s->state.load();
    out->state = st;
    out->flags = 0; // SESSION_CAN_RETRY is never set: retry unsupported.
    out->context_epoch = s->context_epoch;
    out->output_epoch = s->output_epoch;
    if (st == ShinkiEmuSESSION_FAILED) out->error = s->last_error;
    return ShinkiEmuOK;
}

void lilaons_release_noop(void *owner) {
    // The frame buffer is owned by the session's double buffer and stays
    // valid until the next present or close; the host must not free it.
    // This no-op release exists so the lease always has a callable release.
    (void)owner;
}

ShinkiEmuStatus core_frame(ShinkiEmuSession session,
                           ShinkiEmuFrameIdentity identity,
                           ShinkiEmuFrameSurface *out, ShinkiEmuError *err) {
    if (!session || !out) {
        set_error(err, "lilaons.invalid_argument", "frame: null session/frame");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    Session *s = static_cast<Session *>(session);
    std::memset(out, 0, sizeof(*out));
    out->identity = identity;
    out->info = s->surface;
    std::lock_guard<std::mutex> lk(s->frame_mu);
    // The host passes the generation it last displayed; equal means the
    // host already has this frame. Phase 1 has no producer yet, so the
    // generation never advances and this always reports UNCHANGED.
    if (s->generation == identity.generation || s->front.empty()) {
        out->state = ShinkiEmuFRAME_UNCHANGED;
        out->timestamp_ns = s->timestamp_ns;
        return ShinkiEmuOK;
    }
    out->state = ShinkiEmuFRAME_READY;
    out->identity.session_epoch = s->session_epoch;
    out->identity.output_epoch = s->output_epoch;
    out->identity.generation = s->generation;
    out->timestamp_ns = s->timestamp_ns;
    out->cpu.pixels.data = s->front.data();
    out->cpu.pixels.len = s->front.size();
    out->cpu.owner = nullptr;
    out->cpu.release = lilaons_release_noop;
    return ShinkiEmuOK;
}

void core_cancel(ShinkiEmuSession session) {
    if (!session) return;
    Session *s = static_cast<Session *>(session);
    // Nonblocking, thread-safe: only sets the flag. The engine thread
    // checks it between initialization stages and native work; close()
    // performs the actual join. Must work even after a panic/failure.
    s->cancelled.store(true);
}

ShinkiEmuStatus core_close(ShinkiEmuSession session, ShinkiEmuError *err) {
    if (!session) {
        set_error(err, "lilaons.invalid_argument", "close: null session");
        return ShinkiEmuINVALID_ARGUMENT;
    }
    Session *s = static_cast<Session *>(session);
    // close consumes the handle on every outcome and returns only after
    // all workers and callbacks end (ABI header).
    s->cancelled.store(true);
    if (s->thread_started && s->engine_thread.joinable()) {
        s->engine_thread.join();
        s->thread_started = false;
    }
    {
        std::lock_guard<std::mutex> glk(g_session_mu);
        if (g_session == s) g_session = nullptr;
    }
    delete s;
    return ShinkiEmuOK;
}

ShinkiEmuStatus core_extension(ShinkiEmuBytes name, uint32_t version,
                               const void **out) {
    if (out) *out = nullptr;
    (void)name;
    (void)version;
    // TODO(step 3b): "shinki.emu.module_owner" v1 (only if a real
    // cross-session owner is needed — upstream has a process-global `ons`,
    // so a dummy owner must never be constructed) and
    // "shinki.emu.session_menu" v1 (save/load/auto/skip items mapped to
    // ONScripter's rmenu). Until either has a real implementation, report
    // UNSUPPORTED rather than a dummy table.
    return ShinkiEmuUNSUPPORTED;
}

const ShinkiEmuCoreApi kApi = {
    {static_cast<uint32_t>(sizeof(ShinkiEmuCoreApi)), ShinkiEmuABI_VERSION},
    core_initialize,
    core_describe,
    core_probe,
    core_open,
    core_input,
    core_control,
    core_state,
    core_frame,
    core_cancel,
    core_close,
    core_extension,
};

} // namespace

extern "C" ShinkiEmuStatus shinki_emu_query(uint32_t version,
                                            const ShinkiEmuCoreApi **out_api) {
    if (!out_api) return ShinkiEmuINVALID_ARGUMENT;
    *out_api = nullptr;
    if (version != ShinkiEmuABI_VERSION) return ShinkiEmuUNSUPPORTED;
    *out_api = &kApi;
    return ShinkiEmuOK;
}

// Stub-side boundary (lilaons_host.h): the SDL stub drains the live
// session's input queue and reads its paused flag. Both are safe with no
// live session (return 0 / false) so the stub can poll before open().
extern "C" int lilaons_shim_poll_input(lilaons_input_event *out) {
    if (!out) return 0;
    std::lock_guard<std::mutex> glk(g_session_mu);
    Session *s = g_session;
    if (!s) return 0;
    std::lock_guard<std::mutex> lk(s->input_mu);
    if (s->input_queue.empty()) return 0;
    *out = s->input_queue.front();
    s->input_queue.pop_front();
    return 1;
}

extern "C" bool lilaons_shim_is_paused(void) {
    std::lock_guard<std::mutex> glk(g_session_mu);
    Session *s = g_session;
    return s ? s->paused.load() : false;
}

// ---------------------------------------------------------------------------
// Stub-side frame surface (lilaons_sdl_init_surface / present / shutdown)
// is implemented in step 2 by the SDL stub; the shim never calls it in the
// skeleton (there is no producer yet), so no definitions live here.
// ---------------------------------------------------------------------------
