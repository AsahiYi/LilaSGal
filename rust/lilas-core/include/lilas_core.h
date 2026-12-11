#ifndef LILAS_CORE_H
#define LILAS_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ============================================================================
 * LilaSGal Core & Engine Host C ABI v1 (Clean-room, Zero-GPL)
 * ============================================================================
 * Threading:
 *   - Core utility calls (probe/backup/patch) are thread-safe and reentrant.
 *   - Engine session calls run on the host's dedicated owner/main thread unless
 *     explicitly documented otherwise.
 * Memory:
 *   - Any `char*` returned by `lilas_*` functions MUST be freed exactly once
 *     via `lilas_string_free`.
 * ========================================================================== */

#define LILAS_CORE_ABI_VERSION 1u

typedef enum lilas_status_t {
    LILAS_OK = 0,
    LILAS_ERR_INVALID_ARG = -1,
    LILAS_ERR_NOT_FOUND = -2,
    LILAS_ERR_IO = -3,
    LILAS_ERR_UNSUPPORTED = -4,
    LILAS_ERR_BUDGET_EXCEEDED = -5,
    LILAS_ERR_ALREADY_EXISTS = -6,
    LILAS_ERR_INTERNAL = -99
} lilas_status_t;

/* Three-mode rendering contract shared across all future engine frameworks. */
typedef enum lilas_render_mode_t {
    LILAS_RENDER_UNKNOWN = 0,
    /* Mode A: Host borrows a CAMetalLayer-backed UIView* to the engine (wgpu). */
    LILAS_RENDER_NATIVE_VIEW = 1,
    /* Mode B: Engine produces RGBA8 frames; host Metal renderer uploads & upscales. */
    LILAS_RENDER_CPU_RGBA8 = 2,
    /* Mode C: Host runs the project inside an isolated WKWebView (TyranoScript). */
    LILAS_RENDER_WEBVIEW = 3
} lilas_render_mode_t;

typedef enum lilas_text_encoding_t {
    LILAS_ENCODING_AUTO = 0,
    LILAS_ENCODING_SJIS = 1,   /* CP932 / Shift-JIS */
    LILAS_ENCODING_GBK = 2,    /* CP936 / Simplified Chinese */
    LILAS_ENCODING_BIG5 = 3,   /* CP950 / Traditional Chinese */
    LILAS_ENCODING_UTF8 = 4
} lilas_text_encoding_t;

typedef enum lilas_input_kind_t {
    LILAS_INPUT_POINTER_MOVE = 1,
    LILAS_INPUT_POINTER_DOWN = 2,
    LILAS_INPUT_POINTER_UP = 3,
    LILAS_INPUT_POINTER_CANCEL = 4,
    LILAS_INPUT_WHEEL = 5,
    LILAS_INPUT_KEY_DOWN = 6,
    LILAS_INPUT_KEY_UP = 7,
    LILAS_INPUT_TEXT = 8
} lilas_input_kind_t;

typedef struct lilas_input_event_t {
    uint32_t struct_size;
    uint32_t kind;        /* lilas_input_kind_t */
    float x;              /* normalized or drawable pixel X */
    float y;              /* normalized or drawable pixel Y */
    float delta_y;        /* wheel delta: >0 scroll up (backlog), <0 down */
    int32_t button;       /* 0 = left/primary, 1 = right/menu, 2 = middle */
    uint32_t key_code;    /* platform-neutral logical key code */
    uint32_t modifiers;   /* bit0=shift, bit1=ctrl, bit2=alt */
} lilas_input_event_t;

typedef struct lilas_frame_rgba8_t {
    uint32_t struct_size;
    uint32_t width;
    uint32_t height;
    uint32_t stride_bytes;
    uint64_t generation;
    const uint8_t *pixels;
} lilas_frame_rgba8_t;

typedef struct lilas_session_config_t {
    uint32_t struct_size;
    uint32_t abi_version;
    const char *game_root_utf8;
    const char *save_root_utf8;
    const char *patch_root_utf8;  /* optional overlay directory, may be NULL */
    const char *font_path_utf8;   /* optional TTF/OTF/TTC path, may be NULL */
    uint32_t encoding;            /* lilas_text_encoding_t */
    uint32_t flags;               /* bit0 = muted, bit1 = hidpi_text */
    void *native_view;            /* UIView* for LILAS_RENDER_NATIVE_VIEW, else NULL */
    uint32_t surface_width_px;
    uint32_t surface_height_px;
    double scale_factor;
} lilas_session_config_t;

/* Uniform vtable exported by each embedded engine .framework in Stage 1+. */
typedef struct lilas_engine_provider_v1_t {
    uint32_t struct_size;
    uint32_t abi_version;
    const char *engine_id_utf8;
    const char *display_name_utf8;
    const char *license_spdx_utf8;
    uint32_t render_mode;         /* lilas_render_mode_t */

    int32_t (*create)(const lilas_session_config_t *config, void **out_session);
    int32_t (*step)(void *session, uint32_t dt_ms);
    int32_t (*resize)(void *session, uint32_t width_px, uint32_t height_px, double scale);
    int32_t (*send_input)(void *session, const lilas_input_event_t *event);
    int32_t (*set_paused)(void *session, uint32_t paused);
    /* Only required when render_mode == LILAS_RENDER_CPU_RGBA8; may be NULL otherwise. */
    int32_t (*acquire_frame)(void *session, lilas_frame_rgba8_t *out_frame);
    void (*destroy)(void *session);
} lilas_engine_provider_v1_t;

/* ============================================================================
 * Core Utility Functions (exported by liblilas_core.a / LilaSCore.xcframework)
 * ========================================================================== */

uint32_t lilas_core_abi_version(void);

/* Returns UTF-8 version & build string (e.g. "0.1.0 (lilas-core abi v1)"). */
char *lilas_core_version_string(void);

/* Frees any heap string returned by lilas_core_* functions. Safe on NULL. */
void lilas_string_free(char *ptr);

/* Inspects a game directory with bounded I/O and returns a UTF-8 JSON object:
 * {
 *   "engine_id": "krkr" | "siglus" | "ethornell" | ... | "unknown",
 *   "engine_name": "...",
 *   "render_mode": "native_view" | "cpu_rgba8" | "webview" | "unknown",
 *   "stage": 1 | 2 | 3 | 0,
 *   "confidence": 0..100,
 *   "title": "...",
 *   "entry_file": "...",
 *   "cover_rel_path": "...",
 *   "recommended_encoding": "gbk" | "sjis" | "utf8" | "big5",
 *   // [Muse 2026-12-11] 原文："recommended_encoding": "gbk" | "sjis" | "utf8"。
 *   // 原因：detector 对繁体游戏实际返回 "big5"（见 rust/lilas-core/src/detector.rs），
 *   // 旧注释漏了 big5；只改注释，行为不变。Swift 侧 TextEncodingOption 已有 big5。
 *   "needs_startup_tjs": true | false,
 *   "signals": ["..."],
 *   "candidates": [{"engine_id":"...", "engine_name":"...", "confidence":90}]
 * }
 */
char *lilas_detect_game_json(const char *game_root_utf8);

/* Ensures KiriKiri games missing `startup.tjs` get a safe minimal launcher script.
 * Never overwrites an existing `startup.tjs` (returns LILAS_ERR_ALREADY_EXISTS). */
int32_t lilas_ensure_krkr_startup_tjs(const char *game_root_utf8);

/* Copies a game's save directory into a timestamped backup directory safely.
 * Rejects symlinks and path traversal. Returns LILAS_OK or negative lilas_status_t. */
int32_t lilas_backup_save_dir(const char *save_dir_utf8, const char *backup_dir_utf8);

/* Restores a backup directory back into target save directory safely. */
int32_t lilas_restore_save_dir(const char *backup_dir_utf8, const char *save_dir_utf8);

#ifdef __cplusplus
}
#endif

#endif /* LILAS_CORE_H */
