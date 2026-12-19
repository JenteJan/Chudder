import 'package:chopper/chopper.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/media_source_choice.dart';
import 'package:chudder/util/bitrate_helper.dart';

/// Keep Jellyfin's normal transcode budget. A zero device ceiling can reduce
/// the HLS video target to 64 kbps even when the file is several Mbps.
Future<Response<PlaybackInfoResponse>> negotiatePlayback({
  required PlaybackInfoDto body,
  required Bitrate? quality,
  required Future<Response<PlaybackInfoResponse>> Function(PlaybackInfoDto) request,
}) async {
  final first = await request(body);
  final profile = body.deviceProfile;
  final ceiling = profile?.maxStreamingBitrate;
  if (quality != Bitrate.original ||
      body.maxStreamingBitrate != null ||
      body.enableDirectPlay != true ||
      profile == null ||
      ceiling == null ||
      ceiling <= 0 ||
      !first.isSuccessful) {
    return first;
  }

  final source = first.body?.mediaSources.sourceFor(body.mediaSourceId);
  final id = source?.id;
  final rate = source?.bitrate;
  if (source == null ||
      id == null ||
      id.isEmpty ||
      (body.mediaSourceId?.isNotEmpty == true && body.mediaSourceId != id) ||
      source.supportsDirectPlay == true ||
      source.supportsDirectStream == true ||
      rate == null ||
      rate <= ceiling ||
      rate > 0x7fffffff) {
    return first;
  }

  // Only retry a bitrate-only rejection. Never use a replacement HLS plan
  // or switch versions if the server still needs to convert the film.
  try {
    final params = Uri.tryParse(source.transcodingUrl ?? '')?.queryParametersAll;
    final reasons = params?.entries.where((e) => e.key.toLowerCase() == 'transcodereasons').expand((e) => e.value);
    if (reasons?.singleOrNull != 'ContainerBitrateExceedsLimit') return first;
    final retry = await request(
      body.copyWith(
        mediaSourceId: id,
        deviceProfile: profile.copyWith(maxStreamingBitrate: rate),
      ),
    ).timeout(const Duration(seconds: 3));
    final candidate = retry.body?.mediaSources.sourceFor(body.mediaSourceId);
    if (retry.isSuccessful && candidate?.id == id && candidate?.supportsDirectPlay == true) return retry;
  } on Exception {
    // The first response already contains a usable fallback.
  }
  return first;
}
