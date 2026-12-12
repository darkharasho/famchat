#ifndef RUNNER_WINDOW_BLUR_H_
#define RUNNER_WINDOW_BLUR_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// A blur of the desktop behind parts of the window, for its see-through
// sidebar (lib/screens/chats/chats_shell.dart). Wayland only: the standard
// ext-background-effect-v1 protocol where the compositor offers blur with it
// (KDE Plasma 6.8 and later), else KDE's org_kde_kwin_blur (earlier Plasma).
typedef struct _WindowBlur WindowBlur;

// Null unless the compositor can blur behind a window.
WindowBlur* window_blur_new();

// Blurs behind [areas], a list of [x, y, width, height, corner radius] lists
// in logical pixels from [view]'s top left; an empty list clears the blur.
void window_blur_set(WindowBlur* blur, GtkWidget* toplevel, GtkWidget* view,
                     FlValue* areas);

// Blurs the last [areas] again, after the window's corners change (it was
// maximized, tiled or restored).
void window_blur_refresh(WindowBlur* blur);

void window_blur_free(WindowBlur* blur);

// The see-through window's corner radius, in logical pixels.
constexpr int kWindowCornerRadius = 10;

// Whether [toplevel]'s corners are square now: maximized, tiled or full
// screen.
bool window_blur_square_corners(GtkWidget* toplevel);

// Gives [toplevel]'s frame (its shadow) kWindowCornerRadius corners, square while it is maximized,
// tiled or full screen. Blurred areas that reach a corner follow it; the app
// clips itself to the same corners (lib/window/title_bar.dart), since GTK
// doesn't clip the Flutter view.
void window_blur_round_window(GtkWidget* toplevel);

#endif  // RUNNER_WINDOW_BLUR_H_
