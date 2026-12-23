// [Codex 2026-12-14] AriaS Shinki v3 adapter. One serialized Rust player per session.
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#include "shinki_emu_abi_v3.h"
#include "cmvs_apple.h"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdarg>
#include <cstdio>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

extern "C" int aria_cancel_code(CmvsApple *, uint8_t);
extern "C" int aria_prepare(CmvsApple *, const char *, const char *, void *, bool (*)(void *));
namespace {
using namespace std::chrono;
using Clock = steady_clock;
using Bytes = ShinkiEmuBytes;
using Error = ShinkiEmuError;
using Frame = std::shared_ptr<std::vector<uint8_t>>;
Bytes bytes(const char *s) { return {(const uint8_t *)s, s ? strlen(s) : 0}; }

std::atomic<const ShinkiEmuDiagnostics *> g_diagnostics{nullptr};

void emit_cmvs_log(uint32_t level, const char *event, const std::string &msg) {
    const ShinkiEmuDiagnostics *diag = g_diagnostics.load(std::memory_order_acquire);
    if (!diag || !diag->emit) return;
    ShinkiEmuLogRecord rec{};
    rec.level = level;
    rec.dropped_fields = 0;
    rec.target = bytes("cmvs");
    rec.event = bytes(event ? event : "runtime");
    rec.message = bytes(msg.c_str());
    rec.fields = nullptr;
    rec.field_count = 0;
    diag->emit(diag->context, &rec);
}

__attribute__((format(printf, 3, 4)))
void cmvs_logf(uint32_t level, const char *event, const char *fmt, ...) {
    if (!g_diagnostics.load(std::memory_order_acquire)) return;
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    emit_cmvs_log(level, event, buf);
}

int initialize_core(const ShinkiEmuDiagnostics *diag, Error *) {
    g_diagnostics.store(diag, std::memory_order_release);
    cmvs_logf(ShinkiEmuLOG_INFO, "initialize", "SHINKI_EMU_CMVS_INIT diagnostics sink attached");
    return ShinkiEmuOK;
}
NSString *stringOf(Bytes b) {
    if (!b.data || !b.len) return @"";
    NSString *s = [[NSString alloc] initWithBytes:b.data length:b.len encoding:NSUTF8StringEncoding];
    return s ?: @"";
}
id json(CmvsApple *h) {
    if (!h) return nil;
    const char *s = cmvs_apple_text(h);
    if (!s || !s[0]) return nil;
    NSData *data = [NSData dataWithBytes:s length:strlen(s)];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}
NSDictionary *dictJson(CmvsApple *h) {
    id obj = json(h);
    return [obj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)obj : nil;
}
NSString *strField(NSDictionary *d, NSString *key) {
    id v = d[key];
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : @"";
}
NSString *resolveSubpathCI(NSString *base, NSArray<NSString *> *parts, BOOL wantDir) {
    NSString *cur = base;
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSUInteger idx = 0; idx < parts.count; ++idx) {
        BOOL last = (idx + 1 == parts.count);
        BOOL expectDir = last ? wantDir : YES;
        NSString *target = parts[idx];
        NSString *direct = [cur stringByAppendingPathComponent:target];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:direct isDirectory:&isDir] && isDir == expectDir) {
            cur = direct;
            continue;
        }
        NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:cur error:nil];
        NSString *matched = nil;
        for (NSString *item in items) {
            if ([item caseInsensitiveCompare:target] == NSOrderedSame) {
                NSString *cand = [cur stringByAppendingPathComponent:item];
                if ([fm fileExistsAtPath:cand isDirectory:&isDir] && isDir == expectDir) {
                    matched = cand;
                    break;
                }
            }
        }
        if (!matched) return nil;
        cur = matched;
    }
    return cur;
}
int fail(Error *e, const char *s) {
    const char *msg = s ? s : "unknown CMVS error";
    emit_cmvs_log(ShinkiEmuLOG_ERROR, "error", std::string("SHINKI_EMU_CMVS_ERROR ") + msg);
    if (e) {
        *e = {};
        e->code_len = 4;
        memcpy(e->code, "cmvs", 4);
        e->message_len = (uint32_t)std::min(strlen(msg), sizeof(e->message));
        memcpy(e->message, msg, e->message_len);
    }
    return ShinkiEmuCORE_ERROR;
}
bool cancelled(void *ctx) {
    auto r = static_cast<const ShinkiEmuOpenRequest *>(ctx);
    auto c = r->host.cancellation;
    return c.is_cancelled && c.is_cancelled(c.context, r->session_epoch);
}

struct Input { uint32_t key; bool down, point; double x, y; bool cancel = false; };
struct Session {
    CmvsApple *h = cmvs_apple_create();
    ShinkiEmuHostServices host{};
    uint64_t epoch = 0, request = 0, generation = 0, timestamp = 0;
    ShinkiEmuSurfaceInfo surface{};
    ShinkiEmuSessionState status{ShinkiEmuSESSION_RUNNING, 0, 1, 1, {}};
    std::atomic<bool> stop{false};
    std::mutex lock;
    std::condition_variable wake;
    bool paused = false;
    std::deque<Input> pending;
    Frame frame;
    Frame pool[3];
    std::thread worker;
    ~Session() { if (h) cmvs_apple_destroy(h); }

    void events() {
        while (!stop && cmvs_apple_next_event(h) == 1) {
            NSDictionary *ev = dictJson(h);
            if (!ev) continue;
            NSString *kind = strField(ev, @"kind");
            if ([kind isEqualToString:@"message"] || [kind isEqualToString:@"title"]) {
                bool modal = [kind isEqualToString:@"message"];
                NSString *text = strField(ev, @"text");
                NSString *title = strField(ev, @"title");
                ShinkiEmuWindowButton buttons[] = {{1,0,bytes("确定")}, {2,0,bytes("取消")}};
                ShinkiEmuWindowRequest q{};
                q.session_epoch = epoch; q.context_epoch = 1; q.request_id = ++request;
                q.kind = modal ? ShinkiEmuWINDOW_MODAL : ShinkiEmuWINDOW_TITLE;
                q.text = bytes(text.UTF8String);
                q.caption = bytes(title.UTF8String);
                if (modal) {
                    q.buttons = buttons;
                    id confirmVal = ev[@"confirm"];
                    bool confirm = [confirmVal respondsToSelector:@selector(boolValue)] && [confirmVal boolValue];
                    q.button_count = confirm ? 2 : 1;
                }
                ShinkiEmuWindowResult answer{};
                Error e{};
                bool ok = host.window.request && !host.window.request(host.window.context, &q, &answer, &e);
                if (modal) cmvs_apple_message(h, ok && answer.selected_button == 1);
            } else if ([kind isEqualToString:@"font"]) {
                cmvs_apple_font(h, nullptr); // Host font selection lives in game settings.
            } else if ([kind isEqualToString:@"comment"]) {
                id idVal = ev[@"id"];
                uint32_t cid = [idVal respondsToSelector:@selector(unsignedIntValue)] ? [idVal unsignedIntValue] : 0;
                NSString *text = strField(ev, @"text");
                cmvs_apple_comment(h, cid, text.UTF8String);
            } else if ([kind isEqualToString:@"audioPaused"]) {
                cmvs_logf(ShinkiEmuLOG_WARN, "audio", "SHINKI_EMU_CMVS_AUDIO_PAUSED restarting audio");
                if (cmvs_apple_restart_audio(h) == 0) cmvs_apple_pause(h, false);
            }
        }
    }
    void run() {
        auto last = Clock::now() - milliseconds(16);
        bool suspended = false;
        while (!stop) {
            @autoreleasepool {
                std::deque<Input> actions;
                {
                    std::unique_lock guard(lock);
                    if (paused != suspended) {
                        suspended = paused;
                        guard.unlock();
                        cmvs_apple_pause(h, suspended);
                        last = Clock::now();
                        continue;
                    }
                    if (paused) {
                        wake.wait(guard, [&]{return stop || !paused;});
                        continue;
                    }
                    actions.swap(pending);
                }
                for (const auto &i : actions) {
                    if (i.point) cmvs_apple_pointer(h, i.x, i.y);
                    if (i.cancel) aria_cancel_code(h, i.key);
                    else if (i.key) {
                        cmvs_apple_key(h, i.key, i.down);
                        if (i.key == 4 || i.key == 5) cmvs_apple_key(h, i.key, false);
                    }
                }
                auto now = Clock::now();
                int tick = cmvs_apple_tick(h, (uint32_t)std::min<int64_t>(250, duration_cast<milliseconds>(now-last).count()));
                if (tick < 0 || tick == 2) {
                    std::lock_guard guard(lock);
                    status.state = tick < 0 ? ShinkiEmuSESSION_FAILED : ShinkiEmuSESSION_FINISHED;
                    if (tick < 0) fail(&status.error, cmvs_apple_text(h));
                    break;
                }
                if (tick == 1) {
                    last = now;
                    const uint8_t *pixels = nullptr;
                    if (cmvs_apple_read_frame(h, &pixels) != 0 || !pixels) {
                        std::lock_guard guard(lock);
                        status.state = ShinkiEmuSESSION_FAILED;
                        fail(&status.error, cmvs_apple_text(h));
                        break;
                    }
                    const size_t byteLen = (size_t)surface.stride * surface.raster.height;
                    Frame next;
                    {
                        std::lock_guard guard(lock);
                        for (auto &cand : pool) {
                            if (cand && cand.use_count() == 1) {
                                next = cand;
                                break;
                            }
                        }
                    }
                    if (!next) {
                        next = std::make_shared<std::vector<uint8_t>>(byteLen);
                        std::lock_guard guard(lock);
                        for (auto &slot : pool) {
                            if (!slot) { slot = next; break; }
                        }
                    } else if (next->size() != byteLen) {
                        next->resize(byteLen);
                    }
                    memcpy(next->data(), pixels, byteLen);
                    {
                        std::lock_guard guard(lock);
                        frame = next;
                        generation++;
                        timestamp = duration_cast<nanoseconds>(now.time_since_epoch()).count();
                    }
                }
                events();
                if (tick != 0) {
                    std::unique_lock guard(lock);
                    wake.wait_until(guard, now+microseconds(16667), [&]{return stop || paused;});
                }
            }
        }
    }
};

int describe(ShinkiEmuDescriptor *d, Error *) {
    if (!d) return ShinkiEmuINVALID_ARGUMENT;
    static const Bytes formats[] = {bytes("cpz")};
    static const Bytes enc[] = {bytes("auto"), bytes("utf-8"), bytes("shift-jis"), bytes("gbk")};
    static const ShinkiEmuConfigField config[] = {
        {bytes("game_uuid"), bytes("Game ID"), {}, {ShinkiEmuVALUE_STRING}, 0,0,0,0,36,ShinkiEmuCONFIG_FLAG_ADVANCED},
        {bytes("font"), bytes("Font"), {}, {ShinkiEmuVALUE_STRING}, 0,0,0,0,4096,ShinkiEmuCONFIG_FLAG_FILE_PATH},
        {bytes("encoding"), bytes("Encoding"), {}, {ShinkiEmuVALUE_ENUM,0,0,0,enc[0]}, 0,0,0,0,32,0,enc,4}
    };
    *d = {{sizeof(*d),3}, bytes("cmvs"), bytes("lilas.cmvs"), bytes("0.1.0"),
          ShinkiEmuCAP_CPU_SURFACE, formats,1,config,3,bytes("LilaCMVS"),bytes("CMVS")};
    return 0;
}
int probe(Bytes root, ShinkiEmuProbeResult *out, Error *) {
    if (!out) return ShinkiEmuINVALID_ARGUMENT;
    NSString *rootPath = stringOf(root);
    if (!rootPath.length) return ShinkiEmuNO_MATCH;
    if (!resolveSubpathCI(rootPath, @[@"data", @"pack", @"script.cpz"], NO) ||
        !resolveSubpathCI(rootPath, @[@"data", @"pack", @"start.ps3"], NO)) {
        return ShinkiEmuNO_MATCH;
    }
    *out = {bytes("cmvs"),bytes("cpz"),9500,0};
    return 0;
}
NSDictionary *fontChoice(CmvsApple *h, NSString *custom) {
    // [Codex 2026-12-14] PingFangUI in iOS 26.5 has no usable face in ttf-parser.
    NSString *ariaBundle = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"AriaSCMVS.framework/Noto.otf"];
    NSString *legacyBundle = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"LilaCMVS.framework/Noto.otf"];
    for (NSString *path in @[custom ?: @"", ariaBundle ?: @"", legacyBundle ?: @""]) {
        if (!path.length || cmvs_apple_inspect_font(h,path.fileSystemRepresentation) < 0) continue;
        id faces = json(h);
        if (![faces isKindOfClass:[NSArray class]]) continue;
        for (id item in (NSArray *)faces) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *face = (NSDictionary *)item;
            if ([face[@"cjk"] respondsToSelector:@selector(intValue)] && [face[@"cjk"] intValue] == 2 && face[@"index"]) {
                return @{@"font":path,@"face":face[@"index"]};
            }
        }
    }
    return nil;
}
int start(const ShinkiEmuOpenRequest *r, ShinkiEmuOpenResult *out, Error *e) {
    if (!r || !out || r->header.version != 3 || r->header.size < sizeof(*r)) return ShinkiEmuINVALID_ARGUMENT;
    *out = {};
    @autoreleasepool {
        auto s = std::make_unique<Session>();
        if (!s->h) return fail(e, "无法初始化 CMVS 实例");
        s->epoch = r->session_epoch;
        s->host = r->host;
        NSString *root = [stringOf(r->game_path) stringByResolvingSymlinksInPath];
        NSMutableDictionary *args = [NSMutableDictionary dictionary];
        if (r->configuration && r->configuration_count > 0) {
            for (size_t i=0; i<r->configuration_count; ++i) {
                auto &cfg = r->configuration[i];
                NSString *key = stringOf(cfg.id);
                if (key.length) args[key] = stringOf(cfg.value.text);
            }
        }
        NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:args[@"game_uuid"] ?: @""];
        if (!uuid || !root.length) return fail(e,"缺少 CMVS 游戏标识或目录");
        NSString *sub = [@"AriaS/CMVS" stringByAppendingPathComponent:uuid.UUIDString];
        auto directory = ^NSString *(NSSearchPathDirectory type) {
            NSString *base = NSSearchPathForDirectoriesInDomains(type, NSUserDomainMask, YES).firstObject ?: NSTemporaryDirectory();
            return [base stringByAppendingPathComponent:sub];
        };
        NSString *cache = directory(NSCachesDirectory);
        NSString *user = directory(NSApplicationSupportDirectory);
        auto h = s->h;
        BOOL hasMosaic = (resolveSubpathCI(root, @[@"Pk", @"Mosic.pk"], NO) != nil);
        cmvs_logf(ShinkiEmuLOG_INFO, "prepare", "SHINKI_EMU_CMVS_PREPARE start hasMosicPk=%d cache=%s",
                  hasMosaic ? 1 : 0, cache.UTF8String);
        auto prepT0 = Clock::now();
        if (aria_prepare(h,root.fileSystemRepresentation,cache.fileSystemRepresentation,(void *)r,cancelled) < 0)
            return cancelled((void *)r) ? ShinkiEmuCANCELLED : fail(e,cmvs_apple_text(h));
        auto prepMs = duration_cast<milliseconds>(Clock::now() - prepT0).count();
        NSDictionary *prepInfo = dictJson(h);
        id rawOverlay = prepInfo[@"cache"];
        NSString *overlay = [rawOverlay isKindOfClass:[NSString class]] ? (NSString *)rawOverlay : @"";
        cmvs_logf(ShinkiEmuLOG_INFO, "prepare", "SHINKI_EMU_CMVS_PREPARE ok elapsedMs=%lld overlay=%s",
                  (long long)prepMs, overlay.length ? overlay.lastPathComponent.UTF8String : "(none)");
        NSMutableDictionary *cfg = [fontChoice(h,args[@"font"]) mutableCopy];
        if (!cfg) return fail(e,"未找到可读的中日文字体，请在游戏设置中指定 CJK 字体");
        NSString *encArg = [args[@"encoding"] isKindOfClass:[NSString class]] && [args[@"encoding"] length] ? args[@"encoding"] : @"auto";
        int faceIndex = [cfg[@"face"] respondsToSelector:@selector(intValue)] ? [cfg[@"face"] intValue] : 0;
        cmvs_logf(ShinkiEmuLOG_INFO, "open", "SHINKI_EMU_CMVS_OPEN font=%s face=%d encoding=%s",
                  [cfg[@"font"] isKindOfClass:[NSString class]] ? [(NSString *)cfg[@"font"] lastPathComponent].UTF8String : "(nil)",
                  faceIndex, encArg.UTF8String);
        [cfg addEntriesFromDictionary:@{@"root":root,@"user":user,@"cache":overlay,@"encoding":encArg,
          @"game_savedata":@NO,@"native_audio":@YES,@"metal":@NO,@"skip_auto_resume":@NO,
          @"continue_without_snapshot":@NO,@"block_presumed":@NO,@"block_unreviewed":@NO}];
        NSData *data = [NSJSONSerialization dataWithJSONObject:cfg options:0 error:nil];
        if (!data) return fail(e, "CMVS 配置序列化失败");
        NSString *config = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!config.length) return fail(e, "CMVS 配置编码失败");
        if (cancelled((void *)r)) return ShinkiEmuCANCELLED;
        if (cmvs_apple_open(h,config.UTF8String) < 0) return fail(e,cmvs_apple_text(h));
        NSDictionary *openInfo = dictJson(h);
        id rawSize = openInfo[@"size"];
        if (![rawSize isKindOfClass:[NSArray class]] || [(NSArray *)rawSize count] < 2) {
            return fail(e, "invalid CMVS surface metadata");
        }
        NSArray *size = (NSArray *)rawSize;
        uint32_t w = [size[0] respondsToSelector:@selector(unsignedIntValue)] ? [size[0] unsignedIntValue] : 0;
        uint32_t height = [size[1] respondsToSelector:@selector(unsignedIntValue)] ? [size[1] unsignedIntValue] : 0;
        if (!w || !height || w > 16384 || height > 16384 || (uint64_t)w*height*4 > ShinkiEmuMAX_FRAME_BYTES)
            return fail(e,"invalid CMVS surface");
        cmvs_logf(ShinkiEmuLOG_INFO, "open", "SHINKI_EMU_CMVS_READY surface=%ux%u", w, height);
        s->surface = {ShinkiEmuSURFACE_CPU,ShinkiEmuPIXEL_RGBA8,ShinkiEmuCOLOR_SRGB,ShinkiEmuALPHA_OPAQUE,
                      ShinkiEmuROWS_TOP_DOWN,{w,height},{w,height},4ull*w};
        try { s->worker = std::thread(&Session::run,s.get()); }
        catch (const std::exception &ex) { return fail(e,ex.what()); }
        *out = {s.get(),1,1,s->surface};
        s.release();
        return 0;
    }
}

int input(void *ptr, const ShinkiEmuInputEvent *events, size_t count, Error *) {
    if (!ptr || (count > 0 && !events)) return ShinkiEmuINVALID_ARGUMENT;
    auto &s = *static_cast<Session *>(ptr);
    std::lock_guard guard(s.lock);
    if (s.paused) return 0;
    for (size_t n=0; n<count; ++n) {
        const auto &ev = events[n];
        Input i{0,ev.pressed != 0,false,ev.x,ev.y};
        // [Codex 2026-12-14] 原 ev.button == 2 ? 2 : 1 把右键映成了中键。
        if (ev.kind == ShinkiEmuINPUT_POINTER_BUTTON || ev.kind == ShinkiEmuINPUT_POINTER_CANCEL) {
            i.cancel = ev.kind == ShinkiEmuINPUT_POINTER_CANCEL;
            i.point = !i.cancel;
            switch (ev.button) {
                case ShinkiEmuBUTTON_PRIMARY: i.key = 1; break;
                case ShinkiEmuBUTTON_MIDDLE: i.key = 2; break;
                case ShinkiEmuBUTTON_SECONDARY: i.key = 3; break;
                default: continue;
            }
        } else if (ev.kind == ShinkiEmuINPUT_POINTER_MOVE) {
            i.point = true;
            if (!s.pending.empty() && !s.pending.back().key) s.pending.pop_back();
        } else if (ev.kind == ShinkiEmuINPUT_WHEEL && ev.y != 0) {
            i.key = ev.y > 0 ? 4 : 5;
            i.down = true;
        } else if (ev.kind == ShinkiEmuINPUT_KEY) {
            NSString *key = stringOf(ev.physical_key);
            // [AGT-Neon 2026-12-14] Map physical keys to CMVS CodeInput indices (not Windows VK codes).
            i.key = [@{@"Enter":@22,@"Escape":@25,@"Space":@26,@"ControlLeft":@24,@"ControlRight":@24,
                      @"ShiftLeft":@23,@"ShiftRight":@23,@"PageUp":@27,@"PageDown":@28,
                      @"ArrowUp":@33,@"ArrowDown":@34,@"ArrowLeft":@35,@"ArrowRight":@36}[key ?: @""] unsignedIntValue];
            if (!i.key) continue;
        } else continue;
        if (s.pending.size() >= 512) return ShinkiEmuCAPACITY;
        s.pending.push_back(i);
    }
    return 0;
}
int control(void *ptr, uint32_t code, Error *) {
    if (!ptr) return ShinkiEmuINVALID_ARGUMENT;
    auto &s = *static_cast<Session *>(ptr);
    if (code != ShinkiEmuCONTROL_PAUSE && code != ShinkiEmuCONTROL_RESUME) return ShinkiEmuUNSUPPORTED;
    std::lock_guard guard(s.lock);
    s.paused = code == ShinkiEmuCONTROL_PAUSE;
    if (s.paused) s.pending.clear();
    s.wake.notify_one();
    return 0;
}
int state(void *ptr, ShinkiEmuSessionState *out, Error *) {
    if (!ptr || !out) return ShinkiEmuINVALID_ARGUMENT;
    auto &s = *static_cast<Session *>(ptr);
    std::lock_guard guard(s.lock);
    *out = s.status;
    if (s.paused && out->state == ShinkiEmuSESSION_RUNNING) out->state = ShinkiEmuSESSION_PAUSED;
    return 0;
}
int frame(void *ptr, ShinkiEmuFrameIdentity prev, ShinkiEmuFrameSurface *out, Error *) {
    if (!ptr || !out) return ShinkiEmuINVALID_ARGUMENT;
    auto &s = *static_cast<Session *>(ptr);
    std::lock_guard guard(s.lock);
    *out = {};
    if (!s.frame) return 0;
    out->identity = {s.epoch,1,s.generation};
    out->info = s.surface;
    out->timestamp_ns = s.timestamp;
    if (prev.session_epoch == s.epoch && prev.output_epoch == 1 && prev.generation == s.generation) {
        out->state = ShinkiEmuFRAME_UNCHANGED;
        return 0;
    }
    auto lease = new(std::nothrow) Frame(s.frame);
    if (!lease) return ShinkiEmuCORE_ERROR;
    out->state = ShinkiEmuFRAME_READY;
    out->cpu = {{s.frame->data(),s.frame->size()},lease,[](void *p){delete static_cast<Frame *>(p);}};
    return 0;
}
void cancel(void *ptr) {
    if (!ptr) return;
    auto &s = *static_cast<Session *>(ptr);
    // [Codex 2026-12-14] 同步暂停等待的谓词，避免退出时漏掉唤醒。
    { std::lock_guard guard(s.lock); s.stop = true; }
    s.wake.notify_all();
}
int finish(void *ptr, Error *e) {
    if (!ptr) return ShinkiEmuINVALID_ARGUMENT;
    std::unique_ptr<Session> s(static_cast<Session *>(ptr));
    cancel(ptr);
    if (s->worker.joinable()) s->worker.join();
    if (cmvs_apple_save_preferences(s->h) < 0) return fail(e,cmvs_apple_text(s->h));
    return 0;
}
const ShinkiEmuCoreApi api = {
    {sizeof(ShinkiEmuCoreApi),3}, initialize_core,
    describe,probe,start,input,control,state,frame,cancel,finish,
    [](Bytes name, uint32_t version, const void **out) {
        static const ShinkiEmuHeader cancelAPI{sizeof(ShinkiEmuHeader),ShinkiEmuINPUT_POINTER_CANCEL_VERSION};
        if (!out) return ShinkiEmuINVALID_ARGUMENT;
        *out = nullptr;
        if (version != cancelAPI.version || ![stringOf(name) isEqual:@"shinki.emu.input_pointer_cancel"])
            return ShinkiEmuUNSUPPORTED;
        *out = &cancelAPI;
        return 0;
    }
};
}
extern "C" __attribute__((visibility("default"))) int shinki_emu_query(uint32_t v, const ShinkiEmuCoreApi **out) {
    if (!out) return ShinkiEmuINVALID_ARGUMENT;
    *out = v == 3 ? &api : nullptr;
    return *out ? 0 : ShinkiEmuUNSUPPORTED;
}
