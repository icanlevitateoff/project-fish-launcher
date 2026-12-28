#include <gtk/gtk.h>
#include <unistd.h>

#include "my_application.h"

// Whether the arguments ask for something that needs no window
static gboolean only_terminal(int argc, char** argv) {
  static const gchar* const flags[] = {"--no-window", "--test", "--help", "-h", "--list", "--add", nullptr};
  for (int i = 1; i < argc; i++) {
    if (g_strv_contains(flags, argv[i])) {
      return TRUE;
    }
  }
  return FALSE;
}

// Continues as the launcher without a window, which needs neither a display nor
// Flutter. Only returns if it's missing, as it is after "flutter run".
static void run_in_terminal(char** argv) {
  g_autofree gchar* self = g_file_read_link("/proc/self/exe", nullptr);
  if (self == nullptr) {
    return;
  }
  g_autofree gchar* directory = g_path_get_dirname(self);
  g_autofree gchar* program = g_build_filename(directory, "fish-launcher-terminal", nullptr);
  execv(program, argv);
}

int main(int argc, char** argv) {
  if (only_terminal(argc, argv)) {
    run_in_terminal(argv);
  } else if (!gtk_init_check(nullptr, nullptr)) {
    // A display that doesn't answer is as good as none
    g_unsetenv("DISPLAY");
    g_unsetenv("WAYLAND_DISPLAY");
    run_in_terminal(argv);
  }

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
