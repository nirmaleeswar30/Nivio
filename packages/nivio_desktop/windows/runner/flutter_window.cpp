#include "flutter_window.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

// Ends the app if Dart hasn't answered a close request by then.
constexpr UINT_PTR kCloseTimeoutTimer = 0x4e43;  // "NC"
constexpr UINT kCloseTimeoutMs = 5000;

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  media_session_ = std::make_unique<MediaSession>(
      GetHandle(), flutter_controller_->engine()->messenger());
  hdr_video_host_ = std::make_unique<HdrVideoHost>(
      GetHandle(), flutter_controller_->engine()->messenger());
  window_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(), "nivio/window",
      &flutter::StandardMethodCodec::GetInstance());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  window_channel_ = nullptr;
  media_session_ = nullptr;
  hdr_video_host_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Never let a close destroy the window: that tears Flutter and every
  // plugin down inside WM_DESTROY, which hung or crashed and left the process
  // running (same fix as Inzx). Dart hides the window and replies, the reply
  // ends the message loop, and main.cpp ends the process. If Dart has no
  // handler yet, fails, or takes over 5 s, the loop ends anyway.
  if (message == WM_CLOSE && window_channel_) {
    SetTimer(hwnd, kCloseTimeoutTimer, kCloseTimeoutMs, nullptr);
    window_channel_->InvokeMethod(
        "closeRequested", nullptr,
        std::make_unique<flutter::MethodResultFunctions<>>(
            [](const flutter::EncodableValue*) { PostQuitMessage(0); },
            [](const std::string&, const std::string&,
               const flutter::EncodableValue*) { PostQuitMessage(0); },
            [] { PostQuitMessage(0); }));
    return 0;
  }
  if (message == WM_TIMER && wparam == kCloseTimeoutTimer) {
    KillTimer(hwnd, kCloseTimeoutTimer);
    PostQuitMessage(0);
    return 0;
  }

  if (hdr_video_host_) {
    hdr_video_host_->HandleMessage(message, wparam, lparam);
  }
  if (media_session_ && media_session_->HandleMessage(message, wparam, lparam)) {
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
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
