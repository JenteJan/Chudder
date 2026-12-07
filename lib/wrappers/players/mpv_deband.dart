/// "Reduce banding": mpv's deband filter, and the pictures it is used on.
///
/// Tuned with chudder-lab/bench/deband (synthetic dark scenes encoded the
/// way a low-bitrate file is, played through the app's libmpv, vo=gpu on
/// d3d11 into an 8-bit output, GPU time from mpv's own timer queries):
///
/// - mpv's defaults (1 iteration, threshold 48, range 16, grain 32) leave
///   the rings of a dark gradient half there and lay visible noise over the
///   whole picture.
/// - Two iterations with a range of 20 take the rings out; grain 12 is
///   enough to keep the smoothed areas from looking flat and plastic, and is
///   far less noise than 32. Four iterations look no better and cost twice.
/// - Cost on an RTX 3070 at its idle clock: ~0.2-0.4 ms per 1080p frame,
///   ~1 ms per 4K frame - roughly as much again as everything else mpv draws
///   for the frame. That is why it stays the user's choice everywhere.
const mpvDebandOptions = {
  'deband-iterations': '2',
  'deband-threshold': '48',
  'deband-range': '20',
  'deband-grain': '12',
};

/// Whether mpv's pixel format [format] holds more than 8 bits a sample
/// (yuv420p10, p010, gbrp12, y410, ...).
bool isHighBitDepthFormat(String format) => RegExp(
  r'p(9|1[0-6])(le|be)?$|^p[0-4]1[0-6]$|^y[24]1[0-6]$|^x2(rgb|bgr)10|^gray(9|1[0-6])|48|64|f(16|32)',
).hasMatch(format);

/// Whether a picture is one debanding is for, from what mpv says about it:
/// its pixel format ([hwPixelFormat] under hardware decoding, which names the
/// frames' real layout) and its transfer function [gamma]. Null while mpv has
/// not said yet.
///
/// Only 8-bit SDR. A 10-bit source has four levels for every one an 8-bit one
/// has and is dithered on the way out; the bench's 10-bit dark scene had
/// nothing left to smooth but faint encoder blocks, and was given grain.
/// HDR would be debanded before tone mapping, where the grain is spread
/// over the bright end - not measured, so left alone. A hardware format that
/// does not name its layout ("mediacodec" alone) counts as 8-bit: the user
/// asked for debanding, and most of what plays is.
bool? debandsPicture({
  String? pixelFormat,
  String? hwPixelFormat,
  String? gamma,
}) {
  final format = (hwPixelFormat?.isNotEmpty ?? false)
      ? hwPixelFormat!
      : pixelFormat;
  if (format == null || format.isEmpty) return null;
  if (gamma == 'pq' || gamma == 'hlg') return false;
  return !isHighBitDepthFormat(format);
}
