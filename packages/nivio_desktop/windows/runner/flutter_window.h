#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "hdr_video_host.h"
#include "media_session.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // OS media session (SMTC) for hardware / Bluetooth media buttons.
  std::unique_ptr<MediaSession> media_session_;

  // Native video window behind the app window for true HDR playback.
  std::unique_ptr<HdrVideoHost> hdr_video_host_;

  // Hands close requests to Dart (_installWindowsCloseHandler in main.dart).
  std::unique_ptr<flutter::MethodChannel<>> window_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
