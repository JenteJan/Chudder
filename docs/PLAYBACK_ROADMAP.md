# Playback roadmap

Keep the original video whenever the device can play it smoothly, with correct
colour, sound and subtitles. Respect the viewer's quality and data limits.
A transcode is preferable to broken colours, missing dialogue or constant stalls.

This is a feasibility review of Chudder's code and platform APIs. The tests
below still need to run on shipping builds and physical devices. The first
improvements and longer-term engineering projects can proceed in parallel.
Evidence of a user benefit determines what ships by default. A plausible
benefit and a testable idea are enough to start a prototype.

## First up

### 1. Explain what actually played

[Playback information](../lib/screens/video_player/components/video_playback_information.dart)
now shows Jellyfin's separate video and audio copy decisions when reported.
The first native diagnostics pass samples the hardware decoder, fallback
attempt, video output, transfer function, frame drops, buffered seconds and
reported display refresh rate while the panel is open. Missing fields are
omitted. Still to measure are actual presentation cadence and the confirmed
display mode. A PQ transfer function alone cannot confirm HDR output.

**Test** the same film with a constrained network, a slow decoder and an
incompatible audio track. The viewer should be able to distinguish all three
and see whether the video was re-encoded. Check that opening the panel does
not cause dropped frames. Use [mpv properties](https://mpv.io/manual/stable/)
only when supported by the bundled library.

### 2. Preserve video through playback failures

Build on [decoder detection](../lib/profiles/decoder_capabilities.dart),
[codec policy](../lib/profiles/hardware_codec_profiles.dart) and the existing
[Android fallback](../lib/wrappers/players/video_output_plan.dart). Use the
failure reason to select the cheapest compatible path.

| What failed | What to try | Proof of benefit |
|---|---|---|
| Hardware decoder | Another supported decoder or local software decode within measured limits | Recover at the same position without sustained frame loss |
| Container | Request a remux | Both streams copied |
| Audio | Decode locally to compatible PCM or downmix, then request audio-only conversion if necessary | Audible dialogue and original video |
| Subtitles | Render locally or use compatible external text where formatting survives | Selected track stays visible and in sync, including after seeking |

Keep burn-in available for unsupported image subtitles and complex styling.
Bound retries per source, retain track choices and avoid retrying network
errors as codec failures. Only cache repeatable device failures, invalidating
on player, driver or output changes. Verify stream copies in Jellyfin's logs
using its [playback modes](https://jellyfin.org/docs/general/post-install/transcoding/).

### 3. Replace browser guesses with playback checks

The [web profile](../lib/profiles/web_profile.dart) now checks SDR HEVC
and AV1 by container, stream properties and browser support at playback and
reload. Missing or inconclusive results retain the previous profile. Verify
the positive path on HEVC-capable hardware before expanding to HDR.

Text subtitles in the browser come as separate WebVTT files, read by the app
and timed by the browser, instead of forcing a transcode to draw them into
the picture. ASS and SSA show their text without styling. Blu-ray (PGS) and
DVD picture subtitles also come as separate files, drawn over the video by the
app's picture-subtitle renderer, so the film can still play directly. A
track the app cannot read is drawn by the server after all. DVB is still
drawn by the server. Styled ASS would need a WebAssembly libass loaded
only when such a track is picked.

**Test** H.264, HEVC, VP9 and AV1 in representative MP4, WebM and MKV files
on Safari, Chromium and Firefox. Count failed starts and unnecessary video
transcodes. Turn a text subtitle on, off and to another track, and seek with
it on. Do the same with a PGS and a DVD track, and check that each shows
once. Include a file that only needs a container change. Use that same file
to compare server remuxing with the browser prototype below.

### 4. Check high-bitrate playback before changing defaults

The [native profile](../lib/profiles/default_profile.dart) declares 120 Mbps.
The [service](../lib/providers/service_provider.dart) also sends a playback
request limit. Chudder already has separate home and remote limits, adaptive
quality, buffer controls and a low-memory mode.

Verify high-bitrate playback on a fast LAN and with a server-side limit.
Compare Original with explicit quality limits. Check the
stream mapping, frame drops and stalls with the negotiated plan.
Separately compare bounded read-ahead based on throughput and available
memory against today's defaults on unstable Wi-Fi. Require fewer stalls
without worse startup, seek latency, live delay or excessive memory use.

## Next ideas

Candidates from the latest review, best value for the work first in each
list. Each one still needs its test before it ships.

### Picture

| Idea | What a viewer gets | Test before it ships |
|---|---|---|
| Deinterlacing | DVDs, live TV and old series without comb lines, with smoother motion. Windows first, with a switch per film. | 1080i H.264, 576i and 480i MPEG-2, and a film wrongly marked as interlaced, with hardware decoding on and off. |
| Kinder scaling for poor files | "Best" scaling stops sharpening the blocks and noise in a poor file. | Good and poor files of the same scene, side by side. |
| Clean up a blocky picture | Fewer square blocks in skin, walls and dark areas, as a choice per film. | Moving scenes as well as stills. A good file must not lose detail by default. |
| Better downscaling | Less shimmer when a 4K film plays in a small window. | A slow pan at several window sizes, and the cost on a laptop. |
| "Colours look wrong" | A fix by hand for files with wrong or missing colour information, remembered per film. | Files with the wrong matrix and the wrong range. |
| Light film grain | Less of the plastic look on over-compressed films. Off by default. | Judged by eye on several films. |
| NVIDIA RTX Video | The graphics card's own upscaling, and SDR films in HDR. Off by default. | Compare real pictures: the option being accepted does not prove that it does anything. |

### HDR and formats

| Idea | What a viewer gets | Test before it ships |
|---|---|---|
| HDR on the Mac by default | HDR films in HDR without a hidden switch, then Dolby Vision Profile 5 in original quality. | Built-in, external HDR and SDR screens, second windows and picture-in-picture. |
| HDR on Android phones | HDR films in HDR on phones with an HDR screen. Start with the decoder drawing straight to the screen, as on TV. | Subtitles, the floating player, picture-in-picture and power use. |
| Missing decoders on Windows | VVC and some old formats play, or are converted straight away instead of failing first. | One sample per format. |
| DVD subtitles drawn by the app | The picture is not converted again just to add the subtitles. | Converted and original playback, seeking and changing tracks. |

### Smoothness, sound and platforms

| Idea | What a viewer gets | Test before it ships |
|---|---|---|
| Refresh rate matching on a PC | Smoother 24 fps films. This also needs the video in a window layer of its own. | Frame timing at 23.976, 24, 25, 50 and 59.94 fps, and the old mode coming back. |
| Newer player on Linux | A newer mpv in the Flatpak, and then the renderer Windows already uses. | Intel, AMD and NVIDIA. |
| Android checks | Dolby Vision Profile 7 and background sound keep working on new Android versions. | Profile 7 samples and sound with the screen off. |
| Atmos and TrueHD on the Mac | Passthrough that really reaches the receiver, or no setting for it. | A real receiver. |

## Platform work

Start with one reproducible failure per platform. Record codec, profile,
level, bit depth, chroma, resolution and frame rate. A hardware query alone
cannot establish smooth playback or correct HDR output. Keep working software
paths when support is unknown.

| Platform | Feasible next step | User benefit and acceptance test |
|---|---|---|
| Android phones and TV | Compare the existing video layer and texture paths against [Android's HDR surface guidance](https://developer.android.com/media/grow/hdr-playback). Check decoder and connected display together. | Verify HDR10 and HLG on compatible screens, SDR fallback elsewhere, and correct subtitles through fullscreen and picture-in-picture transitions. Measure power on phones. |
| Windows | Extend [existing HDR support](FEATURES.md#hdr-on-windows) with checks during monitor moves and OS HDR toggles using [Advanced Color](https://learn.microsoft.com/en-us/windows/win32/direct3darticles/high-dynamic-range). | Move playback between HDR and SDR displays without washed-out blacks, clipped highlights or a stale HDR indicator. |
| macOS and iOS | Add [VideoToolbox queries](https://developer.apple.com/documentation/videotoolbox/vtishardwaredecodesupported%28_%3A%29) and prototype [Metal EDR presentation](https://developer.apple.com/videos/play/wwdc2022/110565/) for decoded frames. | Compare HDR highlights and SDR UI brightness against native playback. Require correct seeks, subtitles and external display fallback before adopting a new surface. |
| Linux | Check the packaged [mpv hardware paths](https://mpv.io/manual/stable/) for VA-API, NVDEC and Vulkan Video on relevant drivers, including Flatpak device access. | Demonstrate lower CPU use or fewer drops on Intel, AMD and NVIDIA test systems where supported. Gate HDR separately on compositor and display support. [Wayland colour management](https://wayland.app/protocols/color-management-v1) is still experimental. |
| Chromecast and DLNA | The [Jellyfin receiver](CASTING_STATUS.md) negotiates independently. Use [Cast format checks](https://developers.google.com/cast/docs/media) only where receiver code is under our control. Extend [DLNA discovery](../lib/wrappers/players/dlna_discovery.dart) beyond its video check when sink details are reliable. | Compare a direct-play title and an incompatible title on each receiver. Require fewer failed starts or conversions and retain fallback for inaccurate reports. |

## Longer-term engineering projects

Chudder already [ships a custom Flutter engine for Windows HDR](FEATURES.md#hdr-on-windows).
The [Windows integration](../windows/runner/hdr_channel.cpp) checks for engine
support at runtime. Use that pattern for new rendering paths so experimental
builds can play the same file through both implementations.

When a test fails, locate the first stage that loses information or misses
its frame deadline. Try the same sample outside Flutter, then through the
embedded player and finally with the full UI. Record which layer needs work.
Keep an open question on the roadmap if the current API cannot answer it.

| Project | First prototype | What would make the effort worthwhile |
|---|---|---|
| HDR through the Flutter compositor | Pass a high-precision test ramp and a decoded HDR frame through a modified engine on Apple or Linux. Compare with a native video surface beneath Flutter controls. Trace colour space, precision and brightness through composition. | Preserve highlights and SDR control brightness while switching between fullscreen and the floating player. |
| Custom mpv and media_kit rendering | Build a standalone libplacebo reference player for a Dolby Vision Profile 5 clip. Compare it with the bundled renderer. If embedding loses metadata, extend the libmpv render interface or pass decoded frames and metadata directly to a native renderer. | Play the original stream locally with reference colours on HDR and SDR screens, including when the server cannot tone-map it. |
| Native playback for proprietary formats | Test the same Dolby Vision and HDR10+ titles in the platform player and Chudder on compatible Apple and Android devices. Where the platform succeeds, prototype a selectable native backend with shared seeks, tracks and resume state. | Retain dynamic HDR on devices that support it. Track actual display signalling separately from local conversion and document any licensing or device requirements. |
| GPU frame sharing | Prototype one decoder-to-display path using shared D3D11 textures, Metal-backed pixel buffers or Linux DMA-BUF imports. Extend the Flutter texture bridge if it forces a copy. Measure synchronization costs as well as copies. | Reduce power or frame drops during sustained UHD playback without losing overlays, subtitles or reliable seeking. |
| Browser playback engine | Demux MKV in a worker and feed supported tracks to [WebCodecs](https://developer.mozilla.org/en-US/docs/Web/API/WebCodecs_API). Compare local remuxing and a WebAssembly software decoder for a missing codec. Include audio sync, seeking and subtitle rendering. | Start an otherwise incompatible title without server conversion, at acceptable CPU, memory and battery cost. |
| Chudder Cast receiver | Prototype a [custom Web Receiver](https://developers.google.com/cast/docs/web_receiver) that probes the target, negotiates playback and draws text subtitles. Compare with the existing Jellyfin receiver on the same hardware. | Preserve original video for more titles while retaining remote controls, reconnection and progress reporting. |

For each project, keep a reproducible build recipe, sample description,
measurements and remaining blockers. Distinguish a missing integration from
a verified device, OS or licensing restriction. Record the affected versions
and what would justify revisiting the result. Estimate the cost of maintaining
patches across upstream releases before choosing a shipping implementation.

### First Windows renderer check

Run the [headless probe](../tool/probe_mpv.dart) against a trusted release build.

```powershell
dart tool/probe_mpv.dart build/windows/x64/runner/Release/libmpv-2.dll
```

Test the embedded renderer in an isolated D3D11 build. Compare its output
against standalone gpu-next on the same DLL, then check subtitles, seeking
and HDR to SDR transitions.
Windows now plays Dolby Vision Profile 5 HEVC as it is while mpv draws with
gpu-next. Keep the server conversion everywhere else until the colours are
verified there too.

## Hardware validation

| Experiment | Decision rule |
|---|---|
| Dolby Vision and HDR10+ | Check the shipped libmpv builds and render API before trialling gpu-next/libplacebo. Profile 5 plays directly on Windows with gpu-next; keep it excluded on other platforms until a reference clip renders correct colours there. Compare Profiles 7 and 8 against their compatible base layers where present. Verify native dynamic metadata separately on supported devices. [mpv's dynamic HDR10 output](https://mpv.io/manual/stable/) does not establish Dolby Vision or HDR10+ passthrough. |
| GPU frame sharing | Trace decoder, renderer and Flutter copies first. Prototype direct GPU presentation only where copies cost frame time or power. Compare 4K playback, overlays, resizing and recovery after sleep. |
| Frame pacing | Use [Android frame-rate matching](https://developer.android.com/media/optimize/performance/frame-rate) as the baseline. Trial supported desktop and Apple presentation controls at 23.976, 24, 25, 29.97, 50 and 59.94 fps. Require fewer repeated or dropped frames, stable audio sync and restoration of the previous mode. |
| Picture quality | Compare existing scaling, debanding and dithering with chroma scaling, anti-ringing, higher precision, colour management, scene-aware SDR tone mapping and deinterlacing. Use gradients, dark scenes, fine text and interlaced motion. Offer automatic or manual presets only where comparisons show a visible gain within the frame and power budget. |
| Audio route changes | Extend existing passthrough controls using [route capabilities](https://developer.android.com/training/tv/playback/audio-capabilities). Test TrueHD, E-AC-3, DTS-HD, multichannel PCM and FLAC across HDMI, speakers and Bluetooth. Verify channel mapping, sync and uninterrupted fallback. Claim Atmos or DTS:X only when confirmed by the receiver. |

## How to decide what ships

Run the same legally available samples on the current and proposed builds,
with the same server, network and output. Include a low-memory device, an
SDR display and an HDR display where relevant. Repeat cold starts, seeks and
sustained playback. Record startup time, stalls, dropped frames, memory,
power where measurable, and Jellyfin's video, audio and subtitle decisions.

Keep the existing path if gains cannot be
reproduced. Add regression tests for profile decisions and fallback loops
before enabling a new default.
