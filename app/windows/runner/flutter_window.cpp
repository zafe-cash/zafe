#include "flutter_window.h"

#include <mmsystem.h>

#include <algorithm>
#include <iterator>
#include <optional>
#include <string>

#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

bool PlayPaymentSound(const std::string& moment, bool sound) {
  static const char* const kMoments[] = {"approve", "ready", "sent", "received",
                                         "failed"};
  if (std::find(std::begin(kMoments), std::end(kMoments), moment) ==
      std::end(kMoments)) {
    return false;
  }
  if (!sound) {
    return true;
  }
  wchar_t exe[MAX_PATH];
  DWORD length = ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
  if (length == 0 || length == MAX_PATH) {
    return true;
  }
  std::wstring path(exe, length);
  path.resize(path.find_last_of(L'\\') + 1);
  path += L"data\\sounds\\pay_" + std::wstring(moment.begin(), moment.end()) +
          L".wav";
  ::PlaySoundW(path.c_str(), nullptr, SND_FILENAME | SND_ASYNC | SND_NODEFAULT);
  return true;
}

}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  secure_screen_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "xyz.zafe/secure_screen",
      &flutter::StandardMethodCodec::GetInstance());
  secure_screen_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* secure = std::get_if<bool>(call.arguments());
        if (call.method_name() != "setSecure" || secure == nullptr) {
          result->NotImplemented();
          return;
        }
        HWND window = GetHandle();
        BOOL ok = ::SetWindowDisplayAffinity(
            window, *secure ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE);
        if (!ok) {
          ::SetWindowDisplayAffinity(window, *secure ? WDA_MONITOR : WDA_NONE);
        }
        result->Success();
      });
  payment_feedback_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "xyz.zafe/payment_feedback",
      &flutter::StandardMethodCodec::GetInstance());
  payment_feedback_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() != "play" || args == nullptr) {
          result->NotImplemented();
          return;
        }
        auto moment = args->find(flutter::EncodableValue("moment"));
        auto sound = args->find(flutter::EncodableValue("sound"));
        const auto* name = moment == args->end()
                               ? nullptr
                               : std::get_if<std::string>(&moment->second);
        const auto* on = sound == args->end()
                             ? nullptr
                             : std::get_if<bool>(&sound->second);
        result->Success(flutter::EncodableValue(
            name != nullptr && PlayPaymentSound(*name, on == nullptr || *on)));
      });
  power_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "xyz.zafe/power",
      &flutter::StandardMethodCodec::GetInstance());
  sleep_notice_ = RegisterSuspendResumeNotification(
      GetHandle(), DEVICE_NOTIFY_WINDOW_HANDLE);
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  secure_screen_ = nullptr;
  payment_feedback_ = nullptr;
  if (sleep_notice_) {
    UnregisterSuspendResumeNotification(sleep_notice_);
    sleep_notice_ = nullptr;
  }
  power_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_POWERBROADCAST && power_ &&
      (wparam == PBT_APMSUSPEND || wparam == PBT_APMRESUMEAUTOMATIC)) {
    power_->InvokeMethod("sleep", nullptr);
  }
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
