#include "my_application.h"
#include "signing_hooks.h"

int main(int argc, char** argv) {
  signing_hooks_harden_process();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
