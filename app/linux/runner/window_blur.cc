#include "window_blur.h"

#include <gdk/gdkwayland.h>
#include <wayland-client.h>

#include <cmath>
#include <cstring>

#include "protocols/ext-background-effect-v1-client.h"
#include "protocols/kde-blur-client.h"

struct _WindowBlur {
  struct wl_display* display;
  // Our own queue, so binding the globals never dispatches GDK's events.
  struct wl_event_queue* queue;
  struct wl_registry* registry;
  struct wl_compositor* compositor;
  // The standard protocol (Plasma 6.8 and later), with what it can do...
  struct ext_background_effect_manager_v1* effects;
  uint32_t effect_caps;
  // ...or KDE's own, before it.
  struct org_kde_kwin_blur_manager* manager;
  // The window's effect, while one is set.
  struct ext_background_effect_surface_v1* effect;
  struct org_kde_kwin_blur* blur;
};

static void effects_capabilities(void* data,
                                 struct ext_background_effect_manager_v1*,
                                 uint32_t flags) {
  static_cast<WindowBlur*>(data)->effect_caps = flags;
}

static const struct ext_background_effect_manager_v1_listener
    kEffectsListener = {effects_capabilities};

static void registry_global(void* data, struct wl_registry* registry,
                            uint32_t name, const char* interface,
                            uint32_t version) {
  WindowBlur* self = static_cast<WindowBlur*>(data);
  if (strcmp(interface, ext_background_effect_manager_v1_interface.name) ==
      0) {
    self->effects = static_cast<struct ext_background_effect_manager_v1*>(
        wl_registry_bind(registry, name,
                         &ext_background_effect_manager_v1_interface, 1));
    ext_background_effect_manager_v1_add_listener(self->effects,
                                                  &kEffectsListener, self);
  } else if (strcmp(interface, org_kde_kwin_blur_manager_interface.name) ==
             0) {
    self->manager = static_cast<struct org_kde_kwin_blur_manager*>(
        wl_registry_bind(registry, name, &org_kde_kwin_blur_manager_interface,
                         1));
  } else if (strcmp(interface, wl_compositor_interface.name) == 0) {
    self->compositor = static_cast<struct wl_compositor*>(
        wl_registry_bind(registry, name, &wl_compositor_interface, 1));
  }
}

static void registry_global_remove(void*, struct wl_registry*, uint32_t) {}

static const struct wl_registry_listener kRegistryListener = {
    registry_global, registry_global_remove};

WindowBlur* window_blur_new() {
  GdkDisplay* gdk_display = gdk_display_get_default();
  if (gdk_display == nullptr || !GDK_IS_WAYLAND_DISPLAY(gdk_display)) {
    return nullptr;
  }
  WindowBlur* self = g_new0(WindowBlur, 1);
  self->display = gdk_wayland_display_get_wl_display(gdk_display);
  self->queue = wl_display_create_queue(self->display);
  self->registry = wl_display_get_registry(self->display);
  wl_proxy_set_queue(reinterpret_cast<struct wl_proxy*>(self->registry),
                     self->queue);
  wl_registry_add_listener(self->registry, &kRegistryListener, self);
  wl_display_roundtrip_queue(self->display, self->queue);
  // A second round for the effect manager's capabilities.
  if (self->effects != nullptr) {
    wl_display_roundtrip_queue(self->display, self->queue);
  }
  const bool standard =
      self->effects != nullptr &&
      (self->effect_caps & EXT_BACKGROUND_EFFECT_MANAGER_V1_CAPABILITY_BLUR);
  if ((!standard && self->manager == nullptr) || self->compositor == nullptr) {
    window_blur_free(self);
    return nullptr;
  }
  return self;
}

// Adds a rounded rectangle to [region] as rows: whole in the middle, and one
// pixel strips stepping in along the corners' curves.
static void add_rounded(struct wl_region* region, double x, double y, double w,
                        double h, double r) {
  r = fmin(fmax(r, 0), fmin(w, h) / 2);
  const int rows = static_cast<int>(ceil(r));
  for (int i = 0; i < rows; i++) {
    const double dy = r - i - 0.5;
    const double in = r - sqrt(fmax(r * r - dy * dy, 0));
    const int left = static_cast<int>(ceil(x + in));
    const int right = static_cast<int>(floor(x + w - in));
    if (right <= left) continue;
    wl_region_add(region, left, static_cast<int>(round(y)) + i, right - left,
                  1);
    wl_region_add(region, left, static_cast<int>(round(y + h)) - 1 - i,
                  right - left, 1);
  }
  const int top = static_cast<int>(round(y)) + rows;
  const int bottom = static_cast<int>(round(y + h)) - rows;
  if (bottom > top) {
    wl_region_add(region, static_cast<int>(ceil(x)), top,
                  static_cast<int>(floor(x + w) - ceil(x)), bottom - top);
  }
}

void window_blur_set(WindowBlur* self, GtkWidget* toplevel, GtkWidget* view,
                     FlValue* areas) {
  if (self == nullptr) return;
  GdkWindow* gdk_window = gtk_widget_get_window(toplevel);
  if (gdk_window == nullptr || !GDK_IS_WAYLAND_WINDOW(gdk_window)) return;
  struct wl_surface* surface = gdk_wayland_window_get_wl_surface(gdk_window);
  if (surface == nullptr) return;

  const size_t count = areas != nullptr &&
                               fl_value_get_type(areas) == FL_VALUE_TYPE_LIST
                           ? fl_value_get_length(areas)
                           : 0;
  const bool standard =
      self->effects != nullptr &&
      (self->effect_caps & EXT_BACKGROUND_EFFECT_MANAGER_V1_CAPABILITY_BLUR);
  if (count == 0 && standard) {
    if (self->effect != nullptr) {
      ext_background_effect_surface_v1_destroy(self->effect);
      self->effect = nullptr;
    }
  } else if (count == 0) {
    if (self->blur != nullptr) {
      org_kde_kwin_blur_manager_unset(self->manager, surface);
      org_kde_kwin_blur_release(self->blur);
      self->blur = nullptr;
    }
  } else {
    // Regions are in the window's own coordinates, which start at the view:
    // the compositor already leaves out GTK's frame (its shadow).
    struct wl_region* region = wl_compositor_create_region(self->compositor);
    for (size_t i = 0; i < count; i++) {
      FlValue* a = fl_value_get_list_value(areas, i);
      if (fl_value_get_type(a) != FL_VALUE_TYPE_LIST ||
          fl_value_get_length(a) != 5) {
        continue;
      }
      double v[5];
      for (int k = 0; k < 5; k++) {
        FlValue* n = fl_value_get_list_value(a, k);
        v[k] = fl_value_get_type(n) == FL_VALUE_TYPE_FLOAT
                   ? fl_value_get_float(n)
                   : fl_value_get_int(n);
      }
      add_rounded(region, v[0], v[1], v[2], v[3], v[4]);
    }
    if (standard) {
      if (self->effect == nullptr) {
        self->effect = ext_background_effect_manager_v1_get_background_effect(
            self->effects, surface);
      }
      ext_background_effect_surface_v1_set_blur_region(self->effect, region);
    } else {
      if (self->blur == nullptr) {
        self->blur = org_kde_kwin_blur_manager_create(self->manager, surface);
      }
      org_kde_kwin_blur_set_region(self->blur, region);
      org_kde_kwin_blur_commit(self->blur);
    }
    wl_region_destroy(region);
  }
  // Both protocols apply the region with the surface's next commit: draw a
  // frame.
  gtk_widget_queue_draw(view);
  wl_display_flush(self->display);
}

void window_blur_free(WindowBlur* self) {
  if (self == nullptr) return;
  if (self->effect != nullptr) {
    ext_background_effect_surface_v1_destroy(self->effect);
  }
  if (self->effects != nullptr) {
    ext_background_effect_manager_v1_destroy(self->effects);
  }
  if (self->blur != nullptr) org_kde_kwin_blur_release(self->blur);
  if (self->manager != nullptr) {
    org_kde_kwin_blur_manager_destroy(self->manager);
  }
  if (self->compositor != nullptr) wl_compositor_destroy(self->compositor);
  if (self->registry != nullptr) wl_registry_destroy(self->registry);
  if (self->queue != nullptr) wl_event_queue_destroy(self->queue);
  g_free(self);
}
