#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"
#include "window_state.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // Applies persisted bounds and remembers whether to open maximized. Call
  // after Create() and before the first frame is shown.
  void ApplyWindowState(const WindowState& state);

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Enters or leaves borderless fullscreen, restoring the exact window rect
  // and styles captured on entry.
  void SetFullscreen(bool fullscreen);
  void BindWindowChannel();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Dart <-> native channel for window controls.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // Whether the window should be maximized once Flutter shows it.
  bool start_maximized_ = false;

  bool fullscreen_ = false;
  LONG saved_style_ = 0;
  RECT saved_rect_{};
  bool saved_maximized_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
