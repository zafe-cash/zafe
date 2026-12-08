#include "signing_hooks.h"

#include <werapi.h>

#include <cstdint>

namespace signing_hooks {

namespace {

using VoidFn = void (*)();
using ArmFn = void (*)(uint8_t);

VoidFn wipe_fn = nullptr;
VoidFn wake_fn = nullptr;
ArmFn arm_fn = nullptr;
HPOWERNOTIFY power_notify = nullptr;

void Arm(bool armed) {
  if (arm_fn != nullptr) {
    arm_fn(armed ? 1 : 0);
  }
}

}

void ExcludeFromErrorReporting() {
  wchar_t exe[MAX_PATH];
  DWORD length = ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
  if (length > 0 && length < MAX_PATH) {
    ::WerAddExcludedApplication(exe, FALSE);
  }
}

void Start(HWND window) {
  HMODULE lib = ::LoadLibraryW(L"rust_lib_zafe.dll");
  if (lib != nullptr) {
    wipe_fn = reinterpret_cast<VoidFn>(::GetProcAddress(lib, "zafe_signing_wipe"));
    wake_fn = reinterpret_cast<VoidFn>(::GetProcAddress(lib, "zafe_signing_wake"));
    arm_fn = reinterpret_cast<ArmFn>(::GetProcAddress(lib, "zafe_signing_hooks"));
  }
  power_notify =
      ::RegisterSuspendResumeNotification(window, DEVICE_NOTIFY_WINDOW_HANDLE);
  Arm(power_notify != nullptr && wipe_fn != nullptr && wake_fn != nullptr);
}

void Stop() {
  Arm(false);
  if (power_notify != nullptr) {
    ::UnregisterSuspendResumeNotification(power_notify);
    power_notify = nullptr;
  }
}

void OnPowerBroadcast(WPARAM event) {
  switch (event) {
    case PBT_APMSUSPEND:
      if (wipe_fn != nullptr) {
        wipe_fn();
      }
      break;
    case PBT_APMRESUMEAUTOMATIC:
    case PBT_APMRESUMESUSPEND:
      if (wake_fn != nullptr) {
        wake_fn();
      }
      break;
  }
}

}
