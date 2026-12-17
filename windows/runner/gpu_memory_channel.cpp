#include "gpu_memory_channel.h"

#include <flutter/standard_method_codec.h>

#include <d3dkmthk.h>
#include <shellapi.h>

#include <cstdint>
#include <utility>

#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "shell32.lib")

namespace {

// Whether another program fills the screen in front of us: a game in
// exclusive or borderless full screen, a full-screen video, a presentation.
// Windows says so for whichever window is in front, so ours in full screen
// is told apart by its process.
bool GameInFront() {
  QUERY_USER_NOTIFICATION_STATE state;
  if (FAILED(::SHQueryUserNotificationState(&state))) {
    return false;
  }
  if (state != QUNS_RUNNING_D3D_FULL_SCREEN && state != QUNS_BUSY &&
      state != QUNS_PRESENTATION_MODE) {
    return false;
  }
  DWORD owner = 0;
  ::GetWindowThreadProcessId(::GetForegroundWindow(), &owner);
  return owner != 0 && owner != ::GetCurrentProcessId();
}

}  // namespace

GpuMemoryChannel::GpuMemoryChannel(flutter::FlutterEngine* engine) {
  Microsoft::WRL::ComPtr<IDXGIAdapter> adapter;
  if (engine->GetGraphicsAdapter(adapter.GetAddressOf()) && adapter) {
    adapter.As(&adapter_);
  }
  // The gaming launcher only lowers our own scheduling class. Query it
  // again so diagnostics show what Windows actually accepted.
  wchar_t flag[2] = {};
  if (::GetEnvironmentVariableW(L"CHUDDER_GPU_BELOW_NORMAL", flag, 2) == 1 &&
      flag[0] == L'1') {
    D3DKMT_SCHEDULINGPRIORITYCLASS current;
    if (D3DKMTGetProcessSchedulingPriorityClass(::GetCurrentProcess(),
                                              &current) == 0 &&
        current == D3DKMT_SCHEDULINGPRIORITYCLASS_NORMAL) {
      const auto status = D3DKMTSetProcessSchedulingPriorityClass(
          ::GetCurrentProcess(), D3DKMT_SCHEDULINGPRIORITYCLASS_BELOW_NORMAL);
      if (status != 0) {
        ::OutputDebugStringW(L"Chudder: GPU scheduling request failed\n");
      }
    }
  }
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine->messenger(), "uk.jentejan.chudder/gpu_memory",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "query") {
      result->NotImplemented();
      return;
    }
    DXGI_QUERY_VIDEO_MEMORY_INFO local = {};
    DXGI_QUERY_VIDEO_MEMORY_INFO non_local = {};
    if (!adapter_ ||
        FAILED(adapter_->QueryVideoMemoryInfo(
            0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &local)) ||
        FAILED(adapter_->QueryVideoMemoryInfo(
            0, DXGI_MEMORY_SEGMENT_GROUP_NON_LOCAL, &non_local))) {
      result->Success();
      return;
    }
    auto bytes = [](UINT64 value) {
      return flutter::EncodableValue(static_cast<int64_t>(value));
    };
    flutter::EncodableMap map;
    D3DKMT_SCHEDULINGPRIORITYCLASS priority;
    if (D3DKMTGetProcessSchedulingPriorityClass(::GetCurrentProcess(),
                                              &priority) == 0) {
      map[flutter::EncodableValue("priority")] =
          flutter::EncodableValue(static_cast<int32_t>(priority));
    }
    map[flutter::EncodableValue("gameInFront")] =
        flutter::EncodableValue(GameInFront() ? 1 : 0);
    map[flutter::EncodableValue("localUsage")] = bytes(local.CurrentUsage);
    map[flutter::EncodableValue("localBudget")] = bytes(local.Budget);
    map[flutter::EncodableValue("nonLocalUsage")] =
        bytes(non_local.CurrentUsage);
    map[flutter::EncodableValue("nonLocalBudget")] = bytes(non_local.Budget);
    result->Success(flutter::EncodableValue(std::move(map)));
  });
}
