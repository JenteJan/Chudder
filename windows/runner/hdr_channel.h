#ifndef RUNNER_HDR_CHANNEL_H_
#define RUNNER_HDR_CHANNEL_H_

#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>

#include <windows.h>

#include <memory>
#include <optional>

// "chudder/hdr": switches the window between an SDR and an HDR (scRGB)
// swap chain on an engine built with HDR support (FlutterDesktopViewSetHdr).
// On a stock engine the export is missing and "supported" answers false, so
// the runner builds and runs on either.
//
// Methods:
//   supported -> bool
//   displayHdr -> bool (whether the window's display is in HDR right now)
//   setHdr {enabled: bool} -> bool (whether the engine took the request)
//   setHdrBrowse {enabled: bool} -> bool (whether the window composites in
//     half float while no HDR shows: asked for with enabled, it does so on a
//     display in HDR only, following the window to other displays and the
//     display's HDR switch; false on an SDR display, an engine without the
//     switch, or with enabled false)
//
// And to Dart:
//   displayHdrChanged (bool): the window moved to a display in or out of HDR,
//   or its display switched HDR on or off.
class HdrChannel {
 public:
  explicit HdrChannel(flutter::FlutterEngine* engine);

  // Every message of the top-level window, to notice a move to another
  // display and a display switching HDR on or off.
  void OnWindowMessage(HWND window, UINT message);

 private:
  bool QueryDisplayHdr();
  // Tells the engine whether to keep float stores while browsing; whether it
  // does so now.
  bool ApplyHdrBrowse(bool enabled);
  void CheckDisplay(HWND window, bool monitor_changes_only);
  // Whether the window's display is in HDR, from the last answer for that
  // display unless |refresh| or the window has moved to another one.
  bool DisplayHdr(HWND window, bool refresh);

  void* view_ = nullptr;  // FlutterDesktopViewRef
  HMONITOR monitor_ = nullptr;
  HMONITOR hdr_monitor_ = nullptr;   // the display hdr_cached_ is for
  std::optional<bool> hdr_cached_;  // whether that display was in HDR
  bool moving_ = false;  // in a drag or resize, settled when it ends
  std::optional<bool> display_hdr_;  // last told to Dart, or asked by it
  bool browse_wanted_ = false;   // float stores while browsing, as Dart asks
  std::optional<bool> browse_applied_;  // as last told to the engine
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_HDR_CHANNEL_H_
