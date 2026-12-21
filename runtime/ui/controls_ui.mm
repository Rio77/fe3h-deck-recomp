// Control remapping editor (runtime/input_bind.h), shared by the in-game menu's Controls tab (menu.mm) and the start
// screen's Controls page (launcher.mm): a table of Switch inputs with the controller button and the key bound to
// each. Select a binding, then press the new button / key (Esc or 5 s without a press cancels; a button already in
// use swaps over). Drawn in whichever ImGui context is current.
#include <SDL3/SDL.h>
#include <stdio.h>

#include "imgui.h"
#include "theme.h"

extern "C" {
#include "../input_bind.h"
#include "../settings.h"
}

static inline const char *tr(const char *en, const char *es) { return settings_menu_is_es() ? es : en; }

static void cell(int dev, int slot, int fam, int cap_dev, int cap_slot, int ms_left) {
    char lbl[96];
    bool waiting = cap_dev == dev && cap_slot == slot;
    if (waiting)
        snprintf(lbl, sizeof lbl, "%s  %d##%d_%d",
                 dev == BIND_DEV_PAD ? tr("Press a button...", "Pulsa un botón...") : tr("Press a key...", "Pulsa una tecla..."),
                 (ms_left + 999) / 1000, dev, slot);
    else snprintf(lbl, sizeof lbl, "%s##%d_%d", dev == BIND_DEV_PAD ? bind_pad_label(g_bind_pad[slot], fam) :
                                                 bind_key_label(g_bind_key[slot]), dev, slot);
    // changed from the default: gold text; the same button / key on two inputs (a hand-edited ini): red
    const int16_t *t = dev == BIND_DEV_PAD ? g_bind_pad : g_bind_key;
    int n = dev == BIND_DEV_PAD ? BIND_PAD_COUNT : BIND_KEY_COUNT, pushed = 0;
    bool dup = false;
    for (int i = 0; i < n; i++) dup |= i != slot && t[i] == t[slot] && t[slot] > (dev == BIND_DEV_PAD ? -1 : 0);
    if (waiting) { ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(0.55f, 0.42f, 0.12f, 1)); pushed++; }
    else if (dup) { ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(0.55f, 0.16f, 0.12f, 1)); pushed++; }
    if (!bind_is_default_slot(dev, slot)) { ImGui::PushStyleColor(ImGuiCol_Text, THEME_GOLD_BRIGHT); pushed++; }
    if (ImGui::Button(lbl, ImVec2(-FLT_MIN, 0))) {
        if (waiting) bind_capture_cancel();
        else bind_capture_begin(dev, slot);
    }
    ImGui::PopStyleColor(pushed);
    if (waiting && !ImGui::IsItemVisible()) ImGui::SetScrollHereY(0.5f);  // (a capture started by a test hook)
}

extern "C" void controls_bindings_draw(float scale) {
    (void)scale;
    bool es = settings_menu_is_es();
    int fam = bind_label_family();
    static const char *const fam_name[] = {"Nintendo", "Xbox", "PlayStation"};
    int n = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&n);
    const char *pad_name = ids && n > 0 ? SDL_GetGamepadNameForID(ids[0]) : NULL;
    char line[220];
    if (n > 0) {
        if (es) snprintf(line, sizeof line, "Mando: %s  (iconos %s)", pad_name ? pad_name : "conectado", fam_name[fam % 3]);
        else snprintf(line, sizeof line, "Controller: %s  (%s button names)", pad_name ? pad_name : "connected", fam_name[fam % 3]);
    } else {
        if (es) snprintf(line, sizeof line, "Ningún mando conectado  (mostrando iconos %s)", fam_name[fam % 3]);
        else snprintf(line, sizeof line, "No controller connected  (%s button names shown)", fam_name[fam % 3]);
    }
    SDL_free(ids);
    ImGui::TextUnformatted(line);
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr(
        "Select a binding, then press the new button or key. Esc (or 5 seconds) cancels. A button "
        "that's already in use swaps with the old one.",
        "Selecciona una asignación y pulsa el nuevo botón o tecla. Esc (o 5 segundos) cancela. Si ya "
        "está en uso, se intercambia con la anterior."));
    ImGui::PopTextWrapPos();

    int cd, cs, ms;
    bind_capture_active(&cd, &cs, &ms);
    static int seen_serial = -1;
    static char msg[220];
    int rdev, rslot, rother, serial;
    int kind = bind_last_result(&rdev, &rslot, &rother, &serial);
    if (seen_serial < 0) seen_serial = serial;
    if (serial != seen_serial) {
        seen_serial = serial;
        const char *now = rslot < 0 ? "" : rdev == BIND_DEV_PAD ? bind_pad_label(g_bind_pad[rslot], fam) : bind_key_label(g_bind_key[rslot]);
        if (kind == 5)
            snprintf(msg, sizeof msg, es ? "Asignaciones de %s restauradas por defecto." : "%s bindings reset to the defaults.",
                     rdev == BIND_DEV_PAD ? tr("Controller", "mando") : tr("Keyboard", "teclado"));
        else if (kind == 1)
            snprintf(msg, sizeof msg, es ? "%s ahora es %s." : "%s is now %s.", bind_input_name(rslot), now);
        else if (kind == 2)
            snprintf(msg, sizeof msg, es ? "%s ahora es %s; %s pasa a %s (intercambiado)." : "%s is now %s; %s moved to %s (swapped).",
                     bind_input_name(rslot), now, bind_input_name(rother),
                     rdev == BIND_DEV_PAD ? bind_pad_label(g_bind_pad[rother], fam) : bind_key_label(g_bind_key[rother]));
        else if (kind == 3)
            snprintf(msg, sizeof msg, es ? "Cancelado: %s sin cambios." : "Cancelled: %s unchanged.", bind_input_name(rslot));
        else if (kind == 4)
            snprintf(msg, sizeof msg, es ? "Nada pulsado: %s sin cambios." : "Nothing pressed: %s unchanged.", bind_input_name(rslot));
        if (kind == 1 || kind == 2 || kind == 5) settings_save();
    }
    if (msg[0]) ImGui::TextColored(THEME_GOLD, "%s", msg);

    if (ImGui::BeginTable("##binds", 3, ImGuiTableFlags_RowBg | ImGuiTableFlags_SizingStretchProp | ImGuiTableFlags_PadOuterX)) {
        ImGui::TableSetupColumn("Switch", ImGuiTableColumnFlags_WidthStretch, 1.0f);
        ImGui::TableSetupColumn(tr("Controller", "Mando"), ImGuiTableColumnFlags_WidthStretch, 1.3f);
        ImGui::TableSetupColumn(tr("Keyboard", "Teclado"), ImGuiTableColumnFlags_WidthStretch, 1.3f);
        ImGui::TableHeadersRow();
        static const int order[] = {BIND_A, BIND_B, BIND_X, BIND_Y, BIND_L, BIND_R, BIND_ZL, BIND_ZR, BIND_PLUS,
                                    BIND_MINUS, BIND_UP, BIND_DOWN, BIND_LEFT, BIND_RIGHT, BIND_LSTICK, BIND_RSTICK,
                                    BIND_LS_UP, BIND_LS_DOWN, BIND_LS_LEFT, BIND_LS_RIGHT, BIND_RS_UP, BIND_RS_DOWN,
                                    BIND_RS_LEFT, BIND_RS_RIGHT};
        for (int slot : order) {
            ImGui::TableNextRow();
            ImGui::TableNextColumn();
            ImGui::AlignTextToFramePadding();
            ImGui::TextUnformatted(bind_input_name(slot));
            ImGui::TableNextColumn();
            if (slot < BIND_PAD_COUNT) cell(BIND_DEV_PAD, slot, fam, cd, cs, ms);
            else ImGui::TextDisabled("%s", slot < BIND_RS_UP ? tr("Left stick", "Stick izquierdo") : tr("Right stick", "Stick derecho"));
            ImGui::TableNextColumn();
            cell(BIND_DEV_KEY, slot, fam, cd, cs, ms);
        }
        ImGui::EndTable();
    }
    ImGui::Spacing();
    ImGui::BeginDisabled(bind_is_default(BIND_DEV_PAD));
    if (ImGui::Button(tr("Reset controller to defaults", "Restaurar mando por defecto"))) { bind_capture_cancel(); bind_reset(BIND_DEV_PAD); }
    ImGui::EndDisabled();
    ImGui::SameLine();
    ImGui::BeginDisabled(bind_is_default(BIND_DEV_KEY));
    if (ImGui::Button(tr("Reset keyboard to defaults", "Restaurar teclado por defecto"))) { bind_capture_cancel(); bind_reset(BIND_DEV_KEY); }
    ImGui::EndDisabled();
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr(
        "A and B also control Select and Back in menus, and Type and Delete on the on-screen keyboard. "
        "Use two different face buttons for A and B, or the menus and keyboard use the right and bottom face buttons. "
        "Other menu controls stay fixed. Open the in-game menu with F1, Esc, Back + Start, or Home / Guide. "
        "The game's button icons follow the controller bindings.",
        "A y B también controlan Aceptar y Atrás en los menús, y Escribir y Borrar en el teclado en pantalla. "
        "Usa dos botones frontales distintos para A y B; si no, se usarán los botones derecho e inferior. "
        "Abre el menú en juego con F1, Esc, Back + Start o el botón Home / Guía."));
    ImGui::PopTextWrapPos();
}
