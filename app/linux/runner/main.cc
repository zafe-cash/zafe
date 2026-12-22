#include "my_application.h"
#include "process_privacy.h"

int main(int argc, char** argv) {
  process_privacy_disable_core_dumps();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
