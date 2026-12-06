#ifndef RUNNER_DECODER_CHANNEL_H_
#define RUNNER_DECODER_CHANNEL_H_

#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>

#include <windows.h>

#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

// "uk.jentejan.chudder/decoders": what the graphics card's video decoder
// takes through D3D11 (the D3D11VA mpv decodes with), for the profile the app
// sends the server - the same JSON as DecoderCapabilities.kt on Android.
//
// Methods:
//   capabilities -> String (JSON), or null when D3D11 has no video device.
//
// The card is asked once per run on a thread of its own, the answer handed
// back on the window's thread (OnWindowMessage).
class DecoderChannel {
 public:
  DecoderChannel(flutter::FlutterEngine* engine, HWND window);

  // Every message of the top-level window: the answer comes back as one.
  void OnWindowMessage(HWND window, UINT message);

 private:
  using Result =
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>;

  // Shared with the asking thread, which may outlive this channel.
  struct Answer {
    std::mutex mutex;
    bool done = false;
    std::optional<std::string> json;
  };

  void Reply(Result& result);

  HWND window_;
  bool asking_ = false;
  std::shared_ptr<Answer> answer_ = std::make_shared<Answer>();
  std::vector<Result> waiting_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_DECODER_CHANNEL_H_
