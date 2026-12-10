// [Muse 2026-12-11] 新建，依据：docs/ONS-PLAN.md 步骤 2（剥 SDL：把窗口/音频/输入换成
// Shinki 宿主提供的回调）与步骤 3（先跑通“无音频、无输入”的最小渲染路径设计）。
// 状态：接口定义（设计阶段），步骤 2 在 fork 内实现 SDL 桩层时再真正接线；
// 本文件不依赖任何上游头文件，可单独语法检查。
// 已核实的上游事实（2026-12-11 上游检查）：
//   - ONScripter 画到 SDL_Window + SDL_Texture，经 GlesRenderer（USE_GLES，
//     renderer/gles_renderer.h）走 GLES2；窗口/纹理/上下文都由 SDL 创建。
//   - 音频经 SDL_mixer（ONS_MIX_CHANNELS 50 + 4 extra，ONScripter.h）。
//   - 输入经 SDL 事件泵（SDL_PollEvent）；主循环在 executeLabel() 内阻塞。
//   - libretro 端口（src/onsyuri_libretro/SDL_libretro.c）已证明：SDL 接口
//     可以由桩层实现，画面/音频/输入走宿主回调——本接口沿用同一思路。
//   - 视频可用上游已有的 ons.setVideoOff() 关闭（--no-video 同款）。
#ifndef LILAONS_HOST_H
#define LILAONS_HOST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---------------------------------------------------------------------------
// Input events: shim queue -> SDL stub event pump.
// The shim fills these from CoreApi.input (host thread); the stub drains
// them in its SDL_PollEvent implementation (engine thread). Coordinates are
// pixels in the displayed frame; the stub maps frame -> game coordinates
// once (ABI header: "Core applies its own frame-to-game/UI mapping once").
// Key names are winit code names (KeyA, Digit1, Enter, Space, Escape).
// ---------------------------------------------------------------------------

typedef enum lilaons_input_kind {
    LILAONS_INPUT_KEY = 1,
    LILAONS_INPUT_POINTER_MOVE = 2,
    LILAONS_INPUT_POINTER_BUTTON = 3,
    LILAONS_INPUT_WHEEL = 4
} lilaons_input_kind;

typedef struct lilaons_input_event {
    uint32_t kind;       // lilaons_input_kind
    bool pressed;        // key / button down (false = up)
    bool repeat;         // key auto-repeat
    uint32_t button;     // pointer: 1 primary / 2 secondary / 3 middle
    char key[32];        // key: winit physical-key name, NUL-terminated
    double x;            // pointer: frame pixels; wheel: x detents
    double y;            // pointer: frame pixels; wheel: y detents
} lilaons_input_event;

// Drain one queued input event. Returns 1 and fills *out when an event was
// available, 0 when the queue is empty. Called by the stub's SDL_PollEvent.
// Implemented in shinki_ons_shim.cpp (drains the live session's queue;
// returns 0 when no session is live).
int lilaons_shim_poll_input(lilaons_input_event *out);

// True while CoreApi.control(CONTROL_PAUSE) is in effect. The stub's event
// pump checks this between frames and stops presenting (GlesRenderer has
// pause()/resume(); the stub calls them here). Implemented in
// shinki_ons_shim.cpp (reads the live session's paused flag).
bool lilaons_shim_is_paused(void);

// ---------------------------------------------------------------------------
// Frame delivery: SDL stub -> shim double buffer.
// The stub owns an offscreen GLES FBO (no on-screen window on iOS: the host
// draws the CPU RGBA frame into its own Metal texture). After the engine
// finishes a frame, the stub calls lilaons_sdl_present().
// ---------------------------------------------------------------------------

// Create the stub's offscreen surface for a game of width x height.
// Returns 0 on success, non-zero with the reason logged via diagnostics.
// Called once from the engine thread after ons.init() reports the size
// (ons.getWidth()/getHeight()).
int lilaons_sdl_init_surface(uint32_t width, uint32_t height);

// Copy the finished frame out of the FBO with glReadPixels (RGBA8,
// top-down, stride = width*4) into the shim's back buffer and swap it to
// the front, bumping the generation that CoreApi.frame() reports.
// Returns 0 on success. Called by the stub at the end of each presented
// frame; never called while paused.
int lilaons_sdl_present(void);

// Tear the stub surface down (close path). Safe to call twice.
void lilaons_sdl_shutdown(void);

// ---------------------------------------------------------------------------
// Audio: NULL SINK in phase 1 (explicit, not an oversight).
// SDL_mixer calls from ONScripter land in the stub and are dropped:
// Mix_OpenAudio succeeds, Mix_PlayChannel/Mix_HaltChannel are no-ops.
// Rationale: audio needs a CoreAudio/AudioUnit sink plus BGM/voice
// channel mapping; wiring it before the first frame renders would couple
// the two riskiest parts. Step 2b adds lilaons_sdl_audio_push() here.
// No audio function is declared in this header until that step.
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Minimal render path (phase 1: no audio, no input, no video).
//   host open(game_path)
//     -> shim spawns the engine thread
//     -> engine thread: lilaons_run_engine(root, save_dir, "gbk")
//     -> ons.openScript() / ons.init() ; video off via setVideoOff()
//     -> stub creates the offscreen FBO (lilaons_sdl_init_surface, size
//        from ons.getWidth()/getHeight())
//     -> ons.executeLabel() runs; each finished frame the stub calls
//        lilaons_sdl_present() (glReadPixels -> shim back buffer -> swap)
//     -> host frame(): generation advanced => FRAME_READY with a CPU lease
//        over the front buffer (RGBA8 top-down); otherwise FRAME_UNCHANGED
//   host input()/control() only queue events / set flags; the stub drains
//   them via lilaons_shim_poll_input() / lilaons_shim_is_paused().
//   host close(): cancel flag -> engine thread exits -> join -> free.
// Open questions for step 2 (do NOT guess — resolve against the fork):
//   Q1. Exact SDL call inventory: generate from the undefined-symbol list
//       at first link time (nm -u), not from memory. Expected families:
//       window/renderer/texture, events, timer, audio (null sink), ttf,
//       image, mixer — but the list is the linker's, not this header's.
//   Q2. Readback cost: glReadPixels per frame at 800x600 RGBA8 is ~2MB;
//       measure on device; if it is too slow, present every other frame
//       or move the readback to a PBO before optimizing anything else.
//   Q3. ONScripter's internal frame pacing (vsync/SDL_Delay) under a
//       headless pump: the stub's SDL_Delay must sleep, not spin, or the
//       engine thread burns CPU while the host is backgrounded.
//   Q4. Font file: ONScripter needs a TTF (--font). Phase 1 uses the
//       game's bundled font if present, else the host-supplied default
//       font path passed through open() configuration (TODO in describe).
// ---------------------------------------------------------------------------

#ifdef __cplusplus
} // extern "C"
#endif

#endif // LILAONS_HOST_H
