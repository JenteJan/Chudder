#ifndef RUNNER_EXTERNAL_OPEN_CHANNEL_H_
#define RUNNER_EXTERNAL_OPEN_CHANNEL_H_

#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>
#include <vector>

// "uk.jentejan.chudder/external_open": video files opened with Chudder, and
// Chudder's place among Windows' apps for video files.
//
// A file opened with Chudder while a copy runs goes to that copy: the new
// process hands the paths over (ForwardToRunningCopy, WM_COPYDATA) and quits,
// and the running copy comes to the front and plays the file. A start with no
// file still opens a window of its own, as before.
//
// Methods (Dart to host):
//   ready               -> List<String> the files handed over before Dart
//                          listened; "open" calls from then on.
//   defaultPlayerStatus -> Map {listed, canList, canUnlist}
//   listForVideo        -> bool: this copy listed for the video types, for
//                          the user's account (what the installer writes)
//   unlistForVideo      -> bool: that listing taken away again
//   openDefaultApps     -> bool: Settings > Default apps, at Chudder
// Host to Dart:
//   open(List<String>)  the files another start handed over.
class ExternalOpenChannel {
 public:
  ExternalOpenChannel(flutter::FlutterEngine* engine, HWND window);
  ~ExternalOpenChannel();

  // Files from another start of the app. True, with |result| set, when
  // |message| was one.
  bool OnWindowMessage(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam,
                       LRESULT* result);

  // The files among this start's arguments: those that are files on disk.
  static std::vector<std::wstring> FilesInArguments();

  // Hands |files| to a copy that is already running, waiting a few seconds
  // for one that is still starting. False when none runs or it does not
  // answer: this start then opens them itself. Call once, at every start:
  // it also marks this copy as running for later starts.
  static bool ForwardToRunningCopy(const std::vector<std::wstring>& files);

 private:
  void Deliver(std::vector<std::string> files);

  HWND window_;
  bool ready_ = false;
  std::vector<std::string> pending_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_EXTERNAL_OPEN_CHANNEL_H_
