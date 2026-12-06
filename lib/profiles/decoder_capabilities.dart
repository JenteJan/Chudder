import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

/// One picture size a decoder keeps up with, and the frame rate it keeps up
/// at there (0 where it cannot say).
@immutable
class DecodeSize {
  const DecodeSize(this.width, this.height, [this.fps = 0]);

  final int width;
  final int height;
  final int fps;

  factory DecodeSize.fromJson(Map<String, dynamic> json) => DecodeSize(
    (json['width'] as num?)?.toInt() ?? 0,
    (json['height'] as num?)?.toInt() ?? 0,
    (json['fps'] as num?)?.toInt() ?? 0,
  );

  @override
  bool operator ==(Object other) =>
      other is DecodeSize && other.width == width && other.height == height && other.fps == fps;

  @override
  int get hashCode => Object.hash(width, height, fps);

  @override
  String toString() => '${width}x$height@$fps';
}

/// One decoder of one codec, as the device describes it.
@immutable
class VideoDecoder {
  const VideoDecoder({
    this.name = '',
    this.hardware = true,
    this.profiles = const {},
    this.hdr = const {},
    this.dolbyVision = const {},
    this.sizes = const [],
  });

  final String name;

  /// Decodes on the device's video hardware, not on its processor.
  final bool hardware;

  /// Each profile it decodes, by Jellyfin's (ffprobe's) lower-case name, with
  /// the highest level it decodes it at in ffprobe's numbers; 0 for no level
  /// known. AV1's "main 10" and VP9's "profile 2" stand for 10-bit decoding.
  final Map<String, int> profiles;

  /// HDR formats the decoder names itself: hdr10, hdr10plus.
  final Set<String> hdr;

  /// Dolby Vision profile numbers (only for the dolbyvision "codec").
  final Set<int> dolbyVision;

  /// Largest first.
  final List<DecodeSize> sizes;

  factory VideoDecoder.fromJson(Map<String, dynamic> json) => VideoDecoder(
    name: json['name'] as String? ?? '',
    hardware: json['hardware'] as bool? ?? true,
    profiles: {
      for (final MapEntry(:key, :value) in ((json['profiles'] as Map?) ?? const {}).entries)
        key.toString().toLowerCase(): (value as num?)?.toInt() ?? 0,
    },
    hdr: {for (final type in (json['hdr'] as List?) ?? const []) type.toString()},
    dolbyVision: {for (final profile in (json['dolbyVision'] as List?) ?? const []) (profile as num).toInt()},
    sizes: [
      for (final size in (json['sizes'] as List?) ?? const [])
        DecodeSize.fromJson((size as Map).cast<String, dynamic>()),
    ],
  );
}

/// What a codec's decoders take together - the best of each - once the
/// decoders that may not be used are left out.
@immutable
class CodecSupport {
  const CodecSupport({
    this.profiles = const {},
    this.hdr = const {},
    this.dolbyVision = const {},
    this.sizes = const [],
  });

  final Map<String, int> profiles;
  final Set<String> hdr;
  final Set<int> dolbyVision;

  /// Largest first, each with the best frame rate any decoder has there.
  final List<DecodeSize> sizes;

  factory CodecSupport.merge(Iterable<VideoDecoder> decoders) {
    final profiles = <String, int>{};
    final hdr = <String>{};
    final dolbyVision = <int>{};
    final sizes = <(int, int), int>{};
    for (final decoder in decoders) {
      decoder.profiles.forEach((name, level) => profiles[name] = math.max(profiles[name] ?? 0, level));
      hdr.addAll(decoder.hdr);
      dolbyVision.addAll(decoder.dolbyVision);
      for (final size in decoder.sizes) {
        final key = (size.width, size.height);
        sizes[key] = math.max(sizes[key] ?? 0, size.fps);
      }
    }
    final ordered = [for (final MapEntry(:key, :value) in sizes.entries) DecodeSize(key.$1, key.$2, value)]
      ..sort((a, b) => (b.width * b.height).compareTo(a.width * a.height));
    return CodecSupport(profiles: profiles, hdr: hdr, dolbyVision: dolbyVision, sizes: ordered);
  }

  bool has(String profile) => profiles.containsKey(profile);

  /// The widest and the tallest picture decoded; null when the decoders did
  /// not say.
  int? get maxWidth => sizes.isEmpty ? null : sizes.map((size) => size.width).reduce(math.max);
  int? get maxHeight => sizes.isEmpty ? null : sizes.map((size) => size.height).reduce(math.max);

  /// Whether a [width]x[height] picture decodes.
  bool decodes(int width, int height) {
    final w = maxWidth, h = maxHeight;
    if (w == null || h == null) return true;
    return width <= w && height <= h;
  }
}

/// What this device's video decoders take, as its platform reports them
/// (DecoderCapabilities.kt on Android, decoder_channel.cpp on Windows).
@immutable
class DecoderCapabilities {
  const DecoderCapabilities({this.video = const {}, this.displayHdr = const {}});

  /// Each codec's decoders, by Jellyfin's name for the codec; Dolby Vision's
  /// own decoders under `dolbyvision`.
  final Map<String, List<VideoDecoder>> video;

  /// HDR formats the screen takes: hdr10, hdr10plus, hlg, dolbyVision.
  final Set<String> displayHdr;

  factory DecoderCapabilities.fromJson(Map<String, dynamic> json) => DecoderCapabilities(
    video: {
      for (final MapEntry(:key, :value) in ((json['video'] as Map?) ?? const {}).entries)
        key.toString(): [
          for (final decoder in value as List) VideoDecoder.fromJson((decoder as Map).cast<String, dynamic>()),
        ],
    },
    displayHdr: {for (final type in (json['displayHdr'] as List?) ?? const []) type.toString()},
  );

  /// [codec]'s decoders together: hardware ones only, unless [software].
  /// Null when there is none.
  CodecSupport? support(String codec, {required bool software}) {
    final decoders = (video[codec] ?? const []).where((decoder) => software || decoder.hardware).toList();
    if (decoders.isEmpty) return null;
    return CodecSupport.merge(decoders);
  }

  static const _channel = MethodChannel('uk.jentejan.chudder/decoders');
  static final _log = Logger('DecoderCapabilities');
  static Future<DecoderCapabilities?>? _loading;
  static DecoderCapabilities? _current;

  /// The answer once [load] has it.
  static DecoderCapabilities? get current => _current;

  /// Where the platform can be asked: Android and Windows. Elsewhere the
  /// profile stays as permissive as it was.
  static bool get queryable =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.windows);

  /// Asks the platform once per run; the platform keeps the answer per app
  /// version, so after the first run this is a read. Started as the app
  /// starts, so the first film's profile is ready by the time it is asked
  /// for. Null where nothing could be learnt.
  static Future<DecoderCapabilities?> load() => _loading ??= _query();

  static Future<DecoderCapabilities?> _query() async {
    if (!queryable) return null;
    try {
      final reply = await _channel.invokeMethod<String>('capabilities');
      if (reply == null) return null;
      final capabilities = DecoderCapabilities.fromJson(jsonDecode(reply) as Map<String, dynamic>);
      _current = capabilities;
      _log.info(
        'video decoders: ${capabilities.video.entries.map((entry) => '${entry.key} x${entry.value.length}').join(', ')}'
        '; screen HDR: ${capabilities.displayHdr.join(', ')}',
      );
      return capabilities;
    } catch (error) {
      // Asked again with the next film rather than never.
      _loading = null;
      if (error is! MissingPluginException) _log.warning('could not ask for the video decoders: $error');
      return null;
    }
  }

  /// For tests: forget what was asked.
  @visibleForTesting
  static void reset({DecoderCapabilities? to}) {
    _current = to;
    _loading = to == null ? null : Future.value(to);
  }
}

/// [DecoderCapabilities.load], for the profile to follow once it is in.
final decoderCapabilitiesProvider = FutureProvider<DecoderCapabilities?>((ref) => DecoderCapabilities.load());
