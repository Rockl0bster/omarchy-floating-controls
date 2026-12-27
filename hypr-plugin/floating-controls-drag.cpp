// floating-controls-drag: minimal Hyprland plugin for Omarchy Floating Controls.
// Adapted from BassSnap's bassnap-drag.cpp (https://github.com/iamMrBass/BassSnap, MIT License).
// Reports window move-drag start/end on socket2:
//   custom>>floating-controls,drag-start,<address>
//   custom>>floating-controls,drag-end
// and exposes `hyprctl fcdeco` returning each window's decoration extents
// {"0xaddr":[left,top,right,bottom],...} so snapped windows keep titlebars on screen.
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/layout/LayoutManager.hpp>
#include <hyprland/src/layout/supplementary/DragController.hpp>
#include <hyprland/src/layout/target/Target.hpp>
#include <hyprland/src/ipc/s2/S2.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/render/decorations/DecorationPositioner.hpp>
#include <format>

static HANDLE                     s_handle = nullptr;
static CHyprSignalListener        s_motion, s_ended;
static bool                       s_active = false;
static SP<IPC::Socket1::SCommand> s_decoCmd;

static IPC::Socket1::SResponse fcdeco(const IPC::Socket1::SRequest&) {
    std::string out = "{";
    bool        first = true;
    for (auto& w : Desktop::windowState()->windows()) {
        if (!w) continue;
        auto e = g_pDecorationPositioner->getWindowDecorationReserved(w);
        out += std::format("{}\"0x{:x}\":[{},{},{},{}]", first ? "" : ",", (uintptr_t)w.get(),
                           (int)e.topLeft.x, (int)e.topLeft.y, (int)e.bottomRight.x, (int)e.bottomRight.y);
        first = false;
    }
    return IPC::Socket1::SResponse(out + "}");
}

static void post(std::string data) {
    if (auto& s = IPC::Socket2::sock())
        s->postEvent({.event = "custom", .data = std::move(data)});
}

APICALL EXPORT std::string PLUGIN_API_VERSION() { return HYPRLAND_API_VERSION; }

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    if (std::string(__hyprland_api_get_hash()) != __hyprland_api_get_client_hash())
        throw std::runtime_error("floating-controls-drag: built for a different Hyprland version; rebuild required");

    s_handle = handle;
    s_active = false;
    s_decoCmd = HyprlandAPI::registerHyprCtlCommand(handle, IPC::Socket1::SCommand{.name = "fcdeco", .handler = fcdeco});

    auto& dc = g_layoutManager->dragController();
    s_motion = dc->m_events.motion.listen([] {
        if (s_active) return;
        auto& d = g_layoutManager->dragController();
        if (d->mode() != MBIND_MOVE || !d->dragThresholdReached()) return;
        auto t = d->target();
        auto w = t ? t->window() : nullptr;
        if (!w) return;
        s_active = true;
        post(std::format("floating-controls,drag-start,0x{:x}", (uintptr_t)w.get()));
    });
    s_ended = dc->m_events.ended.listen([] {
        if (!s_active) return;
        s_active = false;
        post("floating-controls,drag-end");
    });
    return {"floating-controls-drag", "Floating Controls: drag-to-snap events for floating titlebars", "Rockl0bster", "2.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    s_motion.reset();
    s_ended.reset();
    if (s_handle && s_decoCmd)
        HyprlandAPI::unregisterHyprCtlCommand(s_handle, s_decoCmd);
    s_decoCmd.reset();
    s_handle = nullptr;
    s_active = false;
}
