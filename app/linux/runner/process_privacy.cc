#include "process_privacy.h"

#include <sys/prctl.h>
#include <sys/resource.h>

void process_privacy_disable_core_dumps() {
  prctl(PR_SET_DUMPABLE, 0, 0, 0, 0);
  struct rlimit none = {0, 0};
  setrlimit(RLIMIT_CORE, &none);
}
