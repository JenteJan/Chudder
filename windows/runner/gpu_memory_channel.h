#ifndef RUNNER_GPU_MEMORY_CHANNEL_H_
#define RUNNER_GPU_MEMORY_CHANNEL_H_

#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>

#include <dxgi1_4.h>
#include <wrl/client.h>

#include <memory>

// "uk.jentejan.chudder/gpu_memory": how much of the graphics card this
// process holds and how much Windows lets it hold, on the adapter Flutter
// draws with. One process-wide figure, so mpv's own D3D11 device counts too.
//
// Windows never refuses video memory: past the card's size it parks
// allocations in system RAM and copies them back over PCIe when they are
// used, and a process over its budget is "intermittently frozen and paged
// out". That is what made a playing copy cost a fullscreen game its frames.
//
// Methods:
//   query -> Map {localUsage, localBudget, nonLocalUsage, nonLocalBudget}
//            in bytes, gameInFront 1 while another program fills the screen
//            in front of us; null when DXGI 1.4 is not there.
class GpuMemoryChannel {
 public:
  explicit GpuMemoryChannel(flutter::FlutterEngine* engine);

 private:
  Microsoft::WRL::ComPtr<IDXGIAdapter3> adapter_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_GPU_MEMORY_CHANNEL_H_
