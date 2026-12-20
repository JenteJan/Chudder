#include "flutter_window.h"

#include <optional>

#include "desktop_multi_window/desktop_multi_window_plugin.h"
#include "flutter/generated_plugin_registrant.h"
#include "decoder_channel.h"
#include "hdr_channel.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  // window_manager's destroy() only posts WM_QUIT, so the message loop can end
  // while the window still exists and OnDestroy has not run. Tear Flutter down
  // here, while this object is whole: otherwise the members die in reverse
  // order with the window alive, the view's child window sends
  // WM_PARENTNOTIFY back to MessageHandler mid-teardown, and the engine is
  // asked for a view it already let go of (access violation on every close).
  // Destroy is safe to repeat: OnDestroy and DestroyWindow check first.
  Destroy();
}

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
  DesktopMultiWindowSetWindowCreatedCallback([](void *controller) {
    auto *flutter_view_controller =
        +reinterpret_cast<flutter::FlutterViewController *>(controller);
    auto *registry = flutter_view_controller->engine();
    RegisterPlugins(registry);
    
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  hdr_channel_ = std::make_unique<HdrChannel>(flutter_controller_->engine());
  decoder_channel_ = std::make_unique<DecoderChannel>(
      flutter_controller_->engine(), GetHandle());
  gpu_memory_channel_ =
      std::make_unique<GpuMemoryChannel>(flutter_controller_->engine());
  external_open_channel_ = std::make_unique<ExternalOpenChannel>(
      flutter_controller_->engine(), GetHandle());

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
  // The channels talk through the engine's messenger, so they go first.
  hdr_channel_ = nullptr;
  decoder_channel_ = nullptr;
  gpu_memory_channel_ = nullptr;
  external_open_channel_ = nullptr;
  // Assigning nullptr empties flutter_controller_ before the controller is
  // deleted, so the messages its teardown sends skip Flutter in
  // MessageHandler.
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (hdr_channel_) {
    hdr_channel_->OnWindowMessage(hwnd, message);
  }
  if (decoder_channel_) {
    decoder_channel_->OnWindowMessage(hwnd, message);
  }
  if (external_open_channel_) {
    LRESULT handled = 0;
    if (external_open_channel_->OnWindowMessage(hwnd, message, wparam, lparam,
                                                &handled)) {
      return handled;
    }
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
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
