#include "payment_sounds.h"

#include <gst/gst.h>

namespace {

const char* const kMoments[] = {"approve", "ready", "sent", "received",
                                "failed"};

bool known_moment(const char* moment) {
  for (const char* known : kMoments) {
    if (g_strcmp0(moment, known) == 0) {
      return true;
    }
  }
  return false;
}

bool gstreamer_ready() {
  static const bool ready = gst_init_check(nullptr, nullptr, nullptr);
  return ready;
}

gchar* sound_uri(const char* moment) {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) {
    return nullptr;
  }
  g_autofree gchar* dir = g_path_get_dirname(exe);
  g_autofree gchar* name = g_strdup_printf("pay_%s.ogg", moment);
  g_autofree gchar* path =
      g_build_filename(dir, "data", "sounds", name, nullptr);
  if (!g_file_test(path, G_FILE_TEST_IS_REGULAR)) {
    return nullptr;
  }
  return g_filename_to_uri(path, nullptr, nullptr);
}

void release(GstElement* player) {
  gst_element_set_state(player, GST_STATE_NULL);
  gst_object_unref(player);
}

gboolean on_bus_message(GstBus* bus, GstMessage* message, gpointer data) {
  switch (GST_MESSAGE_TYPE(message)) {
    case GST_MESSAGE_EOS:
    case GST_MESSAGE_ERROR:
      release(GST_ELEMENT(data));
      return G_SOURCE_REMOVE;
    default:
      return G_SOURCE_CONTINUE;
  }
}

void play(const char* moment) {
  if (!gstreamer_ready()) {
    return;
  }
  g_autofree gchar* uri = sound_uri(moment);
  if (uri == nullptr) {
    return;
  }
  GstElement* player = gst_element_factory_make("playbin", nullptr);
  if (player == nullptr) {
    return;
  }
  g_object_set(player, "uri", uri, nullptr);
  GstBus* bus = gst_element_get_bus(player);
  gst_bus_add_watch(bus, on_bus_message, player);
  if (gst_element_set_state(player, GST_STATE_PLAYING) ==
      GST_STATE_CHANGE_FAILURE) {
    gst_bus_remove_watch(bus);
    release(player);
  }
  gst_object_unref(bus);
}

}

bool payment_sounds_play(const char* moment, bool sound) {
  if (!known_moment(moment)) {
    return false;
  }
  if (sound) {
    play(moment);
  }
  return true;
}
