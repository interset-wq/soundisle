#include "my_application.h"

int main(int argc, char** argv) {
  // Flutter's GTK embedder can stall for many seconds on Wayland when the
  // compositor uses fractional scaling (GNOME's scale-monitor-framebuffer).
  // The surface is negotiated at one size while the GL viewport keeps the
  // previous one, so GDK blocks on "Timed out waiting for OpenGL frame" and
  // the window looks frozen until it gives up. That was seen on Intel HD 5300
  // with a 1.25 scale. XWayland avoids the mismatch and starts in well under a
  // second, so prefer it whenever an X display is available. Users who want
  // native Wayland can set SOUNDISLE_WAYLAND=1, and an explicit GDK_BACKEND
  // always wins.
  const gchar* x_display = g_getenv("DISPLAY");
  if (g_getenv("GDK_BACKEND") == nullptr &&
      g_getenv("SOUNDISLE_WAYLAND") == nullptr && x_display != nullptr &&
      *x_display != '\0') {
    g_setenv("GDK_BACKEND", "x11", TRUE);
  }

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
