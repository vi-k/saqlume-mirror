//
//  Generated file. Do not edit.
//

// clang-format off

#include "generated_plugin_registrant.h"

#include <wayland_native_view/wayland_native_view_plugin.h>

void fl_register_plugins(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) wayland_native_view_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "WaylandNativeViewPlugin");
  wayland_native_view_plugin_register_with_registrar(wayland_native_view_registrar);
}
