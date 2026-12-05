import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:chopper/chopper.dart' as chopper;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';

/// UTF-8 bytes straight to JSON values, without a string in between: the
/// VM parses the bytes directly, which takes about half the time of decoding
/// them to a string and parsing that.
final Converter<List<int>, Object?> utf8JsonDecoder = utf8.decoder.fuse(json.decoder);

/// The generated converter, minus the extra decodes of every body.
///
/// The generated one asks `bodyString.isEmpty` to catch a 204, and
/// `bodyString` is not a field but a decode of the whole response - which the
/// JSON step then does again. The bytes answer the same question for free.
///
/// The JSON is parsed from the bytes rather than from the string chopper
/// has already made of them: JSON is UTF-8 whatever the headers say, and the
/// fused decoder is about twice as fast as parsing a string.
class FladderJsonConverter extends chopper.JsonConverter {
  const FladderJsonConverter();

  @override
  FutureOr<chopper.Response<ResultType>> convertResponse<ResultType, Item>(
    chopper.Response response,
  ) async {
    if (response.bodyBytes.isEmpty) {
      return chopper.Response(response.base, null, error: response.error);
    }

    // Asked for the bytes, to be decoded somewhere else: see [withRawBody].
    final capture = Zone.current[_rawBodyKey];
    if (capture is _RawBodyCapture && capture.bytes == null) {
      capture.bytes = response.bodyBytes;
      return chopper.Response(response.base, null, error: response.error);
    }

    if (ResultType == String) {
      return response.copyWith();
    }

    if (ResultType == DateTime) {
      return response.copyWith(
        body: DateTime.parse((response.body as String).replaceAll('"', '')) as ResultType,
      );
    }

    return response.copyWith<ResultType>(
      body: $jsonDecoder.decode<Item>(decodeJsonBody(response)) as ResultType,
    );
  }
}

/// The body of [response] as JSON values, or as its text when it is not JSON,
/// which is what the generated converter handed on.
///
/// A body that is not UTF-8 is read the way the http package reads it, by the
/// charset in its headers.
Object? decodeJsonBody(chopper.Response response) {
  final bytes = response.bodyBytes;
  if (bytes.isEmpty) return response.body;
  try {
    return utf8JsonDecoder.convert(bytes);
  } on FormatException {
    final text = response.body is String ? response.body as String : response.bodyString;
    try {
      return json.decode(text);
    } catch (e) {
      chopper.chopperLogger.warning(e);
      return text;
    }
  }
}

final Object _rawBodyKey = Object();

class _RawBodyCapture {
  Uint8List? bytes;
}

/// Runs [call] - one request through a client with [FladderJsonConverter] -
/// and hands back its successful body as bytes, undecoded. The response then
/// carries no body.
///
/// For the few loads too large to decode on the UI thread: the caller hands
/// the bytes to a background isolate and reads only what it needs. A failed
/// request is converted as usual and comes back with no bytes; so does a
/// client that never decodes, like the fake one.
Future<(chopper.Response<T>, Uint8List?)> withRawBody<T>(Future<chopper.Response<T>> Function() call) async {
  final capture = _RawBodyCapture();
  final response = await runZoned(call, zoneValues: {_rawBodyKey: capture});
  return (response, capture.bytes);
}
