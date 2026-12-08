#include "signing_hooks.h"

#include <dlfcn.h>
#include <gio/gio.h>
#include <gio/gunixfdlist.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <unistd.h>

namespace {

using VoidFn = void (*)();
using ArmFn = void (*)(unsigned char);

VoidFn wipe_fn = nullptr;
VoidFn wake_fn = nullptr;
ArmFn arm_fn = nullptr;
GDBusConnection* system_bus = nullptr;
guint subscription = 0;
int sleep_lock = -1;

void arm(bool armed) {
  if (arm_fn != nullptr) {
    arm_fn(armed ? 1 : 0);
  }
}

void release_sleep_lock() {
  if (sleep_lock >= 0) {
    close(sleep_lock);
    sleep_lock = -1;
  }
}

bool take_sleep_lock() {
  if (system_bus == nullptr || sleep_lock >= 0) {
    return sleep_lock >= 0;
  }
  g_autoptr(GError) error = nullptr;
  GUnixFDList* fds = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_with_unix_fd_list_sync(
      system_bus, "org.freedesktop.login1", "/org/freedesktop/login1",
      "org.freedesktop.login1.Manager", "Inhibit",
      g_variant_new("(ssss)", "sleep", ZAFE_APP_NAME,
                    "Clears signing nonces before sleep", "delay"),
      G_VARIANT_TYPE("(h)"), G_DBUS_CALL_FLAGS_NONE, -1, nullptr, &fds,
      nullptr, &error);
  if (reply != nullptr && fds != nullptr) {
    gint32 index = -1;
    g_variant_get(reply, "(h)", &index);
    sleep_lock = g_unix_fd_list_get(fds, index, nullptr);
  }
  g_clear_object(&fds);
  return sleep_lock >= 0;
}

void on_prepare_for_sleep(GDBusConnection* connection,
                          const gchar* sender,
                          const gchar* path,
                          const gchar* interface,
                          const gchar* signal,
                          GVariant* parameters,
                          gpointer data) {
  gboolean sleeping = FALSE;
  g_variant_get(parameters, "(b)", &sleeping);
  if (sleeping) {
    arm(false);
    if (wipe_fn != nullptr) {
      wipe_fn();
    }
    release_sleep_lock();
    return;
  }
  bool locked = take_sleep_lock();
  if (locked && wake_fn != nullptr) {
    wake_fn();
  }
  arm(locked && wipe_fn != nullptr && wake_fn != nullptr);
}

}

void signing_hooks_harden_process() {
  prctl(PR_SET_DUMPABLE, 0, 0, 0, 0);
  struct rlimit none = {0, 0};
  setrlimit(RLIMIT_CORE, &none);
}

void signing_hooks_start() {
  void* lib = dlopen("librust_lib_zafe.so", RTLD_NOW);
  if (lib != nullptr) {
    wipe_fn = reinterpret_cast<VoidFn>(dlsym(lib, "zafe_signing_wipe"));
    wake_fn = reinterpret_cast<VoidFn>(dlsym(lib, "zafe_signing_wake"));
    arm_fn = reinterpret_cast<ArmFn>(dlsym(lib, "zafe_signing_hooks"));
  }
  system_bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr);
  if (system_bus != nullptr) {
    subscription = g_dbus_connection_signal_subscribe(
        system_bus, "org.freedesktop.login1", "org.freedesktop.login1.Manager",
        "PrepareForSleep", "/org/freedesktop/login1", nullptr,
        G_DBUS_SIGNAL_FLAGS_NONE, on_prepare_for_sleep, nullptr, nullptr);
  }
  bool locked = subscription != 0 && take_sleep_lock();
  arm(locked && wipe_fn != nullptr && wake_fn != nullptr);
}

void signing_hooks_stop() {
  arm(false);
  if (subscription != 0) {
    g_dbus_connection_signal_unsubscribe(system_bus, subscription);
    subscription = 0;
  }
  release_sleep_lock();
  g_clear_object(&system_bus);
}
