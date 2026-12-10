#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shobjidl.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr char kWindowChannel[] = "soundisle/window";

/// Owns the single COM initialization this window needs.
///
/// The taskbar API is the only COM consumer in the runner, and it has to be
/// called on an initialized thread. A function-local static guarantees exactly
/// one balanced initialize/uninitialize pair.
class TaskbarCom {
 public:
  TaskbarCom() { ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED); }
  ~TaskbarCom() { ::CoUninitialize(); }
};

/// Marks the window as full screen to the shell.
///
/// Without this, the taskbar keeps its always-on-top slot and draws over the
/// bottom edge of a borderless window that covers the whole monitor.
void MarkTaskbarFullscreen(HWND handle, bool fullscreen) {
  static TaskbarCom com;
  (void)com;
  ITaskbarList2* taskbar = nullptr;
  if (FAILED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&taskbar)))) {
    return;
  }
  if (SUCCEEDED(taskbar->HrInit())) {
    taskbar->MarkFullscreenWindow(handle, fullscreen ? TRUE : FALSE);
  }
  taskbar->Release();
}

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  BindWindowChannel();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
    if (start_maximized_) {
      ::ShowWindow(GetHandle(), SW_SHOWMAXIMIZED);
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::BindWindowChannel() {
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kWindowChannel,
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "setFullscreen") {
          bool wanted = fullscreen_;
          if (const auto* value = std::get_if<bool>(call.arguments())) {
            wanted = *value;
          }
          SetFullscreen(wanted);
          result->Success(flutter::EncodableValue(fullscreen_));
          return;
        }
        if (call.method_name() == "toggleFullscreen") {
          SetFullscreen(!fullscreen_);
          result->Success(flutter::EncodableValue(fullscreen_));
          return;
        }
        if (call.method_name() == "isFullscreen") {
          result->Success(flutter::EncodableValue(fullscreen_));
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::SetFullscreen(bool fullscreen) {
  HWND handle = GetHandle();
  if (handle == nullptr || fullscreen_ == fullscreen) {
    return;
  }

  if (fullscreen) {
    saved_style_ = ::GetWindowLongW(handle, GWL_STYLE);
    saved_maximized_ = ::IsZoomed(handle) != FALSE;
    if (saved_maximized_) {
      // Capture the restored rect, not the maximized one.
      ::ShowWindow(handle, SW_RESTORE);
    }
    ::GetWindowRect(handle, &saved_rect_);

    MONITORINFO monitor_info{};
    monitor_info.cbSize = sizeof(monitor_info);
    if (!::GetMonitorInfoW(
            ::MonitorFromWindow(handle, MONITOR_DEFAULTTONEAREST),
            &monitor_info)) {
      return;
    }
    const RECT monitor = monitor_info.rcMonitor;
    ::SetWindowLongW(handle, GWL_STYLE,
                     saved_style_ & ~(WS_CAPTION | WS_THICKFRAME | WS_SYSMENU |
                                      WS_MINIMIZEBOX | WS_MAXIMIZEBOX));
    ::SetWindowPos(handle, HWND_TOP, monitor.left, monitor.top,
                   monitor.right - monitor.left,
                   monitor.bottom - monitor.top,
                   SWP_FRAMECHANGED | SWP_NOOWNERZORDER);
    MarkTaskbarFullscreen(handle, true);
  } else {
    MarkTaskbarFullscreen(handle, false);
    ::SetWindowLongW(handle, GWL_STYLE, saved_style_);
    ::SetWindowPos(handle, nullptr, saved_rect_.left, saved_rect_.top,
                   saved_rect_.right - saved_rect_.left,
                   saved_rect_.bottom - saved_rect_.top,
                   SWP_FRAMECHANGED | SWP_NOZORDER | SWP_NOACTIVATE);
    if (saved_maximized_) {
      ::ShowWindow(handle, SW_SHOWMAXIMIZED);
    }
  }

  fullscreen_ = fullscreen;
  ::SetForegroundWindow(handle);
}

void FlutterWindow::ApplyWindowState(const WindowState& state) {
  HWND handle = GetHandle();
  if (handle == nullptr) return;

  const RECT& bounds = state.bounds;
  ::SetWindowPos(handle, nullptr, bounds.left, bounds.top,
                 bounds.right - bounds.left, bounds.bottom - bounds.top,
                 SWP_NOZORDER | SWP_NOACTIVATE);
  start_maximized_ = state.maximized;
}

void FlutterWindow::OnDestroy() {
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Persist the placement before the window is torn down; WM_DESTROY has
  // already cleared the handle by the time it reaches Win32Window. Leaving
  // fullscreen first keeps the monitor rect out of the saved state.
  if (message == WM_CLOSE) {
    if (fullscreen_) {
      SetFullscreen(false);
    }
    SaveWindowState(hwnd);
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
