// In-game overlay menu built with Dear ImGui (Metal renderer on macOS, Vulkan elsewhere; input fed from SDL events).
//
// Threads: SDL events arrive on the main thread and are queued; the menu is laid out and drawn on the
// render thread inside backend_present, after the game image, into the same drawable.
#ifdef __APPLE__
#import <Metal/Metal.h>
#endif
#include <SDL3/SDL.h>
#include <math.h>
#include <pthread.h>
#include <atomic>
#include <string>
#include <vector>

#include "imgui.h"
#include "option_rows.h"
#include "imgui_internal.h"  // (NavCursorVisible)
#include "osk.h"
#include "pad_nav.h"
#include "../text_utf8.h"
#include "text_clipboard.h"
#include "theme.h"
#include "../hle/cheatvm.h"
#ifdef __APPLE__
#include "imgui_impl_metal.h"
#else
#include "imgui_impl_vulkan.h"
extern "C" bool vk_imgui_backend_init(void);  // runtime/nvn/vulkan/imgui_glue.cpp
extern "C" uint64_t vk_imgui_pipeline(void);  // (0: ImGui's own; imgui_glue.cpp)
#endif

extern "C" {
#include "../hle.h"
#include "../settings.h"
#include "menu.h"
void input_reset(void);
void save_editor_draw(float scale);  // save_editor.mm
extern "C" int game_in_play(void);  // hle/warp.c
void save_editor_on_open(void);
void rando_tab_draw(float scale);
void launcher_mods_tab(float scale);  // launcher.mm: Settings > Mods, on the start screen
bool warp_tab_draw(float scale);  // warp_tab.mm: true when a warp started
extern "C" void cheats_draw(float scale);  // cheats.mm
extern "C" void difficulty_draw(float scale);  // difficulty.mm
void controls_bindings_draw(float scale);  // controls_ui.mm
#include "../input_bind.h"
#include "../paths.h"
#include "../gamebuild.h"
#include "../services/nfp.h"
}

// ------------------------------------------------------------------ state shared with the main thread
static std::atomic<bool> g_open{false};
static std::atomic<bool> g_notice_active{false};
static pthread_mutex_t notice_lock = PTHREAD_MUTEX_INITIALIZER;
static char notice_text[2048];
extern "C" void menu_notice(const char *text) {
    pthread_mutex_lock(&notice_lock);
    snprintf(notice_text, sizeof notice_text, "%s", text);
    g_notice_active.store(true);
    pthread_mutex_unlock(&notice_lock);
}
static std::atomic<bool> g_text_busy{false};  // a text field / the on-screen keyboard has the keys (render thread: ui_text_busy)
static std::atomic<bool> g_want_fullscreen_apply{false};

struct QEvent {
    enum { KEY, PAD_FACE, ANALOG, MOUSE_POS, MOUSE_BUTTON, WHEEL, TEXT, FOCUS, RELEASE_ALL } kind;
    ImGuiKey key;
    bool down;
    float value, x, y;
    int button;
    char text[32];
};
static pthread_mutex_t q_lock = PTHREAD_MUTEX_INITIALIZER;
static std::vector<QEvent> q_events;
static float g_pixel_density = 1;
static UiStick g_stick;

static void push(const QEvent &e) {
    pthread_mutex_lock(&q_lock);
    q_events.push_back(e);
    pthread_mutex_unlock(&q_lock);
}

bool menu_is_open(void) { return g_open.load(); }
static void set_open(bool open);
extern "C" void menu_test_open(void) {
    set_open(true);
    if (getenv("LARECOMP_MENU_TAB")) {
        extern int g_tab_request_ext;
        extern void menu_tabs_focus_id(int id);
        int tab = atoi(getenv("LARECOMP_MENU_TAB"));
        g_tab_request_ext = tab;
        menu_tabs_focus_id(tab);
    }
}

void menu_tabs_focus(bool first_tab);
static void set_open(bool open) {
    if (open == g_open.load()) return;
    g_open.store(open);
    input_reset();  // nothing held while the menu had focus leaks into the game
    bind_capture_cancel();
    { QEvent q = {}; q.kind = QEvent::RELEASE_ALL; push(q); }
    if (open) {
        save_editor_on_open();
        nfp_rescan_amiibos();
        static bool opened;  // the controller's cursor: the first tab (Controls) the first time this session, later the
        menu_tabs_focus(!opened);  // selected one
        opened = true;
    }
    else { settings_save(); osk_cancel(); g_text_busy = false; }
}

static ImGuiKey key_from_scancode(SDL_Scancode sc) {
    switch (sc) {
    case SDL_SCANCODE_UP: return ImGuiKey_UpArrow;
    case SDL_SCANCODE_DOWN: return ImGuiKey_DownArrow;
    case SDL_SCANCODE_LEFT: return ImGuiKey_LeftArrow;
    case SDL_SCANCODE_RIGHT: return ImGuiKey_RightArrow;
    case SDL_SCANCODE_RETURN: return ImGuiKey_Enter;
    case SDL_SCANCODE_KP_ENTER: return ImGuiKey_KeypadEnter;
    case SDL_SCANCODE_SPACE: return ImGuiKey_Space;
    case SDL_SCANCODE_TAB: return ImGuiKey_Tab;
    case SDL_SCANCODE_BACKSPACE: return ImGuiKey_Backspace;
    case SDL_SCANCODE_DELETE: return ImGuiKey_Delete;
    case SDL_SCANCODE_HOME: return ImGuiKey_Home;
    case SDL_SCANCODE_END: return ImGuiKey_End;
    case SDL_SCANCODE_PAGEUP: return ImGuiKey_PageUp;
    case SDL_SCANCODE_PAGEDOWN: return ImGuiKey_PageDown;
    case SDL_SCANCODE_LSHIFT: return ImGuiKey_LeftShift;
    case SDL_SCANCODE_RSHIFT: return ImGuiKey_RightShift;
    case SDL_SCANCODE_LCTRL: return ImGuiKey_LeftCtrl;
    case SDL_SCANCODE_RCTRL: return ImGuiKey_RightCtrl;
    case SDL_SCANCODE_LGUI: return ImGuiKey_LeftSuper;
    case SDL_SCANCODE_RGUI: return ImGuiKey_RightSuper;
    case SDL_SCANCODE_A: return ImGuiKey_A;
    case SDL_SCANCODE_C: return ImGuiKey_C;
    case SDL_SCANCODE_V: return ImGuiKey_V;
    case SDL_SCANCODE_X: return ImGuiKey_X;
    case SDL_SCANCODE_Z: return ImGuiKey_Z;
    case SDL_SCANCODE_Q: return ImGuiKey_Q;  // previous tab
    case SDL_SCANCODE_E: return ImGuiKey_E;  // next tab
    default: return ImGuiKey_None;
    }
}

// ---- software keyboard (runtime/hle/swkbd.c: the game's name entry etc.) --------------------------------------
// The game thread waits in menu_keyboard_run (re-presenting the last frame); this dialog takes the text: typed
// directly when the player last used a keyboard, an on-screen keyboard (d-pad + A, B deletes, Start / + OK) when
// they last used a controller.
static std::atomic<int> g_kbd{0};  // 1 open, 2 confirmed, 3 cancelled
static std::atomic<bool> g_last_pad{false};
static char g_kbd_text[96];
static int g_kbd_max = 8;
static bool capturing() { return g_notice_active.load() || g_open.load() || g_kbd.load() == 1; }
// The game gets no input while this is true (runtime/hle/input.c): menu or name entry up.
extern "C" bool menu_input_captured(void) { return g_notice_active.load() || capturing(); }

bool menu_handle_event(const SDL_Event *e) {
    clipboard_service(e->type == SDL_EVENT_KEY_DOWN || e->type == SDL_EVENT_MOUSE_BUTTON_DOWN || e->type == SDL_EVENT_WINDOW_FOCUS_GAINED);
    if (e->type == SDL_EVENT_WINDOW_FOCUS_LOST || e->type == SDL_EVENT_WINDOW_FOCUS_GAINED) {
        QEvent q = {}; q.kind = QEvent::FOCUS; q.down = e->type == SDL_EVENT_WINDOW_FOCUS_GAINED; push(q);
    }

    if (g_notice_active.load() &&
        ((e->type == SDL_EVENT_KEY_DOWN && !e->key.repeat &&
          (e->key.scancode == SDL_SCANCODE_RETURN || e->key.scancode == SDL_SCANCODE_ESCAPE)) ||
         (e->type == SDL_EVENT_GAMEPAD_BUTTON_DOWN &&
          (e->gbutton.button == SDL_GAMEPAD_BUTTON_SOUTH || e->gbutton.button == SDL_GAMEPAD_BUTTON_EAST)))) {
        g_notice_active.store(false);
        input_reset();
        return true;
    }
    static bool back_down, start_down;
    if (g_open.load() && bind_capture_event(e)) return true;  // Controls tab waiting for a new binding: it takes the press
    if (e->type == SDL_EVENT_KEY_DOWN) g_last_pad = false;
    if (e->type == SDL_EVENT_GAMEPAD_BUTTON_DOWN) g_last_pad = true;
    if (g_kbd.load() == 1 && e->type == SDL_EVENT_KEY_DOWN && !e->key.repeat) {  // Enter confirms, Esc cancels
        if (e->key.scancode == SDL_SCANCODE_RETURN || e->key.scancode == SDL_SCANCODE_KP_ENTER) { g_kbd = 2; return true; }
        if (e->key.scancode == SDL_SCANCODE_ESCAPE) { g_kbd = 3; return true; }
    }
    if (g_kbd.load() == 1 && e->type == SDL_EVENT_GAMEPAD_BUTTON_DOWN && e->gbutton.button == SDL_GAMEPAD_BUTTON_START) {
        g_kbd = 2;
        return true;
    }
    // typing (a text field, the on-screen keyboard, the name entry): keys are text, not menu shortcuts
    bool typing = g_kbd.load() == 1 || (g_open.load() && g_text_busy.load());
    switch (e->type) {
    case SDL_EVENT_KEY_DOWN:
        if (!e->key.repeat && (e->key.scancode == SDL_SCANCODE_F1 ||
                               (e->key.scancode == SDL_SCANCODE_ESCAPE && !g_open.load()))) {
            if (!typing) set_open(!g_open.load());  // (Esc with the menu open goes to ImGui below: it cancels a field)
            return true;
        }
        if (!e->key.repeat && (e->key.scancode == SDL_SCANCODE_F11 ||
                               (e->key.scancode == SDL_SCANCODE_RETURN && (e->key.mod & (SDL_KMOD_ALT | SDL_KMOD_GUI))) ||
                               (e->key.scancode == SDL_SCANCODE_F && (e->key.mod & SDL_KMOD_GUI) && (e->key.mod & SDL_KMOD_CTRL)))) {
            g_settings.fullscreen = !g_settings.fullscreen;
            g_want_fullscreen_apply.store(true);
            settings_save();
            return true;
        }
        /* fallthrough */
    case SDL_EVENT_KEY_UP: {
        if (!capturing()) return false;
        bool down = e->type == SDL_EVENT_KEY_DOWN;
        if (down && e->key.scancode == SDL_SCANCODE_ESCAPE) {  // Esc: back out of popups, else close
            QEvent q = {};
            q.kind = QEvent::KEY; q.key = ImGuiKey_Escape; q.down = true; push(q);
            q.down = false; push(q);
            return true;
        }
        ImGuiKey k = key_from_scancode(e->key.scancode);
        if (k != ImGuiKey_None) {
            // Modifier state first: ImGui (1.87+) takes Ctrl / Shift / Alt / Super only as ImGuiMod_* events, not from
            // the LeftCtrl etc. keys, so without these Ctrl+V / C / X / A / Z did nothing in text fields
            static const struct { ImGuiKey mod; SDL_Keymod sdl; } mods[] = {
                {ImGuiMod_Ctrl, SDL_KMOD_CTRL}, {ImGuiMod_Shift, SDL_KMOD_SHIFT},
                {ImGuiMod_Alt, SDL_KMOD_ALT}, {ImGuiMod_Super, SDL_KMOD_GUI}};
            for (const auto &m : mods) {
                QEvent q = {}; q.kind = QEvent::KEY; q.key = m.mod; q.down = (e->key.mod & m.sdl) != 0; push(q);
            }
            QEvent q = {}; q.kind = QEvent::KEY; q.key = k; q.down = down; push(q);
        }
        return true;
    }
    case SDL_EVENT_TEXT_INPUT:
        if (!capturing()) return false;
        { QEvent q = {}; q.kind = QEvent::TEXT; strlcpy(q.text, e->text.text, sizeof q.text); push(q); }
        return true;
    case SDL_EVENT_GAMEPAD_BUTTON_DOWN: case SDL_EVENT_GAMEPAD_BUTTON_UP: {
        bool down = e->type == SDL_EVENT_GAMEPAD_BUTTON_DOWN;
        {   // (diagnostic) LARECOMP_LOG_PAD=1: each controller button press / release as SDL reports it
            static int lp = -1;
            if (lp < 0) lp = getenv("LARECOMP_LOG_PAD") != NULL;
            if (lp) LOG("[pad] %s %s\n", SDL_GetGamepadStringForButton((SDL_GamepadButton)e->gbutton.button), down ? "down" : "up");
        }
        if (e->gbutton.button == SDL_GAMEPAD_BUTTON_BACK) back_down = down;
        if (e->gbutton.button == SDL_GAMEPAD_BUTTON_START) start_down = down;
        // Back + Start: not while L or R is held - the game's soft reset is L + R + Start + Back, and the menu taking the
        // combo made it hard to do - and not at all when it's turned off (Controls > Back + Start opens the menu)
        bool combo = back_down && start_down && g_settings.pad_menu_combo;
        if (combo) {
            SDL_Gamepad *gp = SDL_GetGamepadFromID(e->gbutton.which);
            if (gp && (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_LEFT_SHOULDER) ||
                       SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER)))
                combo = false;
        }
        // A Guide press while Back and Start are held is the controller's own chord, not the Guide button: several pads
        // (8BitDo ones among them) send Guide for Back + Start, which opened the menu even with the combo off.
        bool guide = e->gbutton.button == SDL_GAMEPAD_BUTTON_GUIDE && !(back_down && start_down);
        if (down && !typing && (combo || guide)) {
            set_open(!g_open.load());
            return true;
        }
        if (!capturing()) return false;
        int button = e->gbutton.button;
        if (is_face_button(button)) {
            QEvent q = {}; q.kind = QEvent::PAD_FACE; q.button = button; q.down = down; push(q);
        } else {
            ImGuiKey k = ui_pad_navigation_key(button);
            if (k != ImGuiKey_None) { QEvent q = {}; q.kind = QEvent::KEY; q.key = k; q.down = down; push(q); }
        }
        return true;
    }
    case SDL_EVENT_GAMEPAD_AXIS_MOTION: {
        if (!capturing()) return false;
        float v = e->gaxis.value / 32767.0f;
        QEvent q = {};
        q.kind = QEvent::ANALOG;
        switch (e->gaxis.axis) {
        case SDL_GAMEPAD_AXIS_LEFTX: case SDL_GAMEPAD_AXIS_LEFTY: {
            int was, d = ui_stick_dir(g_stick, e->gaxis.axis, v, &was);
            if (d == was) break;
            static const ImGuiKey dpad[4] = {ImGuiKey_GamepadDpadLeft, ImGuiKey_GamepadDpadRight, ImGuiKey_GamepadDpadUp,
                                             ImGuiKey_GamepadDpadDown};
            static const ImGuiKey stick[4] = {ImGuiKey_GamepadLStickLeft, ImGuiKey_GamepadLStickRight,
                                              ImGuiKey_GamepadLStickUp, ImGuiKey_GamepadLStickDown};
            QEvent k = {};
            k.kind = QEvent::KEY;
            if (was >= 0) { k.key = dpad[was], k.down = false; push(k); q.key = stick[was], q.value = 0; push(q); }
            if (d >= 0) { k.key = dpad[d], k.down = true; push(k); q.key = stick[d], q.value = 1; push(q); }
            break;
        }
        case SDL_GAMEPAD_AXIS_LEFT_TRIGGER: q.key = ImGuiKey_GamepadL2; q.value = v; push(q); break;
        case SDL_GAMEPAD_AXIS_RIGHT_TRIGGER: q.key = ImGuiKey_GamepadR2; q.value = v; push(q); break;
        default: break;
        }
        return true;
    }
    case SDL_EVENT_MOUSE_MOTION:
        if (!capturing()) return false;
        { QEvent q = {}; q.kind = QEvent::MOUSE_POS; q.x = e->motion.x * g_pixel_density; q.y = e->motion.y * g_pixel_density; push(q); }
        return true;
    case SDL_EVENT_MOUSE_BUTTON_DOWN: case SDL_EVENT_MOUSE_BUTTON_UP:
        if (!capturing()) return false;
        {
            QEvent q = {};
            q.kind = QEvent::MOUSE_BUTTON;
            q.button = e->button.button == SDL_BUTTON_LEFT ? 0 : e->button.button == SDL_BUTTON_RIGHT ? 1 : 2;
            q.down = e->type == SDL_EVENT_MOUSE_BUTTON_DOWN;
            push(q);
        }
        return true;
    case SDL_EVENT_MOUSE_WHEEL:
        if (!capturing()) return false;
        { QEvent q = {}; q.kind = QEvent::WHEEL; q.x = e->wheel.x; q.y = e->wheel.y; push(q); }
        return true;
    default:
        return false;
    }
}

void menu_apply_window_requests(void *win) {
    clipboard_service(false);
    SDL_Window *w = (SDL_Window *)win;
    g_pixel_density = SDL_GetWindowPixelDensity(w);
    static bool text_input;
    bool want_text = capturing();
    if (want_text != text_input) {
        if (want_text) SDL_StartTextInput(w);
        else SDL_StopTextInput(w);
        text_input = want_text;
    }
    static bool first = true;
    if (first || g_want_fullscreen_apply.exchange(false)) {
        first = false;
        SDL_SetWindowFullscreen(w, g_settings.fullscreen);
    }
}

// ------------------------------------------------------------------ render thread
static bool g_inited;
static ImGuiContext *g_ctx;  // ours: the start screen (back to it after a reboot) has its own context
static ImFont *g_font, *g_font_big;
static ImFont *g_menu_font, *g_menu_font_big;  // the menu window (Baloo 2); everything else keeps g_font
static int g_tab, g_tab_request = -2;  // (-2: no request; -1 is the Prelaunch tab)
static int g_focus_tab = -99;  // put the nav cursor on this tab next frame (-100: the selected one; -99: none)
static int g_focus_frames;

// The start screen's Settings opening: the controller's cursor starts on the first tab the first time in a session,
// later on the tab that's selected
void menu_tabs_focus(bool first_tab) { g_focus_tab = first_tab ? -1 : -100, g_focus_frames = 0; }
void menu_tabs_focus_id(int id) { g_focus_tab = id, g_focus_frames = 0; }
int g_tab_request_ext = -1;

static void style_init(void) {
    ImGui::GetStyle() = ImGuiStyle();
    ImGuiStyle &s = ImGui::GetStyle();
    ImGui::StyleColorsDark();
    // Sharp classical low-rounding after Fire Emblem: Three Houses' Garreg Mach menus
    s.WindowRounding = 4; s.FrameRounding = 3; s.GrabRounding = 2; s.TabRounding = 2; s.ChildRounding = 3;
    s.PopupRounding = 3; s.ScrollbarRounding = 2;
    s.WindowPadding = ImVec2(24, 18); s.FramePadding = ImVec2(12, 7); s.ItemSpacing = ImVec2(12, 8);
    s.WindowBorderSize = 0; s.FrameBorderSize = 1; s.ScrollbarSize = 14;
    const ThemePalette &th = theme_current();
    ImVec4 *c = s.Colors;  // (theme.h: Garreg Mach obsidian, antique gold and royal crimson)
    c[ImGuiCol_WindowBg] = THEME_WINDOW;
    c[ImGuiCol_ChildBg] = THEME_CHILD;
    c[ImGuiCol_PopupBg] = THEME_POPUP;
    c[ImGuiCol_Border] = ImVec4(th.gold.x, th.gold.y, th.gold.z, 0.32f);
    c[ImGuiCol_Text] = THEME_TEXT;
    c[ImGuiCol_TextDisabled] = THEME_QUIET;
    c[ImGuiCol_FrameBg] = THEME_FRAME;
    c[ImGuiCol_FrameBgHovered] = THEME_HOVER;
    c[ImGuiCol_FrameBgActive] = THEME_ACTIVE;
    c[ImGuiCol_Button] = THEME_FRAME;
    c[ImGuiCol_ButtonHovered] = THEME_HOVER;
    c[ImGuiCol_ButtonActive] = THEME_ACTIVE;
    c[ImGuiCol_Header] = THEME_HOVER;
    c[ImGuiCol_HeaderHovered] = THEME_ACTIVE;
    c[ImGuiCol_HeaderActive] = THEME_ACTIVE;
    c[ImGuiCol_Tab] = THEME_TAB;
    c[ImGuiCol_TabHovered] = THEME_HOVER;
    c[ImGuiCol_TabSelected] = THEME_TAB_SELECTED;
    c[ImGuiCol_TabSelectedOverline] = THEME_GOLD;
    c[ImGuiCol_CheckMark] = THEME_GOLD;
    c[ImGuiCol_SliderGrab] = THEME_GOLD_DIM;
    c[ImGuiCol_SliderGrabActive] = THEME_GOLD;
    c[ImGuiCol_NavCursor] = THEME_GOLD;
    c[ImGuiCol_Separator] = THEME_SEPARATOR;
    c[ImGuiCol_TableRowBgAlt] = ImVec4(th.gold_bright.x, th.gold_bright.y, th.gold_bright.z, 0.04f);
    c[ImGuiCol_TitleBg] = c[ImGuiCol_TitleBgActive] = c[ImGuiCol_WindowBg];
}


// Korean game language only: merges a system font's Hangul into the font added just before (ImGui MergeMode), for the
// name entry. ~11,000 glyphs, so not for other languages (atlas size, start time). FE3H_KOR_FONT: another font file.
// The menu's fonts are built once, often before the language is switched to Korean (Quit to Start Screen + Play keeps
// this context): menu_render rebuilds them with Hangul when the name entry opens in Korean (kor_fonts_wanted).
static bool g_kor_tried;  // (merged, or no font found: not again)
static bool kor_fonts_wanted(void) { return !g_kor_tried && !strcmp(settings_language(), "ko"); }
static void merge_korean(ImGuiIO &io, float size) {
    if (!kor_fonts_wanted()) return;
    g_kor_tried = true;
    const char *paths[] = {getenv("FE3H_KOR_FONT"), "C:/Windows/Fonts/malgun.ttf",
                           "/System/Library/Fonts/AppleSDGothicNeo.ttc",
                           "/usr/share/fonts/truetype/nanum/NanumGothic.ttf",
                           "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
                           "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc"};
    for (const char *p : paths) {
        if (!p || !*p) continue;
        if (FILE *f = fopen(p, "rb")) fclose(f);  // (a missing file is an assertion in ImGui)
        else continue;
        ImFontConfig k;
        k.MergeMode = true;
        k.OversampleH = 1;  // (keeps the atlas small)
        k.PixelSnapH = true;
        io.Fonts->AddFontFromFileTTF(p, size, &k, io.Fonts->GetGlyphRangesKorean());
        LOG("[menu] Korean name entry: Hangul from %s\n", p);
        return;
    }
    LOG("[menu] Korean name entry: no Hangul font found (FE3H_KOR_FONT=<font file> sets one)\n");
}

static void load_fonts(ImGuiIO &io);

#ifdef __APPLE__
static void init(id<MTLDevice> dev) {
#else
static void init(void) {
#endif
    IMGUI_CHECKVERSION();
    g_ctx = ImGui::CreateContext();
    ImGui::SetCurrentContext(g_ctx);
    ImGuiIO &io = ImGui::GetIO();
    io.ConfigFlags |= ImGuiConfigFlags_NavEnableKeyboard | ImGuiConfigFlags_NavEnableGamepad;
    io.BackendFlags |= ImGuiBackendFlags_HasGamepad;
    io.IniFilename = NULL;
    ImGui::GetPlatformIO().Platform_GetClipboardTextFn = clipboard_get;
    ImGui::GetPlatformIO().Platform_SetClipboardTextFn = clipboard_set;
    load_fonts(io);
    style_init();
#ifdef __APPLE__
    ImGui_ImplMetal_Init(dev);
#else
    vk_imgui_backend_init();
#endif
    g_inited = true;
}

// The menu's fonts (init, and again with Hangul for the Korean name entry: menu_render)
static void load_fonts(ImGuiIO &io) {
    g_font = g_font_big = g_menu_font = g_menu_font_big = NULL;
    ImFontConfig cfg;
    cfg.OversampleH = 2;
    const char *paths[] = {"/System/Library/Fonts/Avenir Next.ttc", "/System/Library/Fonts/Helvetica.ttc",
                           "C:/Windows/Fonts/segoeui.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                           "/usr/share/fonts/TTF/DejaVuSans.ttf", "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf"};
    for (const char *p : paths) {
        if (FILE *f = fopen(p, "rb")) fclose(f);  // a missing file is an assertion in ImGui, not a NULL return
        else continue;
        if (!g_font) g_font = io.Fonts->AddFontFromFileTTF(p, 34, &cfg);
        if (g_font && !g_font_big) {
            ImFontConfig b = cfg; b.FontNo = 0; g_font_big = io.Fonts->AddFontFromFileTTF(p, 56, &b);
        }
    }
    if (!g_font) g_font = io.Fonts->AddFontDefault();
    if (!g_font_big) g_font_big = g_font;
    merge_korean(io, 56);  // also try after the default-font fallback, once per process
    // The F1 menu window: classical renaissance serif EB Garamond (shipped, OFL), matching FE3H's own typography.
    // Falls back to Baloo 2 if missing; LARECOMP_MENU_FONT overrides either. FPS counter / OSK keep g_font above.
    char mfont[1024];
    ImFontConfig mcfg = cfg;
    mcfg.OversampleH = 3;
    mcfg.OversampleV = 2;
    if (const char *f = getenv("LARECOMP_MENU_FONT")) {
        strlcpy(mfont, f, sizeof mfont);
        if (FILE *fp = fopen(mfont, "rb")) {
            fclose(fp);
            g_menu_font = io.Fonts->AddFontFromFileTTF(mfont, 32, &mcfg);
            g_menu_font_big = io.Fonts->AddFontFromFileTTF(mfont, 52, &mcfg);
        }
    } else if (rt_resource("EBGaramond12-Regular.ttf", "third_party/fonts/EBGaramond/EBGaramond12-Regular.ttf", mfont, sizeof mfont)) {
        g_menu_font = io.Fonts->AddFontFromFileTTF(mfont, 32, &mcfg);
        g_menu_font_big = io.Fonts->AddFontFromFileTTF(mfont, 52, &mcfg);
    } else if (rt_resource("Baloo2-SemiBold.ttf", "third_party/fonts/Baloo2/Baloo2-SemiBold.ttf", mfont, sizeof mfont)) {
        g_menu_font = io.Fonts->AddFontFromFileTTF(mfont, 31, &cfg);
        g_menu_font_big = io.Fonts->AddFontFromFileTTF(mfont, 52, &cfg);
    }
    if (!g_font) g_font = io.Fonts->AddFontDefault();
    if (!g_font_big) g_font_big = g_font;
    if (!g_menu_font || !g_menu_font_big) g_menu_font = g_font, g_menu_font_big = g_font_big;
}

static void drain_events(ImGuiIO &io) {
    pthread_mutex_lock(&q_lock);
    std::vector<QEvent> ev;
    ev.swap(q_events);
    pthread_mutex_unlock(&q_lock);
    static UiMenuPad pad;
    pad.sync(io, g_stick, capturing());
    for (const QEvent &q : ev) {
        switch (q.kind) {
        case QEvent::KEY: io.AddKeyEvent(q.key, q.down); break;
        case QEvent::PAD_FACE: io.AddKeyEvent(pad.faces[q.button], q.down); break;
        case QEvent::ANALOG: {
            bool lstick = q.key == ImGuiKey_GamepadLStickUp || q.key == ImGuiKey_GamepadLStickDown ||
                          q.key == ImGuiKey_GamepadLStickLeft || q.key == ImGuiKey_GamepadLStickRight;
            io.AddKeyAnalogEvent(q.key, q.value > 0.1f, lstick ? 0.0f : q.value);
            break;
        }
        case QEvent::MOUSE_POS: io.AddMousePosEvent(q.x, q.y); break;
        case QEvent::MOUSE_BUTTON: io.AddMouseButtonEvent(q.button, q.down); break;
        case QEvent::WHEEL: io.AddMouseWheelEvent(q.x, q.y); break;
        case QEvent::TEXT: io.AddInputCharactersUTF8(q.text); break;
        case QEvent::FOCUS: io.AddFocusEvent(q.down); break;
        case QEvent::RELEASE_ALL: ui_pad_release_all(io, g_stick); break;
        }
    }
}

// Section header in the big font with an antique-gold ornamental rule.
static void header(const char *t) {
    ImGui::PushFont(g_font_big);
    ImGui::TextColored(THEME_GOLD, "%s", t);
    ImGui::PopFont();
    ImVec2 p = ImGui::GetCursorScreenPos();
    theme_ornament_rule(ImVec2(p.x, p.y + 4.0f), ImGui::GetContentRegionAvail().x, ImGui::GetFontSize() / 34.0f);
    ImGui::Dummy(ImVec2(0, 12.0f * (ImGui::GetFontSize() / 34.0f)));
}

static void hint(const char *t) {
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", t);
    ImGui::PopTextWrapPos();
}

// A row with a label on the left and a choice of options on the right (dpad left/right cycles).
// reserve: room kept free right of the combo (a button on the same line)
static bool choice(const char *label, int *value, const char *const *names, int n, float reserve = 0) {
    ImGui::PushID(label);
    ImGui::AlignTextToFramePadding();
    ImGui::TextUnformatted(label);
    ImGui::SameLine(ImGui::GetContentRegionAvail().x * 0.45f);
    bool changed = false;
    ImGui::SetNextItemWidth(reserve > 0 ? -reserve : -1);
    if (ImGui::BeginCombo("##c", names[*value])) {
        for (int i = 0; i < n; i++) {
            if (ImGui::Selectable(names[i], i == *value)) { *value = i; changed = true; }
            if (i == *value) ImGui::SetItemDefaultFocus();
        }
        ImGui::EndCombo();
    }
    if (ImGui::IsItemFocused() && !ImGui::IsPopupOpen("##c")) {
        if (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadRight) || ImGui::IsKeyPressed(ImGuiKey_RightArrow)) {
            *value = (*value + 1) % n; changed = true;
        }
        if (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadLeft) || ImGui::IsKeyPressed(ImGuiKey_LeftArrow)) {
            *value = (*value + n - 1) % n; changed = true;
        }
    }
    ImGui::PopID();
    return changed;
}

static bool toggle(const char *label, bool *v) {
    const char *names[] = {"Off", "On"};
    int i = *v;
    bool ch = choice(label, &i, names, 2);
    *v = i;
    return ch;
}

static inline const char *tr(const char *en, const char *es) { return settings_menu_is_es() ? es : en; }

extern "C" void renderer_get_scale(float *sx, float *sy);
extern "C" int input_pad_family(void);  // runtime/hle/input.c
extern "C" double output_scale_dynamic_factor(void);

static void tab_display(void) {
    float scale = ImGui::GetFontSize() / 34;
    bool es = settings_menu_is_es();
    opt_begin("##video", scale);
    opt_section(tr("Display", "Pantalla"));
    bool fs = g_settings.fullscreen;
    if (opt_toggle(tr("Fullscreen", "Pantalla completa"), &fs, false,
                   tr("Fills the screen. Also: F11, Alt+Enter or Cmd+Ctrl+F.",
                      "Llena la pantalla. También: F11, Alt+Enter o Cmd+Ctrl+F."))) {
        g_settings.fullscreen = fs;
        g_want_fullscreen_apply.store(true);
    }
    {
        static const char *const hud_en[] = {"Off", "Compact (FPS)", "Detailed"};
        static const char *const hud_es[] = {"Desactivado", "Compacto (FPS)", "Detallado"};
        opt_choice(tr("Performance HUD", "HUD de rendimiento"), &g_settings.show_fps,
                   es ? hud_es : hud_en, 3, HUD_OFF,
                   tr("Displays performance in the top right corner with the active menu theme.\n\n"
                      "Compact: FPS only.\nDetailed: FPS, frame time (ms), internal -> output resolution, FSR 1 mode and RCAS sharpening.",
                      "Muestra el rendimiento en la esquina superior derecha con el tema activo del menú.\n\n"
                      "Compacto: solo FPS.\nDetallado: FPS, tiempo de fotograma (ms), resolución interna -> salida, modo FSR 1 y nitidez RCAS."));
    }
    {   // (vi.c + nvn/objects.c present_interval_wait; LARECOMP_PRESENT_INTERVAL overrides for a session)
        static const int fps_vals[] = {30, 40, 45, 60, 90, 120};
        static const char *const fr_en[] = {"30 (Switch)", "40 (Deck LCD)", "45 (Deck OLED)", "60", "90", "120"};
        static const char *const fr_es[] = {"30 (Switch)", "40 (Deck LCD)", "45 (Deck OLED)", "60", "90", "120"};
        int fi = 3;
        for (int i = 0; i < 6; i++) if (fps_vals[i] == g_settings.frame_rate) fi = i;
        char fd[520];
        int fn = snprintf(fd, sizeof fd, "%s",
                          tr("The game runs at 30 FPS on Switch; here it defaults to 60 FPS and plays at normal speed at any limit.\n\n"
                             "30 / 40 / 45: steadier frame pacing and better battery life on Steam Deck (40 Hz LCD / 90 Hz OLED).\n"
                             "60 / 90 / 120: smooth gameplay for Steam Deck, Steam Machine, or high-refresh Linux displays.",
                             "El juego funciona a 30 FPS en Switch; aquí usa 60 FPS por defecto y mantiene la velocidad real en cualquier límite.\n\n"
                             "30 / 40 / 45: mejor estabilidad y batería en Steam Deck (LCD 40 Hz / OLED 90 Hz).\n"
                             "60 / 90 / 120: máxima fluidez para Steam Deck, Steam Machine o monitores Linux de alta tasa de refresco."));
        if (getenv("LARECOMP_PRESENT_INTERVAL")) {
            snprintf(fd + fn, sizeof fd - (size_t)fn, "\n\n%s",
                     tr("Set for this session by LARECOMP_PRESENT_INTERVAL.",
                        "Fijado para esta sesión por LARECOMP_PRESENT_INTERVAL."));
            opt_disable_next();
        }
        if (opt_choice(tr("Frame rate", "Límite de FPS"), &fi, es ? fr_es : fr_en, 6, 3, fd, false))
            g_settings.frame_rate = fps_vals[fi];
    }

    opt_section(tr("Rendering", "Renderizado"));
    ImVec2 output_size = ImGui::GetIO().DisplaySize;
    bool fsr_preset_active = (g_settings.upscaler == UPSCALE_FSR1 && g_settings.fsr1_mode > FSR1_OFF);
    static const char *const res_en[] = {"25%", "50%", "75%", "Match display", "Dynamic", "900p", "1x", "2x", "3x", "4x"};
    static const char *const res_es[] = {"25%", "50%", "75%", "Nativa (pantalla)", "Dinámica", "900p", "1x", "2x", "3x", "4x"};
    static const int res_mode[] = {RES_Q25, RES_Q50, RES_Q75, RES_MATCH, RES_DYNAMIC, RES_900, 1, 2, 3, 4};
    enum { RES_MATCH_AT = 3 };
    enum { NRES = sizeof res_mode / sizeof res_mode[0] };
    {
        int ri = RES_MATCH_AT;
        for (int i = 0; i < NRES; i++) if (res_mode[i] == g_settings.res_mode) ri = i;
        float sx, sy;
        renderer_get_scale(&sx, &sy);
        char d[640];
        int n = snprintf(d, sizeof d, "%s\n\n%s %.0f x %.0f.",
                         tr("How sharp the game renders internally. Match display: your screen's own resolution. "
                            "Dynamic: scales automatically to maintain your frame rate. 1x-4x: Switch 1080p times N. "
                            "75% / 50% / 25%: fraction of display size.",
                            "Nitidez interna de renderizado. Nativa (pantalla): la resolución de tu pantalla. "
                            "Dinámica: se ajusta sola para sostener el límite de FPS. 1x-4x: múltiplos de 1080p. "
                            "75% / 50% / 25%: porcentaje de la pantalla."),
                         tr("Rendering at", "Renderizando a"), 1920.0 * sx, 1080.0 * sy);
        if (!fsr_preset_active && g_settings.res_mode == RES_DYNAMIC)
            n += snprintf(d + n, sizeof d - (size_t)n, es ? " Dinámica: %.0f%% actual." : " Dynamic: %.0f%% right now.",
                          output_scale_dynamic_factor() * 100);
        n += snprintf(d + n, sizeof d - (size_t)n, "\n%s %.0f x %.0f.",
                      tr("Output resolution:", "Resolución de salida:"), output_size.x, output_size.y);
        if (fsr_preset_active) {
            snprintf(d + n, sizeof d - (size_t)n, "\n\n%s",
                     tr("Controlled by FSR 1 Mode while a scaling preset is active.",
                        "Controlada por Modo FSR 1 mientras haya un ajuste de reescalado activo."));
            opt_disable_next();
        }
        if (opt_choice(tr("Internal resolution", "Resolución interna"), &ri, es ? res_es : res_en, NRES, RES_MATCH_AT, d, false))
            g_settings.res_mode = res_mode[ri];
    }
    {
#ifdef __APPLE__
        static const char *const ups_en[] = {"MetalFX", "Integer Scaling"};
        static const char *const ups_es[] = {"MetalFX", "Escalado entero"};
        static const int upv[] = {UPSCALE_METALFX, UPSCALE_INTEGER};
        const char *ud = tr("MetalFX: Apple's spatial upscaler. Integer Scaling: sharp whole-number zoom with black borders.",
                            "MetalFX: reescalador espacial de Apple. Escalado entero: zoom exacto con bordes negros.");
        int ui = g_settings.upscaler == UPSCALE_INTEGER ? 1 : 0;
        if (opt_choice(tr("Upscaler", "Escalador"), &ui, es ? ups_es : ups_en, 2, 0, ud))
            g_settings.upscaler = upv[ui];
#else
        static const char *const ups_en[] = {"AMD FSR 1", "Integer Scaling"};
        static const char *const ups_es[] = {"AMD FSR 1", "Escalado entero"};
        static const int upv[] = {UPSCALE_FSR1, UPSCALE_INTEGER};
        int ui = g_settings.upscaler == UPSCALE_INTEGER ? 1 : 0;
        const char *ud = tr("How lower internal resolutions are scaled up to your screen.\n\n"
                            "AMD FSR 1: choose Off (Native) for no FSR 1 scaling (bilinear if you lower Internal resolution manually), "
                            "or pick Ultra Quality / Quality / Balanced / Performance below.\n"
                            "Integer Scaling: whole-number zoom with black borders for crisp pixels.",
                            "Cómo se escala la imagen interna hacia tu pantalla.\n\n"
                            "AMD FSR 1: elige Desactivado (Nativo) para no reescalar con FSR 1 (usa bilineal si bajas la resolución interna manualmente), "
                            "o selecciona Ultra Calidad / Calidad / Equilibrado / Rendimiento abajo.\n"
                            "Escalado entero: zoom exacto sin distorsión con bordes negros.");
        if (opt_choice(tr("Upscaler", "Escalador"), &ui, es ? ups_es : ups_en, 2, 0, ud))
            g_settings.upscaler = upv[ui];

        if (g_settings.upscaler == UPSCALE_FSR1) {
            static const char *const fm_en[] = {
                "Off (Native)", "Ultra Quality (75%)", "Quality (66.7%)", "Balanced (58%)", "Performance (50%)"
            };
            static const char *const fm_es[] = {
                "Desactivado (Nativo)", "Ultra Calidad (75%)", "Calidad (66,7%)", "Equilibrado (58%)", "Rendimiento (50%)"
            };
            float fsx, fsy;
            renderer_get_scale(&fsx, &fsy);
            char fmd[640];
            snprintf(fmd, sizeof fmd, "%s\n\n%s %.0f x %.0f -> %.0f x %.0f.",
                     tr("AMD FSR 1 spatial scaling presets (fast, zero temporal noise or ghosting).\n\n"
                        "Off (Native): disables FSR 1 scaling and uses Internal resolution (bilinear if scaled).\n"
                        "Ultra Quality (75%): very sharp, light GPU savings.\n"
                        "Quality (66.7%): AMD standard 1.5x balance.\n"
                        "Balanced (58%): higher performance.\n"
                        "Performance (50%): AMD standard 2.0x boost.",
                        "Ajustes de reescalado espacial AMD FSR 1 (rápido, sin ruido temporal ni estelas).\n\n"
                        "Desactivado (Nativo): apaga el reescalado FSR 1 y usa Resolución interna (bilineal si bajas la escala).\n"
                        "Ultra Calidad (75%): muy nítido, ahorro ligero de GPU.\n"
                        "Calidad (66,7%): estándar AMD 1,5x equilibrado.\n"
                        "Equilibrado (58%): mayor rendimiento.\n"
                        "Rendimiento (50%): estándar AMD 2,0x máximo rendimiento."),
                     tr("Active:", "Activo:"), 1920.0 * fsx, 1080.0 * fsy, output_size.x, output_size.y);
            int fm = g_settings.fsr1_mode >= 0 && g_settings.fsr1_mode < FSR1_N ? g_settings.fsr1_mode : 0;
            if (opt_choice(tr("FSR 1 Mode", "Modo FSR 1"), &fm, es ? fm_es : fm_en, FSR1_N, FSR1_OFF, fmd, false))
                g_settings.fsr1_mode = fm;
        }
        {
            static const char *const sh_en[] = {"Off", "Low", "Default", "High"};
            static const char *const sh_es[] = {"Desactivado", "Bajo", "Predeterminado", "Alto"};
            opt_choice(tr("Sharpening (RCAS)", "Nitidez (RCAS)"), &g_settings.sharpness, es ? sh_es : sh_en, 4, SHARP_DEFAULT,
                       tr("Contrast-adaptive sharpening applied cleanly to the final image.\n\n"
                          "Default: AMD's recommended strength when scaling, off at native resolution.\n"
                          "Low / High: also applies at native resolution.",
                          "Enfoque adaptativo por contraste aplicado de forma limpia a la imagen final.\n\n"
                          "Predeterminado: fuerza recomendada por AMD al reescalar, desactivado en nativo.\n"
                          "Bajo / Alto: también se aplica en resolución nativa."));
        }
#endif
    }
    {
        static const char *const aa_en[] = {"Off", "SMAA"};
        static const char *const aa_es[] = {"Desactivado", "SMAA"};
        opt_choice(tr("Anti-aliasing", "Antialiasing"), &g_settings.antialias, es ? aa_es : aa_en, 2, AA_OFF,
                   tr("Smooths jagged edges before scaling. SMAA detects edges and blends only along them, keeping textures sharp. Works at native resolution too.",
                      "Suaviza bordes dentados antes de escalar. SMAA detecta bordes y mezcla solo a lo largo de ellos, conservando la nitidez de las texturas. También funciona en nativo."));
    }
    {
        static const char *const af_en[] = {"Off", "2x", "4x", "8x", "16x"};
        static const char *const af_es[] = {"Desactivado", "2x", "4x", "8x", "16x"};
        static const int afv[] = {0, 2, 4, 8, 16};
        int ai = 0;
        for (int i = 0; i < 5; i++) if (afv[i] == g_settings.anisotropy) ai = i;
        if (opt_choice(tr("Anisotropic filtering", "Filtrado anisotrópico"), &ai, es ? af_es : af_en, 5, 0,
                       tr("Keeps mipmapped textures sharp at shallow viewing angles (ground, floors, distant surfaces). Off: the game's default. Applied live.",
                          "Mantiene nítidas las texturas vistas en ángulo (suelos, caminos y superficies lejanas). Desactivado: valor del juego. Se aplica al instante.")))
            g_settings.anisotropy = afv[ai];
    }
    {
        static const char *const w_en[] = {"Off", "Balanced", "Full"};
        static const char *const w_es[] = {"Desactivado", "Equilibrado", "Completo"};
        opt_choice(tr("Wait for shaders", "Esperar shaders"), &g_settings.shader_wait, es ? w_es : w_en, 3, SHADER_WAIT_BALANCED,
                   tr("Controls draws whose shaders are still compiling (seen shaders are prewarmed at startup).\n\n"
                      "Balanced: waits a few ms.\nFull: waits up to 50 ms (no pop-in, slight hitch in new areas).\nOff: never waits (temporary pop-in).",
                      "Qué ocurre cuando un elemento aún está compilando sus shaders (los ya vistos se preparan al iniciar).\n\n"
                      "Equilibrado: espera unos ms.\nCompleto: espera hasta 50 ms (evita pop-in).\nDesactivado: no espera (pop-in breve)."));
    }

#ifndef __APPLE__
    opt_section(tr("Color & Image", "Color e imagen"));
    {
        static const char *const cp_en[] = {"Original", "Vivid (Deck LCD)", "Warm Monastery", "High Contrast", "Custom"};
        static const char *const cp_es[] = {"Original", "Vívido (Deck LCD)", "Cálido Monasterio", "Alto contraste", "Personalizado"};
        int cp = g_settings.color_profile >= 0 && g_settings.color_profile < COLOR_N ? g_settings.color_profile : 0;
        if (opt_choice(tr("Color profile", "Perfil de color"), &cp, es ? cp_es : cp_en, COLOR_N, COLOR_ORIGINAL,
                       tr("Zero-cost real-time color grading applied directly in the final present pass (0 ms overhead).\n\n"
                          "Vivid (Deck LCD): lifts the game's slightly washed-out Monastery colors.\n"
                          "Warm Monastery: richer golden warmth.\n"
                          "High Contrast: deeper shadows and crisper highlights.\n"
                          "Custom: adjust Gamma, Contrast and Saturation below.",
                          "Calibración de color en tiempo real integrada en el paso final de presentación (0 ms de impacto).\n\n"
                          "Vívido (Deck LCD): realza los tonos algo lavados del Monasterio.\n"
                          "Cálido Monasterio: matiz dorado acogedor.\n"
                          "Alto contraste: sombras más profundas y mayor fuerza.\n"
                          "Personalizado: ajusta Gamma, Contraste y Saturación abajo."))) {
            if (cp != COLOR_CUSTOM) settings_apply_color_preset(cp);
            else g_settings.color_profile = COLOR_CUSTOM;
        }
        float gm = g_settings.color_gamma;
        if (opt_slider(tr("Gamma / Brightness", "Gamma / Brillo"), &gm, 0.80f, 1.20f, 0.02f, 1.00f, "%.2f",
                       tr("Adjusts midtone brightness. Lower values deepen shadows; higher values brighten the image. Changing switches to Custom.",
                          "Ajusta la luminosidad de los medios tonos. Valores bajos profundizan sombras; altos aclaran. Al cambiar pasa a Personalizado."))) {
            g_settings.color_gamma = gm;
            g_settings.color_profile = COLOR_CUSTOM;
        }
        float ct = g_settings.color_contrast;
        if (opt_slider(tr("Contrast", "Contraste"), &ct, 0.80f, 1.30f, 0.02f, 1.00f, "%.2f",
                       tr("Adjusts separation between dark and bright tones. Changing switches to Custom.",
                          "Ajusta la separación entre tonos oscuros y claros. Al cambiar pasa a Personalizado."))) {
            g_settings.color_contrast = ct;
            g_settings.color_profile = COLOR_CUSTOM;
        }
        float sat = g_settings.color_saturation;
        if (opt_slider(tr("Saturation", "Saturación"), &sat, 0.70f, 1.50f, 0.05f, 1.00f, "%.2f",
                       tr("Adjusts color intensity while preserving luminance. Changing switches to Custom.",
                          "Ajusta la viveza del color preservando la luminancia. Al cambiar pasa a Personalizado."))) {
            g_settings.color_saturation = sat;
            g_settings.color_profile = COLOR_CUSTOM;
        }
    }
#endif

    opt_end();
}

// Cosmetics: tunic / heart colours, live (runtime/nvn/texpatch.c); never part of a seed
static void tab_cosmetics(void) {
    opt_begin("##cosmetics", ImGui::GetFontSize() / 34);
    opt_section("Colors");
    opt_choice("Tunic color", &g_settings.tunic, g_tunic_colours, N_TUNIC_COLOURS, 0,
               "Link's tunic color. Default: the game's own (or the randomizer seed's).");
    opt_choice("Heart color", &g_settings.hearts, g_heart_colours, N_HEART_COLOURS, 0,
               "The color of the hearts on the HUD.");
    if (opt_action("Random colors", "", "Picks a random tunic and heart color (any other color, Default included).")) {
        g_settings.tunic = (g_settings.tunic + 1 + rand() % (N_TUNIC_COLOURS - 1)) % N_TUNIC_COLOURS;
        g_settings.hearts = (g_settings.hearts + 1 + rand() % (N_HEART_COLOURS - 1)) % N_HEART_COLOURS;
    }
    opt_end();
}

static void tab_audio(void) {
    opt_begin("##audio", ImGui::GetFontSize() / 34);
    opt_section(tr("Sound", "Sonido"));
    float pct = roundf(g_settings.volume * 100);
    if (opt_slider(tr("Volume", "Volumen"), &pct, 0, 200, 5, 100, "%g%%",
                   tr("The game's master volume. 100% is the game's own level; above it, louder.",
                      "Volumen general del juego. 100% es el nivel original; por encima suena más fuerte.")))
        g_settings.volume = pct / 100.0f;
    opt_toggle(tr("Room reverb", "Reverberación"), &g_settings.reverb, true,
               tr("The game's room acoustics: echo in halls, the cathedral and large spaces.",
                  "Acústica de salas: el eco en salones, la catedral y otros espacios amplios."));
    opt_toggle(tr("Movie audio", "Audio de cinemáticas"), &g_settings.movie_audio, true,
               tr("Sound in animated cutscenes. Applies the next time a movie starts.",
                  "Sonido en las cinemáticas animadas. Se aplica al iniciar la siguiente secuencia."));
    opt_end();
}

// Quit: back to the start screen or out to the desktop. Each asks first; B / Esc or Cancel backs out.
extern "C" void rt_request_reboot(int kind);  // runtime/main.c (RT_REBOOT_TITLE = 2: the start screen)
static void tab_quit(float scale, bool in_game) {
    static int ask;  // 0: choices; 1: start screen?; 2: desktop?
    if (ask && (ImGui::IsKeyPressed(ImGuiKey_GamepadFaceRight, false) || ImGui::IsKeyPressed(ImGuiKey_Escape, false)))
        ask = 0;
    const char *lost = in_game
        ? tr("\n\nProgress since your last save is lost.", "\n\nSe perderá el progreso no guardado.")
        : "";
    char d1[240], d2[240];
    snprintf(d1, sizeof d1, "%s%s",
             tr("Leaves the game and returns to the " RT_APP_NAME " start screen.",
                "Cierra la partida y vuelve a la pantalla inicial de " RT_APP_NAME "."), lost);
    snprintf(d2, sizeof d2, "%s%s",
             tr("Closes " RT_APP_NAME ".", "Cierra " RT_APP_NAME "."), lost);
    opt_begin("##quit", scale);
    opt_section(tr("Quit", "Salir"));
    if (!ask) {
        if (!in_game) opt_disable_next();
        if (opt_action(tr("Quit to Start Screen", "Volver a la pantalla inicial"), "",
                       in_game ? d1 : tr("You're on the start screen.", "Ya estás en la pantalla inicial."))) ask = 1;
        if (opt_action(tr("Quit to Desktop", "Salir al escritorio"), "", d2)) ask = 2;
    } else {
        if (opt_action(ask == 1 ? tr("Yes, quit to Start Screen", "Sí, volver al inicio")
                                : tr("Yes, quit to Desktop", "Sí, salir al escritorio"),
                       "", ask == 1 ? d1 : d2)) {
            settings_save();
            if (ask == 1) {
                rt_request_reboot(2);
                set_open(false);
            } else {
                SDL_Event q = {};
                q.type = SDL_EVENT_QUIT;
                SDL_PushEvent(&q);
            }
            ask = 0;
        }
        if (opt_action(tr("Cancel", "Cancelar"), "", tr("Stays where you are.", "Permanece donde estás."))) ask = 0;
    }
    opt_end();
}

// Game: interface language/theme, game language, Amiibo and cheats.
static void tab_game(void) {
    static bool nfp_scanned = false;
    if (!nfp_scanned || ImGui::IsWindowAppearing()) {
        nfp_scanned = true;
        nfp_rescan_amiibos();
    }
    bool es = settings_menu_is_es();
    opt_begin("##game", ImGui::GetFontSize() / 34);
    opt_section(tr("Interface", "Interfaz"));
    {
        static const char *const ml_en[] = {"Auto", "English", "Español"};
        static const char *const ml_es[] = {"Auto", "English", "Español"};
        if (opt_choice(tr("Menu language###menu_lang", "Idioma del menú###menu_lang"), &g_settings.menu_language, es ? ml_es : ml_en, 3, MENU_LANG_AUTO,
                       tr("Language of this F1 overlay menu. Auto follows your game / system language. Applied immediately.",
                          "Idioma de este menú F1. Auto sigue el idioma del juego o del sistema. Se aplica al instante.")))
            settings_save();
        es = settings_menu_is_es();
    }
    {
        static const char *const th_en[] = {"Garreg Mach", "Black Eagles", "Blue Lions", "Golden Deer", "Ashen Wolves"};
        static const char *const th_es[] = {"Garreg Mach", "Águilas Negras", "Leones Azules", "Ciervos Dorados", "Lobos Plateados"};
        if (opt_choice(tr("Menu theme###menu_theme", "Tema del menú###menu_theme"), &g_settings.menu_theme, es ? th_es : th_en, THEME_N, THEME_GARREG,
                       tr("Switch between five color palettes inspired by Garreg Mach Monastery and the Four Houses. Applied immediately.",
                          "Cambia entre cinco paletas inspiradas en el Monasterio de Garreg Mach y las Cuatro Casas. Se aplica al instante.")))
            settings_save();
    }

    opt_section(tr("System", "Sistema"));
    char autol[64];
    snprintf(autol, sizeof autol, "Auto (%s)", settings_language_name());
    const char *names[N_LANGUAGES];
    names[0] = autol;
    for (int i = 1; i < N_LANGUAGES; i++) names[i] = g_language_names[i];
    if (opt_choice(tr("Game language", "Idioma del juego"), &g_settings.language, names, N_LANGUAGES, 0,
                   tr("The console language reported to the game, which selects its text language (voice language is in the game's own options). Applies on restart: Quit to Start Screen, then Play.",
                      "Idioma de consola informado al juego para elegir sus textos (las voces se cambian en las opciones del propio juego). Se aplica al reiniciar.")))
        settings_save();

    opt_section("Amiibo");
    {
        static NfpAmiiboInfo amiibos[NFP_MAX_ENTRIES];
        static uint64_t amiibo_gen = 0;
        NfpUiState ast;
        nfp_ui_snapshot(amiibos, NFP_MAX_ENTRIES, &amiibo_gen, &ast);

        const char *anames[NFP_MAX_ENTRIES + 1];
        anames[0] = tr("None", "Ninguno");
        for (int i = 0; i < ast.count; i++) anames[1 + i] = amiibos[i].name;

        char adesc[768];
        if (ast.count == 0) {
            snprintf(adesc, sizeof adesc,
                     es ? "No se encontraron archivos Amiibo .bin válidos.\n\n"
                          "Coloca tus volcados .bin compatibles en:\n%s/Amiibo/\n"
                          "y vuelve a abrir este menú. Visitar la glorieta de amiibo con Ninguno seleccionado es seguro."
                        : "No valid Amiibo .bin files found.\n\n"
                          "Place compatible .bin dumps inside:\n%s/Amiibo/\n"
                          "then reopen this menu to pick one. Visiting the Garreg Mach Monastery Amiibo Gazebo with None selected is safe.",
                     rt_data_root());
        } else if (ast.selected_ui == 0) {
            snprintf(adesc, sizeof adesc,
                     es ? "Elige un Amiibo .bin de %s/Amiibo/ (%d detectados).\n\n"
                          "Con Ninguno seleccionado, la glorieta de amiibo espera sin cerrarse. Tras una lectura completada, la selección vuelve a Ninguno."
                        : "Choose a compatible Amiibo .bin from %s/Amiibo/ (%d detected).\n\n"
                          "With None selected, visiting the Garreg Mach Monastery Amiibo Gazebo waits safely without crashing. After a completed gazebo scan, selection automatically returns to None.",
                     rt_data_root(), ast.count);
        } else {
            uint16_t char_id = (uint16_t)((ast.active_tag.char_id[0] << 8) | ast.active_tag.char_id[1]);
            const char *state_note = (ast.dev_state == 1 || ast.dev_state == 2 || ast.dev_state == 4)
                ? tr("Gazebo active: ready for immediate read.",
                     "Glorieta activa: listo para lectura inmediata.")
                : tr("Armed: stays selected until read at the Amiibo Gazebo (resets to None only after a completed read).",
                     "Armado: permanece seleccionado hasta leerse en la glorieta de amiibo (vuelve a Ninguno tras completar la lectura).");
            snprintf(adesc, sizeof adesc,
                     es ? "Archivo: %s\nID Personaje: 0x%04X   ID Numeración: 0x%04X\n\n%s"
                        : "File: %s\nCharacter ID: 0x%04X   Numbering ID: 0x%04X\n\n%s",
                     ast.active_tag.rel_path, char_id, ast.active_tag.numbering_id, state_note);
        }

        int sel = ast.selected_ui;
        if (opt_dropdown("Amiibo", &sel, anames, 1 + ast.count, 0, adesc)) nfp_ui_select(sel);
    }

    int nc = cheatvm_count();
    opt_section(tr("Cheats", "Trucos"));
    if (nc == 0)
        opt_action(tr("No cheats", "Sin trucos"), "",
                   tr("Put Atmosphere-format cheats in cheats.txt next to " RT_APP_NAME " (a [name] line, then its codes), then restart. Code-patching cheats also require rebuilding game code.",
                      "Coloca trucos en formato Atmosphere en cheats.txt junto a " RT_APP_NAME " (línea [nombre] seguida de sus códigos) y reinicia. Los que modifican código requieren reconstruir fe3hgame.so."));
    for (int i = 0; i < nc; i++) {
        CheatInfo ci;
        if (!cheatvm_info(i, &ci) || ci.master) continue;
        bool on = ci.on;
        std::string d = ci.desc && *ci.desc ? ci.desc : tr("From cheats.txt (add # lines under its name for a description).",
                                                           "De cheats.txt (añade líneas # bajo su nombre para mostrar una descripción).");
        if (ci.excludes && *ci.excludes)
            d += std::string(tr("\n\nOnly one at a time: enabling this disables ",
                                "\n\nSolo uno a la vez: activarlo desactiva ")) + ci.excludes + ".";
        if (ci.unsupported)
            d += tr("\n\nUses an unsupported opcode and cannot run.",
                    "\n\nUsa una instrucción no soportada y no puede ejecutarse.");
        else if (ci.needs_gen) d += gamebuild_available()
            ? tr("\n\nIt patches game code not built in yet: Quit to Start Screen > Settings > Game Files > Rebuild game code, then restart.",
                 "\n\nModifica código del juego aún no compilado: Volver al inicio > Ajustes > Archivos > Reconstruir código, y reinicia.")
            : tr("\n\nIt patches game code not built in yet: run `make gen-main` and `make`, then restart.",
                 "\n\nModifica código del juego aún no compilado: ejecuta `make gen-main` y `make`, y reinicia.");
        if (ci.unsupported || ci.needs_gen) opt_disable_next();
        if (opt_toggle(ci.name, &on, false, d.c_str())) { cheatvm_set(i, on); settings_save(); }
    }
    opt_end();
}

static void tab_about(void) {
    bool es = settings_menu_is_es();
    float fs = ImGui::GetFontSize(), sc = fs / 34;
    ImGui::BeginChild("##mousebox", ImVec2(0, fs * 9.8f + 42 * sc), ImGuiChildFlags_None,
                      ImGuiWindowFlags_NavFlattened | ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    opt_begin("##mouse", sc);
    opt_section(tr("Mouse", "Ratón"));
    static const char *const mcam_en[] = {"Off", "Hold right button", "Always"};
    static const char *const mcam_es[] = {"Desactivado", "Mantener botón der.", "Siempre"};
    opt_choice(tr("Mouse camera", "Cámara con ratón"), &g_settings.mouse_cam, es ? mcam_es : mcam_en, 3, MOUSE_CAM_HOLD,
               tr("Turn the camera with the mouse. Hold right button: while held. Always: cursor hidden, mouse always turns camera, right click is B, left click is A, wheel scrolls lists. F1 / Esc restores the cursor.",
                  "Gira la cámara con el ratón. Mantener botón der.: mientras se mantiene pulsado. Siempre: oculta el cursor y gira la cámara siempre (clic izq. = A, der. = B, rueda navega listas). F1 / Esc devuelve el cursor."));
    opt_slider(tr("Mouse sensitivity", "Sensibilidad del ratón"), &g_settings.mouse_sens, 0.25f, 4.0f, 0.25f, 1.0f, "%gx",
               tr("How fast the mouse turns the camera.", "Velocidad con la que el ratón gira la cámara."));
    opt_toggle(tr("Invert mouse up / down", "Invertir eje vertical"), &g_settings.mouse_invert, false,
               tr("Moving the mouse up tilts the camera the other way.",
                  "Mover el ratón hacia arriba inclina la cámara en sentido contrario."));
    opt_section(tr("Controller", "Mando"));
    opt_toggle(tr("Back + Start opens menu", "Back + Start abre el menú"), &g_settings.pad_menu_combo, true,
               tr("Holding Back and Start (View + Menu / Minus + Plus) toggles this menu. Ignored while L or R is held so soft reset still works. Keep enabled on Steam Deck.",
                  "Mantener Back y Start (View + Menu / Minus + Plus) abre y cierra este menú. Se ignora mientras L o R estén pulsados para respetar el reinicio suave. Déjalo activado en Steam Deck."));
    opt_end();
    ImGui::EndChild();
    header(tr("Controls", "Controles"));
    controls_bindings_draw(ImGui::GetFontSize() / 34);
    ImGui::Spacing();
    header(tr("Menu", "Menú"));
    ImGui::TextUnformatted(tr("Open / close this menu:  F1, Esc, Home / Guide button, or Back + Start",
                              "Abrir / cerrar este menú:  F1, Esc, botón Home / Guía o Back + Start"));
    ImGui::TextUnformatted(tr("(Back + Start: ignored while L / R are held, or when disabled above)",
                              "(Back + Start: se ignora con L / R pulsados o si está desactivado arriba)"));
    int back = face_bindings().back;
    ImGui::Text(es ? "Cambiar pestaña:  L / R  (Q / E)        Atrás:  %s  (Esc)"
                   : "Switch tabs:  L / R  (Q / E)        Back:  %s  (Esc)",
                bind_pad_label(back, bind_label_family()));
    ImGui::TextUnformatted(tr("Fullscreen:  F11 / Alt+Enter", "Pantalla completa:  F11 / Alt+Enter"));
}

extern "C" bool inventory_overlay_wanted(void);
extern "C" bool tracker_overlay_wanted(void);
extern "C" void tracker_overlay_draw(ImVec2 display, ImFont *font);
extern "C" bool chaos_overlay_wanted(void);
extern "C" void chaos_overlay_draw(ImVec2 display, ImFont *font);
extern "C" void inventory_overlay_draw(ImVec2 display, ImFont *font);

// Reboot (runtime/main.c): the game is gone - menu and name dialog close; the ImGui context stays.
RT_ON_RESET(menu_reset) {
    set_open(false);
    g_kbd = 0;
    osk_cancel();
    pthread_mutex_lock(&q_lock);
    q_events.clear();
    pthread_mutex_unlock(&q_lock);
}

static void keyboard_draw(ImGuiIO &io, float scale) {
    ImGui::GetBackgroundDrawList()->AddRectFilled(ImVec2(0, 0), io.DisplaySize, IM_COL32(0, 0, 0, 120));
    float w = fminf(io.DisplaySize.x * 0.9f, 1100 * scale);
    ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x * 0.5f, io.DisplaySize.y * 0.5f), ImGuiCond_Always, ImVec2(0.5f, 0.5f));
    ImGui::SetNextWindowSize(ImVec2(w, 0), ImGuiCond_Always);
    ImGui::Begin("##kbd", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings |
                                    ImGuiWindowFlags_AlwaysAutoResize);
    ImGui::PushFont(g_font_big);
    ImGui::TextColored(THEME_GOLD, "%s", tr("Enter your name", "Introduce tu nombre"));
    ImGui::PopFont();
    static bool was_open, was_pad;
    bool pad = g_last_pad.load(), appearing = !was_open || pad != was_pad;
    was_open = true, was_pad = pad;
    if (!pad) {
        if (appearing) ImGui::SetKeyboardFocusHere();
        ImGui::SetNextItemWidth(-1);
        ImGui::PushFont(g_font_big);
        ImGui::InputText("##name", g_kbd_text, (size_t)(g_kbd_max * 4 + 1 < (int)sizeof g_kbd_text ? g_kbd_max * 4 + 1 : sizeof g_kbd_text),
                         ImGuiInputTextFlags_CallbackCharFilter,
                         [](ImGuiInputTextCallbackData *d) -> int { return d->EventChar < 0x20 ? 1 : 0; });
        ImGui::PopFont();
        text_utf8_truncate(g_kbd_text, g_kbd_max);
        ImGui::TextDisabled(settings_menu_is_es() ? "Enter  confirmar      Esc  cancelar      (%d / %d)"
                                                  : "Enter  confirm      Esc  cancel      (%d / %d)",
                            text_utf8_count(g_kbd_text), g_kbd_max);
    } else {
        int r = osk_keys(g_kbd_text, sizeof g_kbd_text, g_kbd_max, appearing, scale, g_font_big);
        if (r) g_kbd = r > 0 ? 2 : 3;
    }
    ImGui::End();
    if (g_kbd.load() != 1) was_open = false;
}

// Game thread (runtime/hle/swkbd.c): show the dialog, re-present the last frame until it's answered.
// Returns 1 confirmed (out = text, UTF-8), 0 cancelled.
extern "C" int menu_keyboard_run(const char *initial, int max_len, char *out, int cap) {
    extern void backend_represent(void);
    snprintf(g_kbd_text, sizeof g_kbd_text, "%s", initial ? initial : "");
    g_kbd_max = max_len > 0 && max_len < (int)sizeof g_kbd_text / 4 ? max_len : 8;
    text_utf8_truncate(g_kbd_text, g_kbd_max);
    input_reset();
    g_kbd = 1;
    // (test) LARECOMP_KBD_AUTO=<text>: answer at once
    if (getenv("LARECOMP_KBD_AUTO")) { snprintf(g_kbd_text, sizeof g_kbd_text, "%s", getenv("LARECOMP_KBD_AUTO")); g_kbd = 2; }
    while (g_kbd.load() == 1 && !g_rt_unwind) {  // ~60 Hz (a reboot cancels)
        uint64_t t0 = SDL_GetTicks();
        backend_represent();
        uint64_t dt = SDL_GetTicks() - t0;
        if (dt < 16) SDL_Delay((uint32_t)(16 - dt));
    }
    bool ok = g_kbd.load() == 2 && g_kbd_text[0];
    if (ok) snprintf(out, cap, "%s", g_kbd_text);
    g_kbd = 0;
    input_reset();
    return ok;
}

// The tab bar and its pages, into the current window.
static void tabs_body(float scale, bool in_game, void (*prelaunch)(float)) {
    struct Tab { const char *name; int id; bool on; };
    Tab tabs[11];
    int ntabs = 0;
    bool es = settings_menu_is_es();
    if (prelaunch) tabs[ntabs++] = {tr("Game Files", "Archivos"), -1, true};
    static const char *const names_en[] = {"Video", "Audio", "Save Editor", "Randomizer", "Warp", "Cheats", "Game",
                                           "Cosmetics", "Controls", "Quit"};
    static const char *const names_es[] = {"Vídeo", "Audio", "Editor", "Randomizer", "Warp", "Trucos", "Juego",
                                           "Aspecto", "Controles", "Salir"};
    const char *const *names = es ? names_es : names_en;
    static const int order[] = {8, 0, 1, 6, 9};
    for (int i : order)
        if (i != 9 || !prelaunch) tabs[ntabs++] = {names[i], i, in_game || (i != 2 && i != 4 && i != 5)};
    if (prelaunch) tabs[ntabs++] = {"Mods", 10, true};
    int cur = 0;  // g_tab / g_tab_request hold ids
    for (int i = 0; i < ntabs; i++) if (tabs[i].id == g_tab) cur = i;
    if (!tabs[cur].on) cur = 0;
    // L/R (or Q/E) switch tabs, skipping greyed-out ones (not while typing: Q / E are letters then, and the on-screen
    // keyboard has the controller)
    if (g_tab_request_ext >= 0) { g_tab_request = g_tab_request_ext; g_tab_request_ext = -1; }
    bool any_popup = ImGui::IsPopupOpen("", ImGuiPopupFlags_AnyPopupId), typing = ui_text_busy();
    static int focused_tab = -99;  // the tab the controller's cursor is on (from the frame before; -99: none)
    if (!any_popup && !typing) {
        int step = ImGui::IsKeyPressed(ImGuiKey_GamepadR1, false) || ImGui::IsKeyPressed(ImGuiKey_E, false) ? 1
                 : ImGui::IsKeyPressed(ImGuiKey_GamepadL1, false) || ImGui::IsKeyPressed(ImGuiKey_Q, false) ? -1 : 0;
        if (step) {
            int i = cur;
            do i = (i + step + ntabs) % ntabs; while (!tabs[i].on);
            g_tab_request = tabs[i].id;
            // the cursor on the tab bar goes along (left behind, A on it switched straight back; user 2026-10-11)
            if (focused_tab != -99) g_focus_tab = tabs[i].id, g_focus_frames = 0;
        }
    }
    // Down with the cursor on the tab bar: the page's first row (option rows; other pages keep ImGui's own pick)
    bool down_from_tab = focused_tab != -99 && ImGui::GetCurrentContext()->NavCursorVisible && !any_popup &&
                         (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadDown) || ImGui::IsKeyPressed(ImGuiKey_GamepadLStickDown) ||
                          ImGui::IsKeyPressed(ImGuiKey_DownArrow));
    opt_focus_first(down_from_tab);
    if (ImGui::BeginTabBar("##tabs", ImGuiTabBarFlags_NoTabListScrollingButtons)) {
        for (int k = 0; k < ntabs; k++) {
            const Tab &t = tabs[k];
            ImGuiTabItemFlags f = g_tab_request == t.id && t.on ? ImGuiTabItemFlags_SetSelected : 0;
            char lbl[64];
            snprintf(lbl, sizeof lbl, prelaunch ? " %s ###tab_%d" : "  %s  ###tab_%d", t.name, t.id);  // (stable ID across EN/ES switch)
            ImGui::BeginDisabled(!t.on);  // (out of the game: Save Editor, Warp, Cheats)
            // focus (controller / keyboard): the tab lights up a little with a gold bar along its bottom, instead of
            // ImGui's outline (it sits 4 px outside the tab and the tab bar's clipping could cut its top off on macOS)
            // (focused_tab: from the frame before - colours go in before the tab is drawn)
            bool lit = focused_tab == t.id && ImGui::GetCurrentContext()->NavCursorVisible;
            ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));
            if (lit) {
                ImGui::PushStyleColor(ImGuiCol_Tab, THEME_HOVER);
                ImGui::PushStyleColor(ImGuiCol_TabHovered, THEME_HOVER);
            }
            if (g_focus_tab == -1 && !prelaunch) g_focus_tab = 8;  // (no Prelaunch in game: Controls, the first tab)
            bool focus_here = g_focus_tab == t.id || (g_focus_tab == -100 && t.id == g_tab);
            bool open = ImGui::BeginTabItem(lbl, NULL, f);
            ImGui::PopStyleColor(lit ? 3 : 1);
            if (focus_here) {  // the controller's cursor starts on this tab (SetKeyboardFocusHere skips tabs: no tab stop)
                ImGui::SetFocusID(ImGui::GetItemID(), ImGui::GetCurrentWindow());
                ImGui::SetNavCursorVisible(true);
                // a few frames: the page's child window appearing makes ImGui pick its first widget once it's laid out
                if (++g_focus_frames >= 4) g_focus_tab = -99, g_focus_frames = 0;
                else g_focus_tab = t.id;
            }
            if (lit) {
                ImVec2 a = ImGui::GetItemRectMin(), b = ImGui::GetItemRectMax();
                float h = 3.0f * scale > 2.0f ? 3.0f * scale : 2.0f;
                ImDrawList *dl = ImGui::GetWindowDrawList();
                dl->AddRectFilled(ImVec2(a.x + 2, b.y - h), ImVec2(b.x - 2, b.y), THEME_GOLD_BRIGHT_U32);
                theme_diamond(dl, ImVec2((a.x + b.x) * 0.5f, b.y - h * 0.5f), 3.6f * scale, THEME_GOLD_BRIGHT_U32);
            }
            if (ImGui::IsItemFocused()) focused_tab = t.id;
            else if (focused_tab == t.id) focused_tab = -99;
            ImGui::EndDisabled();
            if (open) {
                g_tab = t.id;
                ImGui::Spacing();
                ImGui::BeginChild("##page", ImVec2(0, 0), ImGuiChildFlags_None,  // (the rest of the window: no hint line)
                                  ImGuiWindowFlags_NavFlattened);
                // Down from the tab bar, pages that aren't option rows (Prelaunch, Controls, Warp): their first control
                // (option-row pages: opt_focus_first)
                if (down_from_tab && (t.id == -1 || t.id == 8 || t.id == 4)) {
                    opt_focus_first(false);
                    ImGui::SetKeyboardFocusHere();
                    ImGui::SetNavCursorVisible(true);
                }
                switch (t.id) {
                case -1: prelaunch(scale); break;
                case 0: tab_display(); break;
                case 1: tab_audio(); break;
                case 2:
                    if (game_in_play()) save_editor_draw(scale);
                    else ImGui::TextDisabled("Load a save file and get into the game to edit it.");
                    break;
                case 3: rando_tab_draw(scale); break;
                case 4: if (warp_tab_draw(scale)) set_open(false); break;
                case 5: cheats_draw(scale); break;
                case 6: tab_game(); break;
                case 7: tab_cosmetics(); break;
                case 8: tab_about(); break;
                case 9: tab_quit(scale, in_game); break;
                case 10: launcher_mods_tab(scale); break;
                }
                static const char *scroll_test = getenv("LARECOMP_MENU_SCROLL");  // test hook: page scroll, 0..1
                if (scroll_test) ImGui::SetScrollY(ImGui::GetScrollMaxY() * (float)atof(scroll_test));
                ImGui::EndChild();
                ImGui::EndTabItem();
            }
        }
        g_tab_request = -2;
        opt_focus_first(false);  // (a page without option rows: nothing took it)
        ImGui::EndTabBar();
    }
}

void menu_tabs_draw(float scale, ImFont *font, ImFont *font_big, bool in_game, void (*prelaunch)(float)) {
    ImFont *f0 = g_font, *f1 = g_font_big;
    g_font = font, g_font_big = font_big;
    ImGuiStyle saved = ImGui::GetStyle();  // the menu's look (the start screen has its own style)
    style_init();
    ImGui::GetStyle().ScaleAllSizes(scale);
    if (ImGui::GetStyle().WindowBorderHoverPadding < 1.0f) ImGui::GetStyle().WindowBorderHoverPadding = 1.0f;
    tabs_body(scale, in_game, prelaunch);
    ImGui::GetStyle() = saved;
    g_font = f0, g_font_big = f1;
}

#ifdef __APPLE__
void menu_render(id<MTLDevice> dev, id<MTLCommandBuffer> cb, id<MTLTexture> target) {
    const double tw = target.width, th = target.height;
#else
void menu_render(void *cmd, uint32_t target_w, uint32_t target_h) {
    const double tw = target_w, th = target_h;
#endif
    bool open = g_open.load();
    bool inv = !open && inventory_overlay_wanted();
    bool trk = !open && tracker_overlay_wanted();
    bool chaos = !open && chaos_overlay_wanted();
    bool kbd = g_kbd.load() == 1;
    if (!g_notice_active.load() && !open && !kbd && !g_settings.show_fps && !inv && !trk && !chaos) {
        if (g_inited) { pthread_mutex_lock(&q_lock); q_events.clear(); pthread_mutex_unlock(&q_lock); }
        return;
    }
#ifdef __APPLE__
    if (!g_inited) init(dev);
#else
    if (!g_inited) init();
#endif
    ImGui::SetCurrentContext(g_ctx);
    ImGuiIO &io = ImGui::GetIO();
    io.DisplaySize = ImVec2((float)tw, (float)th);
    io.DisplayFramebufferScale = ImVec2(1, 1);
    static double last;
    double now = SDL_GetTicks() / 1000.0;
    io.DeltaTime = last > 0 && now > last ? (float)(now - last) : 1.0f / 60;
    last = now;
    drain_events(io);
    // fonts are built at 34/56 px for a ~1080 px tall output; scale to the window
    float scale = (float)(th / 1080.0);
    if (scale < 0.45f) scale = 0.45f;
    io.FontGlobalScale = scale;

#ifdef __APPLE__
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = target;
    rp.colorAttachments[0].loadAction = MTLLoadActionLoad;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
#endif
    // spacing/rounding/theme follow output size and active House palette
    static float style_scale = -1;
    static int style_theme = -1;
    if (style_theme != g_settings.menu_theme || fabsf(style_scale - scale) > 0.01f) {
        style_init();
        ImGui::GetStyle().ScaleAllSizes(scale);
        if (ImGui::GetStyle().WindowBorderHoverPadding < 1.0f) ImGui::GetStyle().WindowBorderHoverPadding = 1.0f;
        style_scale = scale;
        style_theme = g_settings.menu_theme;
    }
#ifndef __APPLE__
    if (kbd && kor_fonts_wanted()) {  // name entry in Korean, fonts built without Hangul: rebuild them with it
        io.Fonts->Clear();
        load_fonts(io);
        ImGui_ImplVulkan_CreateFontsTexture();  // (waits for the GPU, replaces the old font texture)
    }
#endif
#ifdef __APPLE__
    ImGui_ImplMetal_NewFrame(rp);
#else
    ImGui_ImplVulkan_NewFrame();
#endif
    ui_nav_repeat(io, ui_text_busy());
    ImGui::NewFrame();

    if (g_settings.show_fps > HUD_OFF) {
        static double hud_t0 = 0.0;
        static int hud_frames = 0;
        static float hud_fps = 0.0f, hud_ms = 0.0f;
        hud_frames++;
        if (hud_t0 <= 0.0 || now - hud_t0 > 2.0) {
            hud_t0 = now;
            hud_frames = 0;
            hud_fps = io.Framerate;
            hud_ms = hud_fps > 0.1f ? (1000.0f / hud_fps) : 0.0f;
        } else if (now - hud_t0 >= 0.50) {
            float inst_fps = (float)(hud_frames / (now - hud_t0));
            if (hud_fps <= 0.1f || fabsf(inst_fps - hud_fps) > hud_fps * 0.15f)
                hud_fps = inst_fps;
            else
                hud_fps = hud_fps * 0.35f + inst_fps * 0.65f;
            hud_ms = hud_fps > 0.1f ? (1000.0f / hud_fps) : 0.0f;
            hud_t0 = now;
            hud_frames = 0;
        }
        const ThemePalette &th = theme_current();
        ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x - 16 * scale, 16 * scale), 0, ImVec2(1, 0));
        ImGui::PushStyleColor(ImGuiCol_WindowBg, ImVec4(th.window.x, th.window.y, th.window.z, 0.86f));
        ImGui::PushStyleColor(ImGuiCol_Border, ImVec4(th.gold.x, th.gold.y, th.gold.z, 0.65f));
        ImGui::PushStyleVar(ImGuiStyleVar_WindowBorderSize, fmaxf(1.0f, 1.2f * scale));
        ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 3.0f * scale);
        ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(14 * scale, 8 * scale));
        ImGui::Begin("##fps", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_AlwaysAutoResize |
                                        ImGuiWindowFlags_NoInputs | ImGuiWindowFlags_NoNav | ImGuiWindowFlags_NoFocusOnAppearing);
        if (g_settings.show_fps == HUD_DETAILED) {
            float sx, sy;
            renderer_get_scale(&sx, &sy);
            ImGui::PushFont(g_menu_font);
            ImGui::TextColored(th.gold_bright, "%.0f fps  |  %.1f ms", hud_fps, hud_ms);
            static const char *const fm_short_en[] = {"Native", "FSR1 UQ", "FSR1 Q", "FSR1 B", "FSR1 P"};
            static const char *const fm_short_es[] = {"Nativo", "FSR1 UC", "FSR1 C", "FSR1 E", "FSR1 R"};
            static const char *const sh_short[] = {"RCAS Off", "RCAS Low", "RCAS Def", "RCAS High"};
            int fm = (g_settings.fsr1_mode >= 0 && g_settings.fsr1_mode < FSR1_N) ? g_settings.fsr1_mode : 0;
            const char *mode_lbl = g_settings.upscaler == UPSCALE_INTEGER ? "Integer"
                                 : (settings_menu_is_es() ? fm_short_es[fm] : fm_short_en[fm]);
            ImGui::TextColored(th.text, "%.0fx%.0f -> %.0fx%.0f  |  %s  |  %s",
                               1920.0f * sx, 1080.0f * sy, io.DisplaySize.x, io.DisplaySize.y,
                               mode_lbl, sh_short[g_settings.sharpness & 3]);
            ImGui::PopFont();
        } else {
            ImGui::PushFont(g_menu_font);
            ImGui::TextColored(th.gold_bright, "%.0f fps", hud_fps);
            ImGui::PopFont();
        }
        ImGui::End();
        ImGui::PopStyleVar(3);
        ImGui::PopStyleColor(2);
    }

    if (trk) tracker_overlay_draw(io.DisplaySize, g_font_big ? g_font_big : ImGui::GetFont());
    if (chaos) chaos_overlay_draw(io.DisplaySize, g_font_big ? g_font_big : ImGui::GetFont());
    if (inv) {
        inventory_overlay_draw(io.DisplaySize, g_font_big ? g_font_big : ImGui::GetFont());
    }

    static float open_anim = 0.0f;
    if (open) open_anim = fminf(1.0f, open_anim + io.DeltaTime / 0.14f);
    else open_anim = 0.0f;

    if (open) {
        float ea = open_anim * open_anim * (3.0f - 2.0f * open_anim);  // smoothstep
        // warm obsidian-sepia backdrop dim
        ImGui::GetBackgroundDrawList()->AddRectFilled(ImVec2(0, 0), io.DisplaySize, IM_COL32(10, 8, 6, (int)(150 * ea)));
        float w = fminf(io.DisplaySize.x * 0.9f, 1500 * scale), h = io.DisplaySize.y - 2 * 18 * scale;  // (all the height: a slim margin)
        ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x * 0.5f, io.DisplaySize.y * 0.5f), ImGuiCond_Always, ImVec2(0.5f, 0.5f));
        ImGui::SetNextWindowSize(ImVec2(w, h), ImGuiCond_Always);
        ImGui::PushStyleVar(ImGuiStyleVar_Alpha, ea);
        ImGui::Begin("##menu", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings);
        theme_trim(scale);
        ImFont *keep_big = g_font_big;  // (the window in the menu's font; header() uses g_font_big)
        g_font_big = g_menu_font_big;
        ImGui::PushFont(g_menu_font);
        // Header styled after Garreg Mach Monastery menus: classical serif gold title, close X, ornamental rule.
        ImGui::PushFont(g_font_big);
        ImGui::TextColored(THEME_GOLD, "%s", tr("Settings", "Ajustes"));
        ImGui::PopFont();
        {
            float bx = 36 * scale;
            ImGui::SameLine(ImGui::GetWindowWidth() - ImGui::GetStyle().WindowPadding.x - bx);
            ImVec2 p = ImGui::GetCursorScreenPos();
            ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));
            bool close = ImGui::InvisibleButton("##close", ImVec2(bx, bx), ImGuiButtonFlags_EnableNav);
            ImGui::PopStyleColor();
            bool hot = ImGui::IsItemHovered() || ImGui::IsItemFocused();
            ImU32 col = hot ? THEME_GOLD_BRIGHT_U32 : THEME_TEXT_DIM_U32;
            float m = bx * 0.3f, t = (hot ? 2.6f : 1.9f) * scale * 1.4f;
            ImDrawList *dl = ImGui::GetWindowDrawList();
            if (hot) {
                dl->AddRectFilled(p, ImVec2(p.x + bx, p.y + bx), THEME_CRIMSON_SOFT_U32, 3 * scale);
                dl->AddRect(p, ImVec2(p.x + bx, p.y + bx), THEME_GOLD_U32, 3 * scale, 0, 1.5f * scale);
            }
            dl->AddLine(ImVec2(p.x + m, p.y + m), ImVec2(p.x + bx - m, p.y + bx - m), col, t);
            dl->AddLine(ImVec2(p.x + bx - m, p.y + m), ImVec2(p.x + m, p.y + bx - m), col, t);
            if (close) set_open(false);
        }
        {
            ImVec2 rp = ImGui::GetCursorScreenPos();
            theme_ornament_rule(ImVec2(rp.x, rp.y - 2 * scale), ImGui::GetContentRegionAvail().x, scale);
            ImGui::Dummy(ImVec2(0, 6 * scale));
        }

        bool any_popup = ImGui::IsPopupOpen("", ImGuiPopupFlags_AnyPopupId), typing = ui_text_busy();  // (before the
        tabs_body(scale, true, NULL);                                                                          //  pages run)
        // B with nothing focused-deeper closes the menu (not the Esc / B that ends typing: typing is from the frame
        // before, so it's still true the frame a field lets go)
        if (!any_popup && !typing && !ui_text_busy() && ImGui::IsWindowFocused(ImGuiFocusedFlags_RootAndChildWindows) &&
            (ImGui::IsKeyPressed(ImGuiKey_GamepadFaceRight, false) || ImGui::IsKeyPressed(ImGuiKey_Escape, false)))
            set_open(false);
        ImGui::PopFont();
        g_font_big = keep_big;
        ImGui::End();
        ImGui::PopStyleVar();
        osk_draw(g_font_big, scale);  // (a text field activated with the controller)
    }

    if (kbd) keyboard_draw(io, scale);
    if (g_notice_active.load()) {
        char message[sizeof notice_text];
        pthread_mutex_lock(&notice_lock);
        snprintf(message, sizeof message, "%s", notice_text);
        pthread_mutex_unlock(&notice_lock);
        ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x * .5f, io.DisplaySize.y * .5f), ImGuiCond_Always, ImVec2(.5f,.5f));
        ImGui::SetNextWindowSize(ImVec2(io.DisplaySize.x * .88f, io.DisplaySize.y * .7f), ImGuiCond_Always);
        ImGui::SetNextWindowFocus();
        ImGui::Begin("Save warning", NULL, ImGuiWindowFlags_NoCollapse | ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings);
        ImGui::BeginChild("##notice_text", ImVec2(0, -70 * scale));
        ImGui::TextWrapped("%s", message);
        ImGui::EndChild();
        if (ImGui::Button("Aceptar / A / Enter", ImVec2(-1, 50 * scale))) g_notice_active.store(false);
        ImGui::End();
    }
    ImGui::Render();
    g_text_busy = open && ui_text_busy();
#ifdef __APPLE__
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(), cb, enc);
    [enc endEncoding];
#else
    ImGui_ImplVulkan_RenderDrawData(ImGui::GetDrawData(), (VkCommandBuffer)cmd,  // inside the window image's rendering
                                    (VkPipeline)(uintptr_t)vk_imgui_pipeline());
#endif
}
