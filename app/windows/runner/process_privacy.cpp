#include "process_privacy.h"

#include <windows.h>

#include <werapi.h>

namespace process_privacy {

void ExcludeFromErrorReporting() {
  wchar_t exe[MAX_PATH];
  DWORD length = ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
  if (length > 0 && length < MAX_PATH) {
    ::WerAddExcludedApplication(exe, FALSE);
  }
}

}
