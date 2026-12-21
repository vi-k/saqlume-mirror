// Saqlume: W3. The host's layout group and keymap reach clients and outlive a reset of the key
// state, which every change of focus makes.
#ifdef NDEBUG
#error "layout_test requires assertions"
#endif
#include <wayland-client.h>
#include <glib.h>
#include <sys/socket.h>
#include <unistd.h>

#include <atomic>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>

#include "wnv_internal.h"

namespace {

struct Keyboard {
  int keymaps = 0;
  int enters = 0;
  uint32_t group = 99;
};

const wl_keyboard_listener kKeyboardListener = {
    [](void* data, wl_keyboard*, uint32_t, int32_t fd, uint32_t) {
      static_cast<Keyboard*>(data)->keymaps++;
      close(fd);
    },
    [](void* data, wl_keyboard*, uint32_t, wl_surface*, wl_array*) {
      static_cast<Keyboard*>(data)->enters++;
    },
    [](void*, wl_keyboard*, uint32_t, wl_surface*) {},
    [](void*, wl_keyboard*, uint32_t, uint32_t, uint32_t, uint32_t) {},
    [](void* data, wl_keyboard*, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t group) {
      static_cast<Keyboard*>(data)->group = group;
    },
    [](void*, wl_keyboard*, int32_t, int32_t) {},
};

struct Globals {
  wl_compositor* compositor = nullptr;
  wl_seat* seat = nullptr;
};

}  // namespace

int main() {
  wnv::CompositorConfig config;
  config.enable_dmabuf = false;
  config.socket_name = "wnv-layout-test";  // Never scan/clean the host's sockets.
  config.xkb_layout = "us,ru";
  config.xkb_variant = ",";
  wnv::CompositorImpl comp(config, wnv::CompositorCallbacks());
  std::string error;
  if (!comp.Init(&error)) {
    std::fprintf(stderr, "Compositor init failed: %s\n", error.c_str());
    return 1;
  }
  int sockets[2];
  assert(socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sockets) == 0);
  wl_client* server_client = wl_client_create(comp.display, sockets[0]);
  wl_display* client = wl_display_connect_to_fd(sockets[1]);
  assert(server_client && client);
  auto roundtrip = [&] {
    std::atomic<bool> done{false};
    int result = 0;
    std::thread peer([&] {
      result = wl_display_roundtrip(client);
      done.store(true);
    });
    while (!done.load()) {
      assert(wl_event_loop_dispatch(comp.loop, 1) >= 0);
      wl_display_flush_clients(comp.display);
      while (g_main_context_iteration(nullptr, FALSE)) {
      }
    }
    peer.join();
    return result;
  };

  Globals globals;
  wl_registry* registry = wl_display_get_registry(client);
  const wl_registry_listener listener = {
      [](void* data, wl_registry* registry, uint32_t name, const char* interface, uint32_t) {
        auto* g = static_cast<Globals*>(data);
        if (strcmp(interface, "wl_compositor") == 0) {
          g->compositor = static_cast<wl_compositor*>(
              wl_registry_bind(registry, name, &wl_compositor_interface, 4));
        } else if (strcmp(interface, "wl_seat") == 0) {
          g->seat = static_cast<wl_seat*>(wl_registry_bind(registry, name, &wl_seat_interface, 7));
        }
      },
      [](void*, wl_registry*, uint32_t) {},
  };
  wl_registry_add_listener(registry, &listener, &globals);
  assert(roundtrip() >= 0);
  assert(globals.compositor && globals.seat);

  Keyboard keyboard;
  wl_keyboard* kb = wl_seat_get_keyboard(globals.seat);
  wl_keyboard_add_listener(kb, &kKeyboardListener, &keyboard);
  wl_surface* window = wl_compositor_create_surface(globals.compositor);
  assert(roundtrip() >= 0);
  assert(keyboard.keymaps == 1);
  wl_resource* window_resource = wl_client_get_object(
      server_client, wl_proxy_get_id(reinterpret_cast<wl_proxy*>(window)));
  assert(window_resource);
  comp.SetKeyboardFocus(wnv::SurfaceFromResource(window_resource));
  assert(roundtrip() >= 0);
  assert(keyboard.enters == 1 && keyboard.group == 0);
  std::puts("PASS a client starts at the keymap's first layout");

  comp.SetLayoutGroup(1);
  assert(roundtrip() >= 0);
  assert(comp.group == 1 && keyboard.group == 1);
  std::puts("PASS the host's layout group reaches the client");

  // SetFocus and SetHostActive reset the key state this way; it used to land on group 0.
  comp.ResetKeyState({});
  comp.SendModifiers(comp.keyboard_focus);
  assert(roundtrip() >= 0);
  assert(comp.group == 1 && keyboard.group == 1);
  std::puts("PASS a reset of the key state keeps the host's layout group");

  comp.SetLayoutGroup(5);
  assert(comp.group == 1 && comp.layout_lock == 1);
  std::puts("PASS a group the keymap does not have is ignored");

  assert(comp.SetKeymap("", "", "us,de,ru", ",,", "", &error));
  assert(roundtrip() >= 0);
  assert(keyboard.keymaps == 2 && comp.group == 1 && keyboard.group == 1);
  std::puts("PASS a new keymap reaches the client and keeps a group it still has");

  assert(comp.SetKeymap("", "", "us", "", "", &error));
  assert(roundtrip() >= 0);
  assert(keyboard.keymaps == 3 && comp.group == 0 && comp.layout_lock == 0);
  assert(keyboard.group == 0);
  std::puts("PASS a keymap without the locked group starts at its first layout");

  const uint32_t size = comp.keymap_size;
  assert(!comp.SetKeymap("", "", "no-such-layout", "", "", &error));
  assert(roundtrip() >= 0);
  assert(keyboard.keymaps == 3 && comp.keymap_size == size && !error.empty());
  std::puts("PASS names that do not compile leave the old keymap");

  wl_keyboard_destroy(kb);
  wl_surface_destroy(window);
  wl_display_disconnect(client);
  return 0;
}
