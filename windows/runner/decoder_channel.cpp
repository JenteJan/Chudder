#include "decoder_channel.h"

#include <flutter/standard_method_codec.h>
#include <d3d11.h>
#include <wrl/client.h>

#include <sstream>
#include <thread>
#include <utility>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxguid.lib")

namespace {

// Posted to the window once the card has answered.
constexpr UINT kAnswered = WM_APP + 0x4443;

// DXVA_ModeAV1_VLD_Profile0, defined here as older SDKs lack it.
constexpr GUID kAv1Profile0 = {
    0xb8be4ccb, 0xcf53, 0x46ba, {0x8d, 0x59, 0xd6, 0xb8, 0xa6, 0xda, 0x5d, 0x2a}};

struct Size {
  UINT width;
  UINT height;
};

// Picture sizes asked about, largest first.
constexpr Size kSizes[] = {{7680, 4320}, {4096, 2160}, {3840, 2160}, {1920, 1080}};

struct Mode {
  const char* codec;
  GUID guid;
  DXGI_FORMAT format;
  // Jellyfin's (ffprobe's) names for the profiles this mode decodes.
  std::vector<const char*> profiles;
};

bool Decodes(ID3D11VideoDevice* video, const GUID& guid, DXGI_FORMAT format) {
  BOOL supported = FALSE;
  return SUCCEEDED(video->CheckVideoDecoderFormat(&guid, format, &supported)) &&
         supported;
}

bool DecodesSize(ID3D11VideoDevice* video, const GUID& guid,
                 DXGI_FORMAT format, Size size) {
  D3D11_VIDEO_DECODER_DESC desc = {};
  desc.Guid = guid;
  desc.SampleWidth = size.width;
  desc.SampleHeight = size.height;
  desc.OutputFormat = format;
  UINT count = 0;
  return SUCCEEDED(video->GetVideoDecoderConfigCount(&desc, &count)) &&
         count > 0;
}

// The JSON DecoderCapabilities.kt gives, from the card's D3D11 video decoder:
// no levels (0) and no frame rates (0) - D3D11 does not say.
std::optional<std::string> Query() {
  Microsoft::WRL::ComPtr<ID3D11Device> device;
  if (FAILED(::D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                                 D3D11_CREATE_DEVICE_VIDEO_SUPPORT, nullptr, 0,
                                 D3D11_SDK_VERSION, &device, nullptr,
                                 nullptr))) {
    return std::nullopt;
  }
  Microsoft::WRL::ComPtr<ID3D11VideoDevice> video;
  if (FAILED(device.As(&video))) {
    return std::nullopt;
  }

  const std::vector<Mode> modes = {
      {"h264", D3D11_DECODER_PROFILE_H264_VLD_NOFGT, DXGI_FORMAT_NV12,
       {"high", "main", "baseline", "constrained baseline"}},
      {"hevc", D3D11_DECODER_PROFILE_HEVC_VLD_MAIN, DXGI_FORMAT_NV12, {"main"}},
      {"hevc", D3D11_DECODER_PROFILE_HEVC_VLD_MAIN10, DXGI_FORMAT_P010,
       {"main 10"}},
      {"vp9", D3D11_DECODER_PROFILE_VP9_VLD_PROFILE0, DXGI_FORMAT_NV12,
       {"profile 0"}},
      {"vp9", D3D11_DECODER_PROFILE_VP9_VLD_10BIT_PROFILE2, DXGI_FORMAT_P010,
       {"profile 2"}},
      {"av1", kAv1Profile0, DXGI_FORMAT_NV12, {"main"}},
      {"av1", kAv1Profile0, DXGI_FORMAT_P010, {"main 10"}},
      {"vc1", D3D11_DECODER_PROFILE_VC1_D2010, DXGI_FORMAT_NV12, {}},
      {"vc1", D3D11_DECODER_PROFILE_VC1_VLD, DXGI_FORMAT_NV12, {}},
      {"mpeg2video", D3D11_DECODER_PROFILE_MPEG2and1_VLD, DXGI_FORMAT_NV12, {}},
      {"mpeg2video", D3D11_DECODER_PROFILE_MPEG2_VLD, DXGI_FORMAT_NV12, {}},
      {"vp8", D3D11_DECODER_PROFILE_VP8_VLD, DXGI_FORMAT_NV12, {}},
  };

  // Which decoder GUIDs the card has at all.
  std::vector<GUID> present;
  const UINT count = video->GetVideoDecoderProfileCount();
  for (UINT i = 0; i < count; i++) {
    GUID guid;
    if (SUCCEEDED(video->GetVideoDecoderProfile(i, &guid))) {
      present.push_back(guid);
    }
  }
  auto has = [&](const GUID& guid) {
    for (const auto& p : present) {
      if (IsEqualGUID(p, guid)) return true;
    }
    return false;
  };

  // Each mode as one decoder of its codec, in the order above.
  std::ostringstream video_json;
  video_json << "{";
  bool first_codec = true;
  std::string open_codec;
  for (const auto& mode : modes) {
    if (!has(mode.guid) || !Decodes(video.Get(), mode.guid, mode.format)) {
      continue;
    }
    if (open_codec != mode.codec) {
      if (!open_codec.empty()) video_json << "]";
      if (!first_codec) video_json << ",";
      first_codec = false;
      video_json << "\"" << mode.codec << "\":[";
      open_codec = mode.codec;
    } else {
      video_json << ",";
    }
    video_json << "{\"name\":\"d3d11va\",\"hardware\":true,\"profiles\":{";
    for (size_t p = 0; p < mode.profiles.size(); p++) {
      video_json << (p ? "," : "") << "\"" << mode.profiles[p] << "\":0";
    }
    video_json << "},\"hdr\":[],\"dolbyVision\":[],\"sizes\":[";
    bool first_size = true;
    for (const auto& size : kSizes) {
      if (!DecodesSize(video.Get(), mode.guid, mode.format, size)) continue;
      video_json << (first_size ? "" : ",") << "{\"width\":" << size.width
                 << ",\"height\":" << size.height << ",\"fps\":0}";
      first_size = false;
    }
    video_json << "]}";
  }
  if (!open_codec.empty()) video_json << "]";
  video_json << "}";

  std::ostringstream json;
  json << "{\"format\":1,\"video\":" << video_json.str()
       << ",\"displayHdr\":[]}";
  return json.str();
}

}  // namespace

DecoderChannel::DecoderChannel(flutter::FlutterEngine* engine, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine->messenger(), "uk.jentejan.chudder/decoders",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "capabilities") {
      result->NotImplemented();
      return;
    }
    {
      std::lock_guard<std::mutex> lock(answer_->mutex);
      if (answer_->done) {
        Reply(result);
        return;
      }
    }
    waiting_.push_back(std::move(result));
    if (asking_) return;
    asking_ = true;
    std::thread([answer = answer_, window = window_]() {
      std::optional<std::string> json = Query();
      {
        std::lock_guard<std::mutex> lock(answer->mutex);
        answer->json = std::move(json);
        answer->done = true;
      }
      ::PostMessage(window, kAnswered, 0, 0);
    }).detach();
  });
}

void DecoderChannel::Reply(Result& result) {
  // Called with the answer done; it no longer changes.
  if (answer_->json.has_value()) {
    result->Success(flutter::EncodableValue(*answer_->json));
  } else {
    result->Success();
  }
}

void DecoderChannel::OnWindowMessage(HWND window, UINT message) {
  if (message != kAnswered) return;
  {
    std::lock_guard<std::mutex> lock(answer_->mutex);
    if (!answer_->done) return;
  }
  for (auto& result : waiting_) {
    Reply(result);
  }
  waiting_.clear();
}
