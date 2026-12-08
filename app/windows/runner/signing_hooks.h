#ifndef RUNNER_SIGNING_HOOKS_H_
#define RUNNER_SIGNING_HOOKS_H_

#include <windows.h>

namespace signing_hooks {

void ExcludeFromErrorReporting();
void Start(HWND window);
void Stop();
void OnPowerBroadcast(WPARAM event);

}

#endif
