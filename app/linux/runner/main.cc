#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <string>

#include "my_application.h"

// With the display on the NVIDIA card, Mesa has no driver for the compositor's
// GPU and falls back to llvmpipe: everything, video included, drawn on the CPU
// (a 1080p clip can't keep up). If the machine has another GPU Mesa drives (an
// iGPU), render there instead. DRI_PRIME names it by PCI slot
// ("pci-0000_11_00_0"). Keeps DRI_PRIME if already set.
static void use_mesa_gpu() {
  if (getenv("DRI_PRIME") != nullptr) return;
  for (int n = 128; n < 192; n++) {
    char path[64], vendor[16] = {0};
    snprintf(path, sizeof path, "/sys/class/drm/renderD%d/device/vendor", n);
    FILE* f = fopen(path, "r");
    if (f == nullptr) continue;
    bool read = fgets(vendor, sizeof vendor, f) != nullptr;
    fclose(f);
    if (!read || strncmp(vendor, "0x10de", 6) == 0) continue;  // NVIDIA
    snprintf(path, sizeof path, "/sys/class/drm/renderD%d/device", n);
    char* device = realpath(path, nullptr);
    if (device == nullptr) continue;
    const char* slot = strrchr(device, '/');
    slot = slot == nullptr ? device : slot + 1;
    // A PCI address: 0000:11:00.0
    if (strlen(slot) == 12 && slot[4] == ':' && slot[7] == ':' && slot[10] == '.') {
      std::string prime = std::string("pci-") + slot;
      for (char& c : prime) {
        if (c == ':' || c == '.') c = '_';
      }
      setenv("DRI_PRIME", prime.c_str(), 0);
      free(device);
      return;
    }
    free(device);
  }
}

// Flutter 3.50.0 draws the window into its bottom-left quarter when it
// composites without glBlitFramebuffer, which it does on the NVIDIA driver
// (flutter/flutter#196083, cherry-pick #196418). Until a fixed Flutter ships,
// render through Mesa there (the integrated GPU, or llvmpipe), or Flutter's
// software renderer if Mesa's EGL isn't installed. Remove once on a fixed
// Flutter. Setting either variable yourself overrides this.
static void avoid_nvidia_compositing_bug() {
  if (access("/proc/driver/nvidia/version", F_OK) != 0 ||
      getenv("__EGL_VENDOR_LIBRARY_FILENAMES") != nullptr ||
      getenv("FLUTTER_LINUX_RENDERER") != nullptr) {
    return;
  }
  const char* mesa_vendors[] = {
      "/usr/share/glvnd/egl_vendor.d/50_mesa.json",
      "/etc/glvnd/egl_vendor.d/50_mesa.json",
  };
  for (const char* path : mesa_vendors) {
    if (access(path, R_OK) == 0) {
      setenv("__EGL_VENDOR_LIBRARY_FILENAMES", path, 0);
      use_mesa_gpu();
      return;
    }
  }
  setenv("FLUTTER_LINUX_RENDERER", "software", 0);
}

int main(int argc, char** argv) {
  avoid_nvidia_compositing_bug();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
