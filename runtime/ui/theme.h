// The menus' colours and ornaments (in-game overlay and start screen): Five switchable palettes inspired by
// Fire Emblem: Three Houses (Garreg Mach, Black Eagles, Blue Lions, Golden Deer, Ashen Wolves).
#pragma once
#include <math.h>
#include "imgui.h"
#ifdef __cplusplus
extern "C" {
#include "../settings.h"
}
#else
#include "../settings.h"
#endif

struct ThemePalette {
    ImVec4 gold;
    ImU32  gold_u32;
    ImU32  gold_soft_u32;
    ImU32  gold_faint_u32;
    ImU32  trim_u32;
    ImVec4 gold_bright;
    ImU32  gold_bright_u32;
    ImVec4 gold_dim;

    ImU32  accent_u32;
    ImU32  accent_soft_u32;
    ImU32  accent_fade_u32;

    ImVec4 text;
    ImU32  text_u32;
    ImU32  text_dim_u32;
    ImVec4 quiet;
    ImU32  quiet_u32;

    ImVec4 window;
    ImVec4 child;
    ImVec4 popup;
    ImVec4 frame;
    ImVec4 hover;
    ImVec4 active;
    ImVec4 tab;
    ImVec4 tab_selected;
    ImVec4 separator;

    ImU32  wash_top;
    ImU32  wash_bot;
    ImU32  border_outer;
    ImU32  row_bg;
    ImU32  row_border;
    ImU32  desc_tl, desc_tr, desc_br, desc_bl;
};

static inline const ThemePalette &theme_current(void) {
    static const ThemePalette palettes[THEME_N] = {
        // 0: Garreg Mach — obsidian-umber, antique gold, royal monastery crimson
        {
            ImVec4(0.87f, 0.74f, 0.45f, 1.0f), IM_COL32(223, 188, 114, 255), IM_COL32(223, 188, 114, 115),
            IM_COL32(223, 188, 114, 52), IM_COL32(206, 170, 96, 130), ImVec4(0.97f, 0.85f, 0.57f, 1.0f),
            IM_COL32(246, 218, 146, 255), ImVec4(0.56f, 0.45f, 0.26f, 1.0f),
            IM_COL32(118, 36, 44, 185), IM_COL32(104, 30, 38, 120), IM_COL32(72, 24, 30, 20),
            ImVec4(0.96f, 0.93f, 0.87f, 1.0f), IM_COL32(244, 237, 224, 255), IM_COL32(208, 196, 176, 255),
            ImVec4(0.69f, 0.64f, 0.55f, 1.0f), IM_COL32(176, 163, 141, 255),
            ImVec4(0.085f, 0.072f, 0.068f, 0.95f), ImVec4(0.115f, 0.096f, 0.088f, 0.88f), ImVec4(0.080f, 0.067f, 0.063f, 0.98f),
            ImVec4(0.155f, 0.130f, 0.118f, 1.0f), ImVec4(0.32f, 0.16f, 0.17f, 1.0f), ImVec4(0.43f, 0.19f, 0.20f, 1.0f),
            ImVec4(0.125f, 0.105f, 0.095f, 0.96f), ImVec4(0.34f, 0.16f, 0.17f, 1.0f), ImVec4(0.48f, 0.39f, 0.24f, 0.72f),
            IM_COL32(46, 36, 30, 38), IM_COL32(10, 8, 8, 60), IM_COL32(168, 136, 78, 145),
            IM_COL32(22, 18, 16, 130), IM_COL32(198, 166, 98, 54),
            IM_COL32(34, 27, 23, 185), IM_COL32(24, 19, 17, 175), IM_COL32(16, 13, 12, 195), IM_COL32(22, 18, 16, 195),
        },
        // 1: Black Eagles — jet charcoal, Adrestian imperial crimson, bright gold
        {
            ImVec4(0.92f, 0.75f, 0.42f, 1.0f), IM_COL32(235, 191, 107, 255), IM_COL32(235, 191, 107, 118),
            IM_COL32(235, 191, 107, 50), IM_COL32(196, 62, 66, 135), ImVec4(1.00f, 0.87f, 0.56f, 1.0f),
            IM_COL32(255, 222, 143, 255), ImVec4(0.62f, 0.44f, 0.22f, 1.0f),
            IM_COL32(146, 26, 34, 200), IM_COL32(128, 24, 32, 135), IM_COL32(84, 16, 22, 22),
            ImVec4(0.97f, 0.94f, 0.90f, 1.0f), IM_COL32(247, 240, 230, 255), IM_COL32(212, 196, 184, 255),
            ImVec4(0.72f, 0.62f, 0.58f, 1.0f), IM_COL32(184, 158, 148, 255),
            ImVec4(0.072f, 0.056f, 0.060f, 0.95f), ImVec4(0.105f, 0.074f, 0.078f, 0.88f), ImVec4(0.066f, 0.050f, 0.054f, 0.98f),
            ImVec4(0.150f, 0.105f, 0.110f, 1.0f), ImVec4(0.39f, 0.12f, 0.14f, 1.0f), ImVec4(0.54f, 0.15f, 0.18f, 1.0f),
            ImVec4(0.118f, 0.082f, 0.086f, 0.96f), ImVec4(0.42f, 0.13f, 0.15f, 1.0f), ImVec4(0.56f, 0.24f, 0.22f, 0.78f),
            IM_COL32(58, 20, 24, 42), IM_COL32(10, 6, 8, 65), IM_COL32(188, 64, 62, 155),
            IM_COL32(24, 14, 16, 138), IM_COL32(210, 148, 92, 58),
            IM_COL32(38, 19, 22, 188), IM_COL32(24, 14, 16, 178), IM_COL32(16, 10, 12, 198), IM_COL32(24, 14, 16, 198),
        },
        // 2: Blue Lions — Faerghus royal navy, noble sapphire, silver-champagne
        {
            ImVec4(0.84f, 0.86f, 0.93f, 1.0f), IM_COL32(214, 220, 237, 255), IM_COL32(204, 214, 236, 118),
            IM_COL32(190, 206, 236, 52), IM_COL32(182, 200, 232, 128), ImVec4(0.95f, 0.90f, 0.74f, 1.0f),
            IM_COL32(242, 230, 189, 255), ImVec4(0.48f, 0.56f, 0.72f, 1.0f),
            IM_COL32(34, 72, 128, 200), IM_COL32(28, 58, 108, 130), IM_COL32(20, 40, 76, 22),
            ImVec4(0.93f, 0.95f, 0.98f, 1.0f), IM_COL32(237, 242, 250, 255), IM_COL32(192, 204, 222, 255),
            ImVec4(0.60f, 0.67f, 0.78f, 1.0f), IM_COL32(153, 171, 199, 255),
            ImVec4(0.056f, 0.080f, 0.135f, 0.95f), ImVec4(0.078f, 0.110f, 0.180f, 0.88f), ImVec4(0.052f, 0.074f, 0.125f, 0.98f),
            ImVec4(0.115f, 0.155f, 0.240f, 1.0f), ImVec4(0.16f, 0.27f, 0.46f, 1.0f), ImVec4(0.20f, 0.34f, 0.58f, 1.0f),
            ImVec4(0.090f, 0.128f, 0.205f, 0.96f), ImVec4(0.17f, 0.29f, 0.50f, 1.0f), ImVec4(0.42f, 0.50f, 0.66f, 0.72f),
            IM_COL32(26, 44, 78, 42), IM_COL32(6, 10, 20, 62), IM_COL32(148, 170, 208, 148),
            IM_COL32(14, 22, 38, 138), IM_COL32(170, 190, 224, 56),
            IM_COL32(20, 32, 54, 188), IM_COL32(16, 24, 42, 178), IM_COL32(11, 16, 28, 198), IM_COL32(15, 22, 38, 198),
        },
        // 3: Golden Deer — warm Leicester umber, sunlit amber, luminous gold
        {
            ImVec4(0.95f, 0.80f, 0.42f, 1.0f), IM_COL32(242, 204, 107, 255), IM_COL32(242, 204, 107, 122),
            IM_COL32(242, 204, 107, 56), IM_COL32(228, 186, 92, 140), ImVec4(1.00f, 0.91f, 0.62f, 1.0f),
            IM_COL32(255, 232, 158, 255), ImVec4(0.64f, 0.50f, 0.22f, 1.0f),
            IM_COL32(148, 104, 26, 195), IM_COL32(126, 86, 22, 130), IM_COL32(88, 60, 16, 22),
            ImVec4(0.98f, 0.95f, 0.87f, 1.0f), IM_COL32(250, 242, 222, 255), IM_COL32(220, 204, 172, 255),
            ImVec4(0.74f, 0.66f, 0.49f, 1.0f), IM_COL32(189, 168, 125, 255),
            ImVec4(0.095f, 0.078f, 0.052f, 0.95f), ImVec4(0.130f, 0.106f, 0.070f, 0.88f), ImVec4(0.088f, 0.072f, 0.048f, 0.98f),
            ImVec4(0.175f, 0.142f, 0.092f, 1.0f), ImVec4(0.36f, 0.27f, 0.12f, 1.0f), ImVec4(0.49f, 0.36f, 0.14f, 1.0f),
            ImVec4(0.142f, 0.115f, 0.074f, 0.96f), ImVec4(0.38f, 0.28f, 0.12f, 1.0f), ImVec4(0.60f, 0.48f, 0.24f, 0.76f),
            IM_COL32(62, 46, 22, 42), IM_COL32(14, 10, 6, 62), IM_COL32(204, 164, 76, 152),
            IM_COL32(26, 20, 14, 138), IM_COL32(224, 184, 96, 58),
            IM_COL32(42, 32, 20, 188), IM_COL32(30, 23, 15, 178), IM_COL32(20, 15, 10, 198), IM_COL32(28, 22, 14, 198),
        },
        // 4: Ashen Wolves — Abyssal plum-slate, amethyst accent, moonlit silver-lavender
        {
            ImVec4(0.84f, 0.80f, 0.92f, 1.0f), IM_COL32(214, 204, 235, 255), IM_COL32(206, 194, 230, 118),
            IM_COL32(196, 180, 224, 52), IM_COL32(190, 176, 218, 128), ImVec4(0.95f, 0.92f, 1.00f, 1.0f),
            IM_COL32(242, 235, 255, 255), ImVec4(0.54f, 0.47f, 0.68f, 1.0f),
            IM_COL32(84, 48, 114, 200), IM_COL32(68, 38, 94, 132), IM_COL32(46, 26, 66, 22),
            ImVec4(0.94f, 0.92f, 0.97f, 1.0f), IM_COL32(240, 235, 247, 255), IM_COL32(204, 194, 218, 255),
            ImVec4(0.66f, 0.60f, 0.75f, 1.0f), IM_COL32(168, 153, 191, 255),
            ImVec4(0.078f, 0.064f, 0.106f, 0.95f), ImVec4(0.108f, 0.088f, 0.145f, 0.88f), ImVec4(0.072f, 0.058f, 0.098f, 0.98f),
            ImVec4(0.148f, 0.122f, 0.195f, 1.0f), ImVec4(0.28f, 0.19f, 0.38f, 1.0f), ImVec4(0.37f, 0.24f, 0.50f, 1.0f),
            ImVec4(0.122f, 0.098f, 0.162f, 0.96f), ImVec4(0.30f, 0.20f, 0.40f, 1.0f), ImVec4(0.50f, 0.43f, 0.62f, 0.74f),
            IM_COL32(44, 32, 62, 42), IM_COL32(10, 8, 16, 62), IM_COL32(170, 154, 198, 148),
            IM_COL32(20, 16, 28, 138), IM_COL32(188, 174, 214, 56),
            IM_COL32(30, 24, 42, 188), IM_COL32(22, 18, 32, 178), IM_COL32(15, 12, 22, 198), IM_COL32(21, 17, 30, 198),
        },
    };
    int idx = g_settings.menu_theme;
    return palettes[(idx >= 0 && idx < THEME_N) ? idx : 0];
}

// Dynamic macros keeping every existing UI file synced with the active House palette.
#define THEME_GOLD (theme_current().gold)
#define THEME_GOLD_U32 (theme_current().gold_u32)
#define THEME_GOLD_SOFT_U32 (theme_current().gold_soft_u32)
#define THEME_GOLD_FAINT_U32 (theme_current().gold_faint_u32)
#define THEME_TRIM_U32 (theme_current().trim_u32)
#define THEME_GOLD_BRIGHT (theme_current().gold_bright)
#define THEME_GOLD_BRIGHT_U32 (theme_current().gold_bright_u32)
#define THEME_GOLD_DIM (theme_current().gold_dim)
#define THEME_CRIMSON_U32 (theme_current().accent_u32)
#define THEME_CRIMSON_SOFT_U32 (theme_current().accent_soft_u32)
#define THEME_CRIMSON_FADE_U32 (theme_current().accent_fade_u32)
#define THEME_TEXT (theme_current().text)
#define THEME_TEXT_U32 (theme_current().text_u32)
#define THEME_TEXT_DIM_U32 (theme_current().text_dim_u32)
#define THEME_QUIET (theme_current().quiet)
#define THEME_QUIET_U32 (theme_current().quiet_u32)
#define THEME_WINDOW (theme_current().window)
#define THEME_CHILD (theme_current().child)
#define THEME_POPUP (theme_current().popup)
#define THEME_FRAME (theme_current().frame)
#define THEME_HOVER (theme_current().hover)
#define THEME_ACTIVE (theme_current().active)
#define THEME_TAB (theme_current().tab)
#define THEME_TAB_SELECTED (theme_current().tab_selected)
#define THEME_SEPARATOR (theme_current().separator)

// Small centered diamond crest used in dividers, headers and focus markers.
static inline void theme_diamond(ImDrawList *dl, ImVec2 c, float r, ImU32 col) {
    dl->AddQuadFilled(ImVec2(c.x, c.y - r), ImVec2(c.x + r, c.y), ImVec2(c.x, c.y + r), ImVec2(c.x - r, c.y), col);
}

// Tapered metallic rule with a miniature diamond crest at the center.
static inline void theme_ornament_rule(ImVec2 p0, float width, float scale) {
    const ThemePalette &th = theme_current();
    ImDrawList *dl = ImGui::GetWindowDrawList();
    if (width <= 12.0f * scale) return;
    float cx = p0.x + width * 0.5f, y = p0.y;
    float gap = 9.0f * scale;
    float t = 1.25f * scale > 1.0f ? 1.25f * scale : 1.0f;
    ImU32 edge = (th.gold_u32 & 0x00FFFFFFu) | 0x12000000u;
    ImU32 mid  = (th.gold_u32 & 0x00FFFFFFu) | 0xAF000000u;
    dl->AddRectFilledMultiColor(ImVec2(p0.x, y - t * 0.5f), ImVec2(cx - gap, y + t * 0.5f), edge, mid, mid, edge);
    dl->AddRectFilledMultiColor(ImVec2(cx + gap, y - t * 0.5f), ImVec2(p0.x + width, y + t * 0.5f), mid, edge, edge, mid);
    theme_diamond(dl, ImVec2(cx, y), 4.0f * scale, th.gold_u32);
    theme_diamond(dl, ImVec2(cx - 11.5f * scale, y), 1.8f * scale, th.gold_soft_u32);
    theme_diamond(dl, ImVec2(cx + 11.5f * scale, y), 1.8f * scale, th.gold_soft_u32);
}

// Double metallic monastery frame with vertical gradient wash and ornamental corner brackets.
static inline void theme_trim(float scale) {
    const ThemePalette &th = theme_current();
    ImDrawList *dl = ImGui::GetWindowDrawList();
    ImVec2 a = ImGui::GetWindowPos(), s = ImGui::GetWindowSize();
    ImVec2 b(a.x + s.x, a.y + s.y);
    float rnd = ImGui::GetStyle().WindowRounding;

    dl->AddRectFilledMultiColor(a, b, th.wash_top, th.wash_top, th.wash_bot, th.wash_bot);
    dl->AddRect(a, b, th.border_outer, rnd, 0, fmaxf(1.0f, 1.25f * scale));

    float in = 7.0f * scale;
    float ir = rnd > 2.0f * scale ? rnd - 2.0f * scale : 0.0f;
    dl->AddRect(ImVec2(a.x + in, a.y + in), ImVec2(b.x - in, b.y - in), th.trim_u32, ir, 0, fmaxf(1.0f, 1.2f * scale));

    float len = 24.0f * scale;
    float bt = fmaxf(1.5f, 2.2f * scale);
    float d = 3.2f * scale;
    ImVec2 corners[4][3] = {
        {ImVec2(a.x + in, a.y + in), ImVec2(a.x + in + len, a.y + in), ImVec2(a.x + in, a.y + in + len)},
        {ImVec2(b.x - in, a.y + in), ImVec2(b.x - in - len, a.y + in), ImVec2(b.x - in, a.y + in + len)},
        {ImVec2(a.x + in, b.y - in), ImVec2(a.x + in + len, b.y - in), ImVec2(a.x + in, b.y - in - len)},
        {ImVec2(b.x - in, b.y - in), ImVec2(b.x - in - len, b.y - in), ImVec2(b.x - in, b.y - in - len)},
    };
    for (int i = 0; i < 4; i++) {
        dl->AddLine(corners[i][0], corners[i][1], th.gold_u32, bt);
        dl->AddLine(corners[i][0], corners[i][2], th.gold_u32, bt);
        theme_diamond(dl, corners[i][0], d, th.gold_bright_u32);
    }
}
