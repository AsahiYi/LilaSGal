// [Muse 2026-12-11] 新建，依据：docs/ONS-PLAN.md 步骤 3；接口逐字对照
// ios/LilaSGal/Engine/shinki_emu_abi_v3.h（Shinki ABI v3）。
// [Muse 2026-12-11] 帧/输入接线完成：shim 扮演上游 libretro 端口的
// frontend（src/onsyuri_libretro/libretro.cpp 已有完整的 SDL 桩驱动
// SDL_libretro.c：引擎在自己的 SDL 线程跑 executeLabel()，frontend 每帧
// 调 retro_run() 泵输入、经 video 回调拿 XRGB8888 帧缓冲）。因此不需要
// 原设计的 GLES FBO + glReadPixels 回读：video 回调直接把帧拷进双缓冲
// （XRGB8888 小端内存布局即 BGRA8，宿主支持 BGRA8 直通，零转换）。
// 关键上游事实（2026-12-11 源码核实）：
//   - endCommand() 与多条错误路径直接 exit()，会杀掉整个 App。构建时
//     上游 C++ 以 -Dexit=lilaons_exit 编译，lilaons_exit 记录退出码后
//     抛 C++ 异常；libretro.cpp 的 game_main 经构建脚本打补丁 catch
//     全部异常并调 lilaons_note_engine_thread_done()（见 MODIFICATIONS.md）。
//   - 字体：引擎读游戏目录下的 default.ttf（FONT_FILE），无 fontconfig
//     回退时缺字体则文字画不出来；多数 ONS 游戏自带该文件。
//   - 单实例：上游全局 ons 决定了同进程只允许一个会话；二次 open()
//     在 close() 前返回 INVALID_STATE。close 后重开是否可靠以冒烟实测为准。
// 未定义 LILAONS_HAVE_ONS 时不链接任何上游符号（open 返回 CORE_ERROR），
// 可在 Linux 上 g++ -fsyntax-only 单独语法检查。

#include "shinki_ons_shim.h"
#include "lilaons_host.h"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <filesystem>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#ifdef LILAONS_HAVE_ONS
#if defined(__APPLE__)
#include <AudioToolbox/AudioToolbox.h>
#endif
// Upstream libretro core API (src/onsyuri_libretro/libretro.h). The shim
// is the frontend: it owns the callbacks and the retro_run() pump thread.
#include "libretro.h"
extern "C" void SDL_SetMainReady(void);
#endif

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

using FrameBuffer = std::shared_ptr<std::vector<uint8_t>>;

struct Session {
    uint64_t session_epoch = 0;
    uint64_t context_epoch = 0;
    uint64_t output_epoch = 0;
    std::string game_path;
    std::string save_dir; // "<game_path>/savedata" until the host passes one.
    std::string script_encoding = "GBK"; // "GBK" | "SHIFTJIS" | "UTF-8"
    ShinkiEmuSurfaceInfo surface{};
    std::atomic<uint32_t> state{ShinkiEmuSESSION_RUNNING};
    std::atomic<bool> cancelled{false};
    std::atomic<bool> paused{false};
    ShinkiEmuError last_error{};

    // Input queue: CoreApi.input (host thread) -> engine thread's SDL pump.
    std::mutex input_mu;
    std::deque<lilaons_input_event> input_queue;

    // Frame buffer ring: stub present (engine thread) -> frame() lease (host).
    std::mutex frame_mu;
    FrameBuffer front; // latest complete BGRA8 frame, leased via shared_ptr.
    FrameBuffer back;  // next write target when unleased.
    FrameBuffer spare; // third buffer so an in-flight host lease never reallocates.
    uint64_t generation = 0;    // increments on every present.
    uint64_t timestamp_ns = 0;

    std::thread engine_thread;
    bool thread_started = false;

    // [Muse 2026-12-11] libretro frontend state (engine thread is the
    // upstream SDL thread; engine_thread above is the frontend pump).
    std::atomic<bool> engine_thread_done{false};
    std::atomic<int> engine_exit_code{-999}; // -999 = no exit() seen.
    std::mutex ptr_mu;
    double ptr_x = 0; // game pixels (displayed-frame pixels == game size).
    double ptr_y = 0;
    int ptr_pressed = 0; // 0 none / 1 primary / 2 secondary.
#ifdef LILAONS_HAVE_ONS
    retro_keyboard_event_t keyboard_cb = nullptr;
#endif

    // [Muse 2026-12-11] ONS audio output + diagnostics counters. The
    // upstream SDL_mixer/SDL_libretro path already mixes BGM/voice/SE to
    // 44100 Hz int16 interleaved stereo; the shim only has to play it.
    std::atomic<bool> first_frame_logged{false};
    std::atomic<bool> first_input_logged{false};
    std::mutex audio_mu;       // queue lifecycle (start/pause/resume/stop)
    std::mutex audio_ring_mu;  // producer (frontend) vs AudioQueue callback
    std::vector<int16_t> audio_ring; // interleaved stereo samples
    std::size_t audio_read = 0;      // frame index
    std::size_t audio_write = 0;     // frame index
    std::size_t audio_count = 0;     // frames currently buffered
    std::atomic<bool> audio_accepting{false};
    std::atomic<bool> audio_stopping{false};
    std::atomic<int> audio_callbacks_in_flight{0};
    std::atomic<bool> audio_queue_running{false};
    std::atomic<bool> audio_primed{false};
    std::atomic<uint64_t> audio_prime_silence_frames{0};
    std::atomic<uint64_t> pump_runs{0};
    std::atomic<uint64_t> pump_run_us_total{0};
    std::atomic<uint64_t> pump_run_us_max{0};
    std::atomic<uint64_t> pump_late_frames{0};
    std::atomic<uint64_t> audio_batches{0};
    std::atomic<uint64_t> audio_received_frames{0};
    std::atomic<uint64_t> audio_received_samples{0};
    std::atomic<uint64_t> audio_nonzero_samples{0};
    std::atomic<uint64_t> audio_peak{0};
    std::atomic<uint64_t> audio_rendered_frames{0};
    std::atomic<uint64_t> audio_rendered_nonzero_samples{0};
    std::atomic<uint64_t> audio_underrun_frames{0};
    std::atomic<uint64_t> audio_dropped_frames{0};
    std::atomic<uint64_t> audio_enqueue_errors{0};
#if defined(LILAONS_HAVE_ONS) && defined(__APPLE__)
    AudioQueueRef audio_queue = nullptr;
#endif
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

// [Muse 2026-12-11] ONS diagnostics through the same Shinki sink krkr
// uses, so lines land in the host last_launch.log as [INFO][ons] ....
// The SHINKI_EMU_ONS_ prefix also marks them important to the host sink.
void emit_ons_log(uint32_t level, const char *event, const std::string &message) {
    const ShinkiEmuDiagnostics *diag = g_diagnostics;
    if (!diag || !diag->emit) return;
    ShinkiEmuLogRecord rec{};
    rec.level = level;
    rec.target = bytes_of("ons");
    rec.event = bytes_of(event ? event : "");
    rec.message = bytes_of(message.c_str());
    diag->emit(diag->context, &rec);
}

void ons_logf(uint32_t level, const char *event, const char *fmt, ...) {
    char buf[1024];
    va_list va;
    va_start(va, fmt);
    std::vsnprintf(buf, sizeof(buf), fmt, va);
    va_end(va);
    emit_ons_log(level, event, buf);
}

#ifdef LILAONS_HAVE_ONS
constexpr uint32_t kAudioSampleRate = 44100;
constexpr std::size_t kAudioRingFrames = 44100; // 1 second
// [Muse 2026-12-11] 0.2.7 anti-stutter: smaller output chunks halve the
// silence quantum on a partial buffer; priming keeps ~186 ms of headroom
// before audible output starts (and after a drain) so producer jitter is
// absorbed by the ring instead of becoming repeated audible gaps.
constexpr UInt32 kAudioBufferFrames = 1024;
constexpr int kAudioBufferCount = 6;
constexpr std::size_t kAudioPrimeFrames = 8192;
constexpr std::size_t kAudioReprimeFrames = 1024;

std::string audio_stats_string(Session *s, const char *tag) {
    uint64_t samples = s->audio_received_samples.load();
    uint64_t nonzero = s->audio_nonzero_samples.load();
    double ratio = samples ? (100.0 * static_cast<double>(nonzero) /
                              static_cast<double>(samples)) : 0.0;
    std::size_t buffered = 0;
    {
        std::lock_guard<std::mutex> lk(s->audio_ring_mu);
        buffered = s->audio_count;
    }
    char buf[900];
    std::snprintf(buf, sizeof(buf),
                  "SHINKI_EMU_ONS_AUDIO_STATS tag=%s batches=%llu "
                  "received_frames=%llu nonzero_ratio=%.2f%% peak=%llu "
                  "rendered_frames=%llu rendered_nonzero_samples=%llu "
                  "underrun_frames=%llu dropped_frames=%llu "
                  "enqueue_errors=%llu queue_running=%d buffered_frames=%zu "
                  "primed=%d prime_silence_frames=%llu pump_runs=%llu "
                  "pump_avg_us=%llu pump_max_us=%llu pump_late_frames=%llu",
                  tag,
                  static_cast<unsigned long long>(s->audio_batches.load()),
                  static_cast<unsigned long long>(s->audio_received_frames.load()),
                  ratio,
                  static_cast<unsigned long long>(s->audio_peak.load()),
                  static_cast<unsigned long long>(s->audio_rendered_frames.load()),
                  static_cast<unsigned long long>(s->audio_rendered_nonzero_samples.load()),
                  static_cast<unsigned long long>(s->audio_underrun_frames.load()),
                  static_cast<unsigned long long>(s->audio_dropped_frames.load()),
                  static_cast<unsigned long long>(s->audio_enqueue_errors.load()),
                  s->audio_queue_running.load() ? 1 : 0, buffered,
                  s->audio_primed.load() ? 1 : 0,
                  static_cast<unsigned long long>(
                      s->audio_prime_silence_frames.load()),
                  static_cast<unsigned long long>(s->pump_runs.load()),
                  static_cast<unsigned long long>(
                      s->pump_runs.load()
                          ? s->pump_run_us_total.load() / s->pump_runs.load()
                          : 0),
                  static_cast<unsigned long long>(s->pump_run_us_max.load()),
                  static_cast<unsigned long long>(s->pump_late_frames.load()));
    return buf;
}

void audio_flush_ring(Session *s) {
    std::lock_guard<std::mutex> lk(s->audio_ring_mu);
    s->audio_read = 0;
    s->audio_write = 0;
    s->audio_count = 0;
    s->audio_primed.store(false);
}

#if defined(__APPLE__)
void audio_queue_callback(void *user_data, AudioQueueRef queue,
                          AudioQueueBufferRef buffer) {
    Session *s = static_cast<Session *>(user_data);
    // [Muse 2026-12-11] AudioQueueStop returns every queued buffer through
    // this callback; those returns must not be counted as rendered audio
    // nor re-enqueued (enqueue on a stopped queue errors). audio_stop()
    // sets audio_stopping before stopping and waits for in-flight
    // callbacks, so the Session cannot be freed under a live callback.
    struct CallbackGuard {
        Session *s;
        ~CallbackGuard() { if (s) s->audio_callbacks_in_flight.fetch_sub(1); }
    };
    if (s) s->audio_callbacks_in_flight.fetch_add(1);
    CallbackGuard guard{s};
    if (s && s->audio_stopping.load()) return;
    const std::size_t frames = kAudioBufferFrames;
    int16_t *out = static_cast<int16_t *>(buffer->mAudioData);
    std::size_t copied = 0;
    uint64_t rendered_nonzero = 0;
    bool priming_silence = false;
    if (s && s->audio_accepting.load()) {
        std::lock_guard<std::mutex> lk(s->audio_ring_mu);
        if (!s->audio_primed.load() &&
            s->audio_count >= kAudioPrimeFrames) {
            s->audio_primed.store(true);
        }
        if (!s->audio_primed.load()) {
            priming_silence = true;
        } else {
            copied = std::min(frames, s->audio_count);
        }
        for (std::size_t i = 0; i < copied; ++i) {
            std::size_t src = s->audio_read * 2;
            out[i * 2] = s->audio_ring[src];
            out[i * 2 + 1] = s->audio_ring[src + 1];
            if (out[i * 2] != 0) ++rendered_nonzero;
            if (out[i * 2 + 1] != 0) ++rendered_nonzero;
            s->audio_read = (s->audio_read + 1) % kAudioRingFrames;
        }
        s->audio_count -= copied;
        if (s->audio_primed.load() &&
            s->audio_count < kAudioReprimeFrames) {
            // Drain-to-reprime hysteresis: rebuild headroom in one
            // deliberate silence stretch instead of stuttering through
            // repeated partial buffers.
            s->audio_primed.store(false);
        }
    }
    if (copied < frames) {
        std::memset(out + copied * 2, 0, (frames - copied) * 2 * sizeof(int16_t));
        if (s && priming_silence) {
            s->audio_prime_silence_frames.fetch_add(frames - copied);
        } else if (s) {
            s->audio_underrun_frames.fetch_add(frames - copied);
        }
    }
    if (s) {
        s->audio_rendered_frames.fetch_add(frames);
        s->audio_rendered_nonzero_samples.fetch_add(rendered_nonzero);
    }
    buffer->mAudioDataByteSize =
        static_cast<UInt32>(frames * 2 * sizeof(int16_t));
    if (s && s->audio_stopping.load()) return;
    OSStatus status = AudioQueueEnqueueBuffer(queue, buffer, 0, nullptr);
    if (status != noErr && s) {
        s->audio_enqueue_errors.fetch_add(1);
        s->audio_queue_running.store(false);
    }
}
#endif

bool audio_start(Session *s, const char *reason) {
    std::lock_guard<std::mutex> lk(s->audio_mu);
    s->audio_stopping.store(false);
#if defined(__APPLE__)
    if (s->audio_queue) {
        if (s->paused.load()) return true;
        OSStatus status = AudioQueueStart(s->audio_queue, nullptr);
        s->audio_queue_running.store(status == noErr);
        ons_logf(status == noErr ? ShinkiEmuLOG_INFO : ShinkiEmuLOG_ERROR,
                 "audio.start",
                 "SHINKI_EMU_ONS_AUDIO_START reason=%s reused=1 status=%d "
                 "rate=%u channels=2 format=s16le",
                 reason, static_cast<int>(status), kAudioSampleRate);
        return status == noErr;
    }
    {
        std::lock_guard<std::mutex> ring_lk(s->audio_ring_mu);
        if (s->audio_ring.size() != kAudioRingFrames * 2)
            s->audio_ring.assign(kAudioRingFrames * 2, 0);
        s->audio_read = s->audio_write = s->audio_count = 0;
        s->audio_primed.store(false);
    }
    AudioStreamBasicDescription fmt{};
    fmt.mSampleRate = kAudioSampleRate;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kLinearPCMFormatFlagIsSignedInteger |
                       kLinearPCMFormatFlagIsPacked;
    fmt.mBytesPerPacket = 4;
    fmt.mFramesPerPacket = 1;
    fmt.mBytesPerFrame = 4;
    fmt.mChannelsPerFrame = 2;
    fmt.mBitsPerChannel = 16;
    AudioQueueRef queue = nullptr;
    OSStatus status = AudioQueueNewOutput(
        &fmt, audio_queue_callback, s, nullptr, nullptr, 0, &queue);
    if (status != noErr || !queue) {
        ons_logf(ShinkiEmuLOG_ERROR, "audio.start",
                 "SHINKI_EMU_ONS_AUDIO_START_FAILED reason=%s status=%d",
                 reason, static_cast<int>(status));
        return false;
    }
    s->audio_queue = queue;
    s->audio_accepting.store(true);
    for (int i = 0; i < kAudioBufferCount; ++i) {
        AudioQueueBufferRef buffer = nullptr;
        status = AudioQueueAllocateBuffer(
            queue, kAudioBufferFrames * 4, &buffer);
        if (status != noErr || !buffer) break;
        std::memset(buffer->mAudioData, 0, kAudioBufferFrames * 4);
        buffer->mAudioDataByteSize = kAudioBufferFrames * 4;
        status = AudioQueueEnqueueBuffer(queue, buffer, 0, nullptr);
        if (status != noErr) break;
    }
    if (status == noErr && !s->paused.load())
        status = AudioQueueStart(queue, nullptr);
    s->audio_queue_running.store(status == noErr && !s->paused.load());
    ons_logf(status == noErr ? ShinkiEmuLOG_INFO : ShinkiEmuLOG_ERROR,
             "audio.start",
             "SHINKI_EMU_ONS_AUDIO_START reason=%s reused=0 status=%d "
             "rate=%u channels=2 format=s16le buffers=%d buffer_frames=%u",
             reason, static_cast<int>(status), kAudioSampleRate,
             kAudioBufferCount, kAudioBufferFrames);
    if (status != noErr) {
        s->audio_accepting.store(false);
        s->audio_stopping.store(true);
        AudioQueueDispose(queue, true);
        s->audio_queue = nullptr;
        return false;
    }
    return true;
#else
    (void)reason;
    return false;
#endif
}

void audio_pause(Session *s) {
    std::lock_guard<std::mutex> lk(s->audio_mu);
#if defined(__APPLE__)
    if (s->audio_queue) {
        OSStatus status = AudioQueuePause(s->audio_queue);
        s->audio_queue_running.store(false);
        audio_flush_ring(s);
        ons_logf(ShinkiEmuLOG_INFO, "audio.pause",
                 "SHINKI_EMU_ONS_AUDIO_PAUSE status=%d flushed=1",
                 static_cast<int>(status));
        return;
    }
#endif
    audio_flush_ring(s);
    ons_logf(ShinkiEmuLOG_INFO, "audio.pause",
             "SHINKI_EMU_ONS_AUDIO_PAUSE status=0 flushed=1 queue=none");
}

void audio_stop(Session *s, const char *reason) {
    {
        std::lock_guard<std::mutex> lk(s->audio_mu);
        s->audio_accepting.store(false);
        s->audio_stopping.store(true);
#if defined(__APPLE__)
        if (s->audio_queue) {
            AudioQueueStop(s->audio_queue, true);
            AudioQueueDispose(s->audio_queue, true);
            s->audio_queue = nullptr;
        }
        // Wait out any callback that was already running so it cannot
        // touch the Session after core_close() frees it.
        for (int i = 0; i < 1000 &&
                        s->audio_callbacks_in_flight.load() > 0; ++i)
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
#endif
        s->audio_queue_running.store(false);
        audio_flush_ring(s);
    }
    ons_logf(ShinkiEmuLOG_INFO, "audio.stop",
             "SHINKI_EMU_ONS_AUDIO_STOP reason=%s flushed=1", reason);
    emit_ons_log(ShinkiEmuLOG_INFO, "audio.stats",
                 audio_stats_string(s, reason));
}

size_t audio_push(Session *s, const int16_t *data, size_t frames) {
    if (!s || !data || frames == 0) return frames;
    uint64_t batch = s->audio_batches.fetch_add(1) + 1;
    uint64_t nonzero = 0;
    uint64_t peak = 0;
    for (std::size_t i = 0; i < frames * 2; ++i) {
        int32_t v = data[i];
        if (v != 0) ++nonzero;
        uint64_t a = static_cast<uint64_t>(v < 0 ? -v : v);
        if (a > peak) peak = a;
    }
    s->audio_received_frames.fetch_add(frames);
    s->audio_received_samples.fetch_add(frames * 2);
    s->audio_nonzero_samples.fetch_add(nonzero);
    uint64_t old_peak = s->audio_peak.load();
    while (peak > old_peak &&
           !s->audio_peak.compare_exchange_weak(old_peak, peak)) {
    }
    if (batch == 1) {
        ons_logf(ShinkiEmuLOG_INFO, "audio.first_batch",
                 "SHINKI_EMU_ONS_AUDIO_FIRST_BATCH frames=%zu "
                 "nonzero_samples=%llu peak=%llu",
                 frames, static_cast<unsigned long long>(nonzero),
                 static_cast<unsigned long long>(peak));
    }
    if (!s->audio_accepting.load() || s->paused.load() ||
        s->cancelled.load()) {
        s->audio_dropped_frames.fetch_add(frames);
    } else {
        std::lock_guard<std::mutex> lk(s->audio_ring_mu);
        if (s->audio_ring.size() != kAudioRingFrames * 2)
            s->audio_ring.assign(kAudioRingFrames * 2, 0);
        std::size_t writable = frames;
        const int16_t *src = data;
        if (writable > kAudioRingFrames) {
            std::size_t skip = writable - kAudioRingFrames;
            s->audio_dropped_frames.fetch_add(skip);
            src += skip * 2;
            writable = kAudioRingFrames;
        }
        if (s->audio_count + writable > kAudioRingFrames) {
            std::size_t drop = s->audio_count + writable - kAudioRingFrames;
            s->audio_read = (s->audio_read + drop) % kAudioRingFrames;
            s->audio_count -= drop;
            s->audio_dropped_frames.fetch_add(drop);
        }
        for (std::size_t i = 0; i < writable; ++i) {
            std::size_t dst = s->audio_write * 2;
            s->audio_ring[dst] = src[i * 2];
            s->audio_ring[dst + 1] = src[i * 2 + 1];
            s->audio_write = (s->audio_write + 1) % kAudioRingFrames;
        }
        s->audio_count += writable;
    }
    if (batch % 300 == 0) {
        emit_ons_log(ShinkiEmuLOG_INFO, "audio.stats",
                     audio_stats_string(s, "periodic"));
    }
    return frames;
}
#endif // LILAONS_HAVE_ONS

#ifdef LILAONS_HAVE_ONS
// ---------------------------------------------------------------------------
// libretro frontend callbacks. Single live session (g_session) is the only
// consumer; callbacks run on the frontend pump thread (video/input) except
// the log callback, which the engine thread may also call.
// ---------------------------------------------------------------------------

void frontend_log(enum retro_log_level level, const char *fmt, ...) {
    // [Muse 2026-12-11] Mirror upstream libretro logs into the host
    // diagnostics sink (last_launch.log), like krkr's [INFO][core] lines.
    char msg[1024];
    va_list va;
    va_start(va, fmt);
    std::vsnprintf(msg, sizeof(msg), fmt, va);
    va_end(va);
    std::string clean(msg);
    while (!clean.empty() &&
           (clean.back() == '\n' || clean.back() == '\r'))
        clean.pop_back();
    if (!clean.empty()) {
        uint32_t lvl = ShinkiEmuLOG_INFO;
        if (level == RETRO_LOG_ERROR) lvl = ShinkiEmuLOG_ERROR;
        else if (level == RETRO_LOG_WARN) lvl = ShinkiEmuLOG_WARN;
        else if (level == RETRO_LOG_DEBUG) lvl = ShinkiEmuLOG_DEBUG;
        emit_ons_log(lvl, "upstream", "SHINKI_EMU_ONS_UPSTREAM " + clean);
    }
}

bool frontend_environ(unsigned cmd, void *data) {
    Session *s = g_session;
    switch (cmd) {
        case RETRO_ENVIRONMENT_GET_LOG_INTERFACE: {
            auto *log = static_cast<struct retro_log_callback *>(data);
            log->log = frontend_log;
            return true;
        }
        case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
            return true; // XRGB8888 accepted; delivered as BGRA8 to host.
        case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION:
            *static_cast<unsigned *>(data) = 0; // no core options UI.
            return true;
        case RETRO_ENVIRONMENT_GET_VARIABLE: {
            auto *var = static_cast<struct retro_variable *>(data);
            if (!var || !var->key) return false;
            if (std::strcmp(var->key, "onsyuri_script_encoding") == 0) {
                var->value = s ? s->script_encoding.c_str() : "GBK";
                return true;
            }
            if (std::strcmp(var->key, "onsyuri_mouse_mode") == 0) {
                var->value = "Touch"; // absolute pointer, matches host taps.
                return true;
            }
            return false; // mouse_joybtn/sensitivity: upstream defaults.
        }
        case RETRO_ENVIRONMENT_SET_KEYBOARD_CALLBACK: {
            auto *kb = static_cast<struct retro_keyboard_callback *>(data);
            if (s && kb) s->keyboard_cb = kb->callback;
            return true;
        }
        default:
            return false;
    }
}

void frontend_video(const void *data, unsigned width, unsigned height,
                    size_t pitch) {
    Session *s = g_session;
    if (!s || !data || width == 0 || height == 0) return;
    std::lock_guard<std::mutex> lk(s->frame_mu);
    const std::size_t need = static_cast<std::size_t>(width) * height * 4;
    if (!s->back || s->back.use_count() > 1) {
        if (s->spare && s->spare.use_count() == 1) {
            s->back.swap(s->spare);
        } else {
            s->spare = s->back;
            s->back = std::make_shared<std::vector<uint8_t>>(need, 0);
        }
    }
    if (s->back->size() != need) s->back->assign(need, 0);
    const uint8_t *src = static_cast<const uint8_t *>(data);
    for (unsigned y = 0; y < height; ++y) {
        std::memcpy(s->back->data() + static_cast<std::size_t>(y) * width * 4,
                    src + static_cast<std::size_t>(y) * pitch,
                    static_cast<std::size_t>(width) * 4);
    }
    // Skip identical frames so the host is not woken for static screens.
    if (s->front && s->front->size() == need &&
        std::memcmp(s->front->data(), s->back->data(), need) == 0 &&
        s->generation != 0) {
        return;
    }
    s->front.swap(s->back);
    s->surface.logical = {width, height};
    s->surface.raster = {width, height};
    s->surface.stride = static_cast<uint64_t>(width) * 4;
    s->generation += 1;
    s->timestamp_ns = static_cast<uint64_t>(
        std::chrono::duration_cast<std::chrono::nanoseconds>(
            std::chrono::steady_clock::now().time_since_epoch())
            .count());
    if (!s->first_frame_logged.exchange(true)) {
        ons_logf(ShinkiEmuLOG_INFO, "video.first_frame",
                 "SHINKI_EMU_ONS_FIRST_FRAME width=%u height=%u pitch=%zu "
                 "generation=%llu",
                 width, height, pitch,
                 static_cast<unsigned long long>(s->generation));
    }
}

size_t frontend_audio_batch(const int16_t *data, size_t frames) {
    // [Muse 2026-12-11] Real AudioQueue sink (was phase 1 null sink):
    // upstream already mixed to 44100 Hz s16 stereo; queue it for output.
    return audio_push(g_session, data, frames);
}

unsigned winit_key_to_retrok(const char *key) {
    if (!key || !key[0]) return RETROK_UNKNOWN;
    if (std::strcmp(key, "Enter") == 0) return RETROK_RETURN;
    if (std::strcmp(key, "Space") == 0) return RETROK_SPACE;
    if (std::strcmp(key, "Escape") == 0) return RETROK_ESCAPE;
    if (std::strcmp(key, "ArrowUp") == 0) return RETROK_UP;
    if (std::strcmp(key, "ArrowDown") == 0) return RETROK_DOWN;
    if (std::strcmp(key, "ArrowLeft") == 0) return RETROK_LEFT;
    if (std::strcmp(key, "ArrowRight") == 0) return RETROK_RIGHT;
    if (std::strcmp(key, "ControlLeft") == 0) return RETROK_LCTRL;
    if (std::strcmp(key, "ControlRight") == 0) return RETROK_RCTRL;
    if (std::strcmp(key, "ShiftLeft") == 0) return RETROK_LSHIFT;
    if (std::strcmp(key, "ShiftRight") == 0) return RETROK_RSHIFT;
    if (std::strncmp(key, "Key", 3) == 0 && key[3] >= 'A' && key[3] <= 'Z' &&
        key[4] == '\0')
        return static_cast<unsigned>(RETROK_a + (key[3] - 'A'));
    if (std::strncmp(key, "Digit", 5) == 0 && key[5] >= '0' && key[5] <= '9' &&
        key[6] == '\0')
        return static_cast<unsigned>(RETROK_0 + (key[5] - '0'));
    return RETROK_UNKNOWN;
}

void frontend_input_poll() {
    Session *s = g_session;
    if (!s) return;
    std::deque<lilaons_input_event> drained;
    {
        std::lock_guard<std::mutex> lk(s->input_mu);
        drained.swap(s->input_queue);
    }
    for (const auto &e : drained) {
        switch (e.kind) {
            case LILAONS_INPUT_POINTER_MOVE:
            case LILAONS_INPUT_POINTER_BUTTON: {
                std::lock_guard<std::mutex> lk(s->ptr_mu);
                s->ptr_x = e.x;
                s->ptr_y = e.y;
                if (e.kind == LILAONS_INPUT_POINTER_BUTTON) {
                    if (e.pressed)
                        s->ptr_pressed = (e.button == 2) ? 2 : 1;
                    else
                        s->ptr_pressed = 0;
                }
                break;
            }
            case LILAONS_INPUT_KEY:
                if (s->keyboard_cb) {
                    unsigned rk = winit_key_to_retrok(e.key);
                    if (rk != RETROK_UNKNOWN)
                        s->keyboard_cb(e.pressed, rk, 0, 0);
                }
                break;
            default:
                break; // wheel: ONScripter has no wheel action; dropped.
        }
    }
}

int16_t frontend_input_state(unsigned port, unsigned device, unsigned index,
                             unsigned id) {
    Session *s = g_session;
    if (!s || port != 0) return 0;
    if (device == RETRO_DEVICE_POINTER) {
        std::lock_guard<std::mutex> lk(s->ptr_mu);
        uint32_t w = 640, h = 480;
        {
            std::lock_guard<std::mutex> flk(s->frame_mu);
            if (s->surface.raster.width) w = s->surface.raster.width;
            if (s->surface.raster.height) h = s->surface.raster.height;
        }
        if (id == RETRO_DEVICE_ID_POINTER_X) {
            double nx = w ? (s->ptr_x / w) : 0.0;
            if (nx < 0) nx = 0;
            if (nx > 1) nx = 1;
            return static_cast<int16_t>(nx * 0xffff - 0x7fff);
        }
        if (id == RETRO_DEVICE_ID_POINTER_Y) {
            double ny = h ? (s->ptr_y / h) : 0.0;
            if (ny < 0) ny = 0;
            if (ny > 1) ny = 1;
            return static_cast<int16_t>(ny * 0xffff - 0x7fff);
        }
        if (id == RETRO_DEVICE_ID_POINTER_PRESSED)
            return (index == 0 && s->ptr_pressed != 0) ? 1 : 0;
        return 0;
    }
    if (device == RETRO_DEVICE_MOUSE) {
        std::lock_guard<std::mutex> lk(s->ptr_mu);
        if (id == RETRO_DEVICE_ID_MOUSE_LEFT)
            return s->ptr_pressed == 1 ? 1 : 0;
        if (id == RETRO_DEVICE_ID_MOUSE_RIGHT)
            return s->ptr_pressed == 2 ? 1 : 0;
        return 0;
    }
    return 0; // joypad: not used by the host.
}
#endif // LILAONS_HAVE_ONS

void run_engine(Session *s) {
#ifdef LILAONS_HAVE_ONS
    // Frontend pump thread: load the game (upstream spawns its own SDL
    // engine thread inside retro_load_game), then retro_run() at ~60fps
    // until the host cancels or the engine thread finishes (game `end`,
    // SDL_QUIT, or an exit() converted to an exception by lilaons_exit).
    bool loaded = false;
    {
        // Key-node inventory so last_launch.log shows what was opened,
        // comparable to krkr's startup archive lines (bounded, no spam).
        namespace fs = std::filesystem;
        std::error_code ec;
        std::string script = "(none)";
        std::string archives;
        int archive_count = 0;
        uint64_t archive_bytes = 0;
        for (const auto &entry : fs::directory_iterator(s->game_path, ec)) {
            if (ec) break;
            std::string name = entry.path().filename().string();
            std::string lower = name;
            std::transform(lower.begin(), lower.end(), lower.begin(),
                           [](unsigned char c) { return std::tolower(c); });
            if (lower == "0.txt" || lower == "00.txt" ||
                lower == "nscript.dat" || lower == "nscr_sec.dat")
                script = name;
            if (lower.size() > 4 &&
                (lower.compare(lower.size() - 4, 4, ".nsa") == 0 ||
                 lower.compare(lower.size() - 4, 4, ".sar") == 0)) {
                ++archive_count;
                std::error_code sec;
                archive_bytes += static_cast<uint64_t>(
                    fs::file_size(entry.path(), sec));
                if (archive_count <= 12) {
                    if (!archives.empty()) archives += ",";
                    archives += name;
                }
            }
        }
        ons_logf(ShinkiEmuLOG_INFO, "load.inventory",
                 "SHINKI_EMU_ONS_LOAD game=%s script=%s archives=%d "
                 "archive_bytes=%llu archive_names=%s",
                 fs::path(s->game_path).filename().string().c_str(),
                 script.c_str(), archive_count,
                 static_cast<unsigned long long>(archive_bytes),
                 archives.empty() ? "(none)" : archives.c_str());
    }
    try {
        // SDL's iOS backend refuses SDL_Init unless the app went through
        // SDL_main; the host owns main(), so declare readiness ourselves
        // (SDL_SetMainReady is SDL's documented escape hatch).
        SDL_SetMainReady();
        retro_set_environment(frontend_environ);
        retro_set_video_refresh(frontend_video);
        retro_set_audio_sample_batch(frontend_audio_batch);
        retro_set_input_poll(frontend_input_poll);
        retro_set_input_state(frontend_input_state);
        retro_init();
        ons_logf(ShinkiEmuLOG_INFO, "engine.init",
                 "SHINKI_EMU_ONS_ENGINE_INIT retro_init=ok encoding=%s "
                 "mouse=Touch",
                 s->script_encoding.c_str());
        audio_start(s, "before_load");
        struct retro_game_info info;
        std::memset(&info, 0, sizeof(info));
        info.path = s->game_path.c_str();
        if (!retro_load_game(&info)) {
            ons_logf(ShinkiEmuLOG_ERROR, "load.failed",
                     "SHINKI_EMU_ONS_LOAD_FAILED script/font check needed");
            set_error(&s->last_error, "lilaons.load_failed",
                      "ONScripter failed to load the game (script/font?)");
            s->state.store(ShinkiEmuSESSION_FAILED);
            audio_stop(s, "load_failed");
            retro_deinit();
            return;
        }
        loaded = true;
        ons_logf(ShinkiEmuLOG_INFO, "load.ok",
                 "SHINKI_EMU_ONS_LOAD_OK engine_thread=started");
        // [Muse 2026-12-11] 0.2.7 anti-stutter pacing. Each retro_run()
        // yields exactly 735 audio frames, so audible output needs a true
        // 60 calls/s. The old relative sleep_for(16ms-elapsed) accumulated
        // timer overshoot: simulator stats showed ~56.7 batches/s and a
        // continuously growing underrun counter (device: audible stutter).
        // Sleep to an absolute 60 Hz deadline instead; one frame of
        // overshoot is compensated by the next sleep. If we fall more
        // than one period behind, drop the missed time rather than burst
        // retro_run() calls (upstream would replay stale audio bytes).
        constexpr auto kPumpPeriod = std::chrono::microseconds(16667);
        auto next_deadline = std::chrono::steady_clock::now() + kPumpPeriod;
        while (!s->cancelled.load() && !s->engine_thread_done.load()) {
            if (s->paused.load()) {
                std::this_thread::sleep_for(std::chrono::milliseconds(50));
                next_deadline =
                    std::chrono::steady_clock::now() + kPumpPeriod;
                continue;
            }
            auto t0 = std::chrono::steady_clock::now();
            retro_run();
            auto t1 = std::chrono::steady_clock::now();
            uint64_t run_us = static_cast<uint64_t>(
                std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0)
                    .count());
            s->pump_runs.fetch_add(1);
            s->pump_run_us_total.fetch_add(run_us);
            uint64_t old_max = s->pump_run_us_max.load();
            while (run_us > old_max &&
                   !s->pump_run_us_max.compare_exchange_weak(old_max,
                                                             run_us)) {
            }
            if (t1 > next_deadline) s->pump_late_frames.fetch_add(1);
            next_deadline += kPumpPeriod;
            auto now = std::chrono::steady_clock::now();
            if (next_deadline < now - kPumpPeriod) {
                next_deadline = now + kPumpPeriod;
            } else if (next_deadline > now) {
                std::this_thread::sleep_until(next_deadline);
            }
        }
    } catch (...) {
        // lilaons_exit() threw out of retro_load_game (error exit paths).
        if (!loaded) {
            char msg[128];
            std::snprintf(msg, sizeof(msg),
                          "ONScripter exited during load (exit code %d)",
                          s->engine_exit_code.load());
            set_error(&s->last_error, "lilaons.load_failed", msg);
            s->state.store(ShinkiEmuSESSION_FAILED);
            audio_stop(s, "load_exception");
            try { retro_deinit(); } catch (...) {}
            return;
        }
    }
    // Exactly one unload: pushes SDL_QUIT (engine endCommand -> exit(0) ->
    // lilaons_exit throw, caught in patched game_main) and joins the
    // engine thread. Safe when the engine already finished on its own.
    ons_logf(ShinkiEmuLOG_INFO, "engine.unload",
             "SHINKI_EMU_ONS_UNLOAD cancelled=%d engine_done=%d exit_code=%d",
             s->cancelled.load() ? 1 : 0,
             s->engine_thread_done.load() ? 1 : 0,
             s->engine_exit_code.load());
    try { retro_unload_game(); } catch (...) {}
    audio_stop(s, "unload");
    try { retro_deinit(); } catch (...) {}
    int code = s->engine_exit_code.load();
    ons_logf(ShinkiEmuLOG_INFO, "engine.finished",
             "SHINKI_EMU_ONS_FINISHED exit_code=%d cancelled=%d", code,
             s->cancelled.load() ? 1 : 0);
    if (s->cancelled.load() || code == 0 || code == -999) {
        s->state.store(ShinkiEmuSESSION_FINISHED);
    } else {
        set_error(&s->last_error, "lilaons.engine_failed",
                  "ONScripter engine exited with an error");
        s->state.store(ShinkiEmuSESSION_FAILED);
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
    ons_logf(ShinkiEmuLOG_INFO, "initialize",
             "SHINKI_EMU_ONS_INITIALIZE abi=%u audio=AudioQueue44100",
             ShinkiEmuABI_VERSION);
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
    static const ShinkiEmuBytes kEncChoices[] = {
        bytes_of("auto"), bytes_of("gbk"), bytes_of("sjis"), bytes_of("utf8")
    };
    static const ShinkiEmuConfigField kConfigFields[] = {{
        bytes_of("encoding"),
        bytes_of("Script Encoding"),
        {},
        {ShinkiEmuVALUE_ENUM, 0, 0, 0.0, kEncChoices[1]},
        0, 0, 0.0, 0.0, 32, 0,
        kEncChoices, 4,
        {}, nullptr, 0.0, {}
    }};
    desc->capabilities = ShinkiEmuCAP_CPU_SURFACE;
    desc->formats = kFormatBytes;
    desc->format_count = 4;
    desc->configuration = kConfigFields;
    desc->configuration_count = 1;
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
    if (req->configuration && req->configuration_count > 0) {
        for (std::size_t i = 0; i < req->configuration_count; ++i) {
            std::string key = bytes_to_string(req->configuration[i].id);
            if (key == "encoding") {
                std::string val = bytes_to_string(req->configuration[i].value.text);
                if (val == "sjis" || val == "shift-jis" || val == "shift_jis") {
                    s->script_encoding = "SHIFTJIS";
                } else if (val == "utf8" || val == "utf-8") {
                    s->script_encoding = "UTF-8";
                } else {
                    s->script_encoding = "GBK";
                }
            }
        }
    }
    // Raster size: ONScripter's default 640x480 placeholder, replaced by
    // the real game size on the first video callback (the host reads the
    // raster size per frame, so a size change is safe). The host window
    // size is deliberately NOT used: ONS games render at native size.
    uint32_t w = 640;
    uint32_t h = 480;
    s->surface.kind = ShinkiEmuSURFACE_CPU;
    // Upstream XRGB8888 in little-endian memory is B,G,R,X = BGRA8 with
    // ignored alpha; the host uploads BGRA8 directly (zero conversion).
    s->surface.pixel_format = ShinkiEmuPIXEL_BGRA8;
    s->surface.color = ShinkiEmuCOLOR_SRGB;
    s->surface.alpha = ShinkiEmuALPHA_IGNORED;
    s->surface.rows = ShinkiEmuROWS_TOP_DOWN;
    s->surface.logical = {w, h};
    s->surface.raster = {w, h};
    s->surface.stride = static_cast<uint64_t>(w) * 4;
    s->front = std::make_shared<std::vector<uint8_t>>(static_cast<std::size_t>(w) * h * 4, 0);
    s->back = std::make_shared<std::vector<uint8_t>>(static_cast<std::size_t>(w) * h * 4, 0);
    out->session = static_cast<ShinkiEmuSession>(s);
    out->context_epoch = s->context_epoch;
    out->output_epoch = s->output_epoch;
    out->surface = s->surface;
    g_session = s;
    ons_logf(ShinkiEmuLOG_INFO, "open",
             "SHINKI_EMU_ONS_OPEN session_epoch=%llu game=%s",
             static_cast<unsigned long long>(s->session_epoch),
             std::filesystem::path(game_path).filename().string().c_str());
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
    if (count > 0 && !s->first_input_logged.exchange(true)) {
        ons_logf(ShinkiEmuLOG_INFO, "input.first",
                 "SHINKI_EMU_ONS_FIRST_INPUT events=%zu", count);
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
#ifdef LILAONS_HAVE_ONS
            audio_pause(s);
#endif
            ons_logf(ShinkiEmuLOG_INFO, "control.pause",
                     "SHINKI_EMU_ONS_PAUSE");
            return ShinkiEmuOK;
        case ShinkiEmuCONTROL_RESUME:
            s->paused.store(false);
            s->state.store(ShinkiEmuSESSION_RUNNING);
#ifdef LILAONS_HAVE_ONS
            audio_start(s, "resume");
#endif
            ons_logf(ShinkiEmuLOG_INFO, "control.resume",
                     "SHINKI_EMU_ONS_RESUME");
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

void lilaons_release_lease(void *owner) {
    delete static_cast<FrameBuffer *>(owner);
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
    std::lock_guard<std::mutex> lk(s->frame_mu);
    out->info = s->surface; // under lock: video callback updates size.
    if (s->generation == identity.generation || !s->front || s->front->empty()) {
        out->state = ShinkiEmuFRAME_UNCHANGED;
        out->timestamp_ns = s->timestamp_ns;
        return ShinkiEmuOK;
    }
    auto *lease = new (std::nothrow) FrameBuffer(s->front);
    if (!lease) {
        set_error(err, "lilaons.capacity", "frame: out of memory");
        return ShinkiEmuCAPACITY;
    }
    out->state = ShinkiEmuFRAME_READY;
    out->identity.session_epoch = s->session_epoch;
    out->identity.output_epoch = s->output_epoch;
    out->identity.generation = s->generation;
    out->timestamp_ns = s->timestamp_ns;
    out->cpu.pixels.data = (*lease)->data();
    out->cpu.pixels.len = (*lease)->size();
    out->cpu.owner = lease;
    out->cpu.release = lilaons_release_lease;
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
    ons_logf(ShinkiEmuLOG_INFO, "close.start",
             "SHINKI_EMU_ONS_CLOSE_START state=%u", s->state.load());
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
    ons_logf(ShinkiEmuLOG_INFO, "close.ok", "SHINKI_EMU_ONS_CLOSE_OK");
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
// Upstream exit() conversion (build compiles upstream C++ with
// -Dexit=lilaons_exit; see scripts/build_ons_ios.sh phase 3 and
// engines/ons/MODIFICATIONS.md). endCommand() and error paths call exit()
// upstream, which would kill the whole app; here the code is recorded and
// a C++ exception unwinds to the patched game_main (engine thread) or to
// run_engine's catch (load path on the frontend thread).
// ---------------------------------------------------------------------------
extern "C" [[noreturn]] void lilaons_exit(int code) {
    std::lock_guard<std::mutex> glk(g_session_mu);
    if (g_session) g_session->engine_exit_code.store(code);
    throw code;
}

// Called by the patched upstream game_main after executeLabel() returns or
// unwinds, so the frontend pump knows the engine thread is finished.
extern "C" void lilaons_note_engine_thread_done(void) {
    std::lock_guard<std::mutex> glk(g_session_mu);
    if (g_session) g_session->engine_thread_done.store(true);
}

// ---------------------------------------------------------------------------
// SDL iOS platform stubs. The upstream libretro CMake source list compiles
// SDL's dummy joystick/video drivers, but SDL.c / SDL_rwops.c /
// SDL_joystick.c still reference three iOS-only symbols whose real
// implementations live in SDL's UIKit backend (not compiled here — the
// host owns the window). Minimal honest stubs:
//   - SDL_IsIPad: only used for SDL_IsTablet(); false is safe.
//   - SDL_OpenFPFromBundleOrFallback: game files live in Documents, not
//     the app bundle, so plain fopen is the correct fallback.
//   - SDL_IOS_JoystickDriver: 21 function pointers (layout verified
//     against deps/SDL/src/joystick/SDL_sysjoystick.h); Init/GetCount
//     report no joysticks; every slot is a callable no-op because
//     SDL_JoystickQuit() invokes Quit() unchecked.
// ---------------------------------------------------------------------------
extern "C" int SDL_IsIPad(void) { return 0; }
extern "C" FILE *SDL_OpenFPFromBundleOrFallback(const char *file,
                                                const char *mode) {
    return std::fopen(file, mode);
}
namespace {
int lilaons_joy_init(void) { return 0; }
int lilaons_joy_count(void) { return 0; }
void lilaons_joy_detect(void) {}
struct LilaonsJoystickDriver {
    void *fn[21];
};
} // namespace
// SDL_JoystickQuit() calls every driver's Quit() without a null check
// (simulator SIGSEGV on game end), so every slot must be callable.
extern "C" LilaonsJoystickDriver SDL_IOS_JoystickDriver = {
    {reinterpret_cast<void *>(&lilaons_joy_init),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_detect),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_detect),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_count),
     reinterpret_cast<void *>(&lilaons_joy_detect),
     reinterpret_cast<void *>(&lilaons_joy_detect),
     reinterpret_cast<void *>(&lilaons_joy_detect),
     reinterpret_cast<void *>(&lilaons_joy_count)}};

