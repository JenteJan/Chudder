#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "decoder_channel.h"
#include "external_open_channel.h"
#include "gpu_memory_channel.h"
#include "hdr_channel.h"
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

  // Switches the window between SDR and HDR swap chains for HDR video.
  std::unique_ptr<HdrChannel> hdr_channel_;

  // What the graphics card's video decoder takes, for the server profile.
  std::unique_ptr<DecoderChannel> decoder_channel_;

  // This process's share of the graphics card against its budget.
  std::unique_ptr<GpuMemoryChannel> gpu_memory_channel_;

  // Video files opened with Chudder, and its place among the video apps.
  std::unique_ptr<ExternalOpenChannel> external_open_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
