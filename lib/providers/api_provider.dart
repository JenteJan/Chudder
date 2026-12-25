import 'dart:convert';
import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart' show Logger;
import 'package:punycoder/punycoder.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/while_away.dart';
import 'package:chudder/util/local_network_permission.dart';
import 'package:chudder/util/optional_resource.dart';
import 'package:chudder/util/recyclable_http_client.dart';
part 'api_provider.g.dart';

final serverUrlProvider = StateProvider<String?>((ref) {
  final localUrlAvailable = ref.watch(localConnectionAvailableProvider);
  final userCredentials = ref.watch(userProvider.select((value) => value?.credentials));
  final tempUrl = ref.watch(authProvider.select((value) => value.serverLoginModel?.tempCredentials.url));
  String? newUrl;

  if (localUrlAvailable && userCredentials?.localUrl?.isNotEmpty == true) {
    newUrl = userCredentials?.localUrl;
  } else if (userCredentials?.url.isNotEmpty == true) {
    newUrl = userCredentials?.url;
  } else if (tempUrl?.isNotEmpty == true) {
    newUrl = tempUrl;
  } else {
    newUrl = null;
  }

  return normalizeUrl(newUrl ?? "");
});

// Kept alive: a service that is read and held, not watched. Riverpod 3
// will not let a disposed provider's ref make the next request.
@Riverpod(keepAlive: true)
class JellyApi extends _$JellyApi {
  @override
  JellyService build() => JellyService(
        ref,
        JellyfinOpenApi.create(
          httpClient: recyclableHttpClient,
          converter: const FladderJsonConverter(),
          // Debug only. The logger reads the whole body back into a string
          // for every response even at this level, and then throws it away;
          // on a library page that is megabytes of decoding per request, on
          // the UI thread, for nothing anyone could see in a release build.
          interceptors: [
            JellyRequest(ref),
            JellyResponse(ref),
            if (kDebugMode) HttpLoggingInterceptor(level: Level.basic),
          ],
        ),
      );
}

JellyfinOpenApi createJellyfinApiForAccount(Ref ref, String baseUrl, Map<String, String> headers) {
  return JellyfinOpenApi.create(
    httpClient: recyclableHttpClient,
    converter: const FladderJsonConverter(),
    interceptors: [
      _TempJellyRequest(baseUrl: baseUrl, headers: headers),
      JellyResponse(ref),
      if (kDebugMode) HttpLoggingInterceptor(level: Level.basic),
    ],
  );
}

class _TempJellyRequest implements Interceptor {
  _TempJellyRequest({required this.baseUrl, required this.headers});

  final String baseUrl;
  final Map<String, String> headers;

  @override
  FutureOr<Response<BodyType>> intercept<BodyType>(Chain<BodyType> chain) async {
    if (baseUrl.isEmpty) throw const HttpException('No server URL provided for temp request');

    final request = applyHeaders(chain.request.copyWith(baseUri: Uri.parse(baseUrl)), headers);
    return chain.proceed(request);
  }
}

final int _maxRetries = 3;

/// A failure of the connection rather than of the request: the server was
/// not reached, or the line dropped on the way.
///
/// The http package hands socket failures over as a [http.ClientException]
/// ("Connection closed before full header was received", a reset, a refused
/// connection) - not an [IOException] - so for a long time none of them were
/// retried here, nor counted as a sign of being offline. One such drop as the
/// app started left Home empty until it was restarted.
bool _isConnectionError(Object e) {
  return e is IOException || e is TimeoutException || e is http.ClientException;
}

/// Whether sending [request] twice does no harm, so a dropped connection
/// can be tried again. A POST that dropped may have reached the server.
bool _isIdempotent(Request request) {
  final method = request.method.toUpperCase();
  return method == 'GET' || method == 'HEAD' || method == 'OPTIONS';
}

class JellyRequest implements Interceptor {
  JellyRequest(this.ref);

  final Ref ref;

  @override
  FutureOr<Response<BodyType>> intercept<BodyType>(Chain<BodyType> chain) async {
    final connectivityNotifier = ref.read(connectivityStatusProvider.notifier);
    final serverUrl = ref.read(serverUrlProvider);

    if (serverUrl == null || serverUrl.isEmpty) {
      throw const HttpException('No server URL provided');
    }

    // Use current logged in user otherwise use the authProvider
    final loginModel = ref.read(userProvider)?.credentials ?? ref.read(authProvider).serverLoginModel?.tempCredentials;
    if (loginModel == null) {
      throw UnimplementedError();
    }

    final headers = loginModel.header(ref);

    // Android 17 drops every LAN socket until the permission is granted, so a
    // server at home answers nothing at all — ask before the first request
    // instead of letting the whole library fail as a connection error. A
    // refusal is final for this address, so say why rather than retrying into
    // three timeouts.
    if (!await LocalNetworkPermission.ensureForUrl(serverUrl)) {
      connectivityNotifier.reportConnectionFailure();
      throw const HttpException(
        'Chudder needs local network access to reach a server on this network. '
        'Grant it under Settings → Apps → Chudder → Permissions.',
      );
    }

    for (var attempt = 0; attempt <= _maxRetries; attempt++) {
      try {
        final response = await chain.proceed(
          applyHeaders(
            chain.request.copyWith(baseUri: Uri.parse(serverUrl)),
            headers,
          ),
        );

        // Responses do NOT feed the connectivity state. A proxy 502 for a
        // dead backend, an AdGuard block page on mobile DNS, a captive
        // portal - all of them "answer", and every heuristic that tried to
        // tell them apart from Jellyfin here got fooled (seen live: an
        // offline phone flipped back online 116ms after a probe failed,
        // because a DNS block page returned HTTP). Only the strict probe
        // (200 + PublicSystemInfo payload) moves the state.
        ref.read(ownChangesProvider).sent(chain.request.method, chain.request.url);
        return response;
      } catch (e) {
        final isConnectionError = _isConnectionError(e);
        // A ClientException may come after the request was sent; only what
        // can be sent twice is.
        // One that waited out its limit has been sent twice already.
        final retryable =
            isConnectionError &&
            e is! TimeoutException &&
            (e is! http.ClientException || _isIdempotent(chain.request));
        if (!retryable || attempt == _maxRetries) {
          // Only a connection failure is evidence of being offline. Anything
          // else - a parse error, a server error - says nothing about the
          // network, and claiming offline for those left the app stuck there.
          //
          // Evidence for the probe to weigh, not a verdict: after a network
          // change or a resume the first requests can die on a socket from
          // the old network while the server is fine, and taking the app
          // offline straight from here skipped every bit of the probe's
          // patience.
          if (isConnectionError) {
            connectivityNotifier.reportConnectionFailure();
          }
          rethrow;
        }

        final delay = Duration(milliseconds: 200 * (attempt + 1));
        log('Connection failed (attempt ${attempt + 1}/$_maxRetries), retrying in ${delay.inMilliseconds}ms: $e');
        await Future.delayed(delay);
      }
    }
    throw StateError('Unexpected state in JellyRequest.intercept');
  }
}

/// Whether [url] already carries an http or https scheme.
/// Uses toLowerCase() because users may type mixed-case schemes (e.g. Https://, HTTP://).
bool hasHttpScheme(String url) {
  final lower = url.toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}

String normalizeUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';

  final withScheme = hasHttpScheme(trimmed) ? trimmed : 'http://$trimmed';
  final parsed = Uri.parse(withScheme);

  // Only punycode non-ASCII hostnames. IP addresses are always ASCII, so no special handling needed.
  final host = parsed.host;
  final hasNonAscii = host.runes.any((c) => c > 0x7F);

  if (!hasNonAscii) return parsed.toString();

  try {
    final encodedHost = const PunycodeCodec().encode(host);
    return parsed.replace(host: encodedHost).toString();
  } catch (_) {
    return parsed.toString();
  }
}

Future<String?> _probeUrl(String baseUrl, String endpoint) async {
  try {
    await LocalNetworkPermission.ensureForUrl(baseUrl);
    await http.head(Uri.parse('$baseUrl$endpoint')).timeout(const Duration(seconds: 5));
    // Any HTTP response (including 4xx/5xx) means the server is reachable at this URL.
    // This only acts as scheme detection, not as health check.
    return baseUrl;
  } catch (e) {
    log('Probe failed for $baseUrl$endpoint: $e');
  }
  return null;
}

/// Probes a Seerr server URL by hitting /api/v1/status.
Future<String?> probeSeerrUrl(String baseUrl) => _probeUrl(baseUrl, '/api/v1/status');

/// Probes a Jellyfin server URL by hitting /System/Info/Public.
Future<String?> probeJellyfinUrl(String baseUrl) => _probeUrl(baseUrl, '/System/Info/Public');

/// Whether JELLYFIN itself answers at [baseUrl] — not merely something at
/// that address. [probeJellyfinUrl] treats any HTTP response as success
/// (it's scheme detection), which meant a reverse proxy's 502 while the
/// server was down read as "online". Offline detection needs the real thing:
/// a 200 from the anonymous /System/Info/Public endpoint.
Future<bool> probeJellyfinReachable(String baseUrl) => reachabilityProbe(baseUrl);

/// The one reachability probe the app runs, on its own long-lived connection.
final reachabilityProbe = ReachabilityProbe();

/// Asks the server whether it is there, over a connection it keeps.
///
/// Each probe used to be a fresh `http.get`: a name lookup, a TCP and a TLS
/// handshake every half minute, all inside a 5 s timeout. On a lossy wifi
/// with a DNS server that drops an answer now and then (3 s before the
/// resolver asks again) that came past the timeout often enough to put the
/// app offline for a few seconds at a time. A kept connection asks one
/// question and waits one round trip: no lookup, no handshake.
///
/// Its own pool rather than the API's, so a poster burst holding every API
/// connection never makes the probe open one, and a stuck probe can be cut
/// off without touching anyone else's requests.
class ReachabilityProbe {
  ReachabilityProbe({RecyclableHttpClient? client, DateTime Function()? now})
      : client = client ?? RecyclableHttpClient(),
        _now = now ?? DateTime.now;

  final RecyclableHttpClient client;
  final DateTime Function() _now;

  /// The time a question on a kept connection gets: one round trip and the
  /// server's answer, with room to spare on a lossy wifi.
  static const warmTimeout = Duration(seconds: 5);

  /// The time a probe that has to connect first gets: a name lookup whose
  /// first answer was dropped (the resolver asks again after ~3 s), a slow
  /// connect and the TLS handshake. No more than that: two such probes and
  /// the pause between them (6 + 1 + 6 s) are how long a dead server takes
  /// to be admitted after a resume, which was 13 s before and is not to get
  /// slower.
  static const coldTimeout = Duration(seconds: 6);

  /// Before the server has answered at all: the launch probe, whose failure
  /// alone takes the app offline, as fast as it always did.
  static const firstTimeout = Duration(seconds: 5);

  bool _everAnswered = false;

  /// How long after an answer the connection is still taken to be there. The
  /// pool keeps an idle one for a minute (pooledConnectionIdleTimeout); a
  /// little less, so a connection about to be closed is not counted on.
  static const _warmFor = Duration(seconds: 50);

  String? _warmBase;
  DateTime? _warmAt;

  /// Whether the next probe of [baseUrl] most likely rides on a kept
  /// connection.
  bool isWarm(String baseUrl) {
    final at = _warmAt;
    return at != null && _warmBase == baseUrl && _now().difference(at) < _warmFor;
  }

  /// Bumped by [reset]: a probe that started on a pool since thrown away
  /// proves nothing about the connection the next one will get.
  int _generation = 0;

  Future<bool> call(String baseUrl) async {
    final timer = Stopwatch()..start();
    final generation = _generation;
    final timeout = isWarm(baseUrl) ? warmTimeout : (_everAnswered ? coldTimeout : firstTimeout);
    try {
      await LocalNetworkPermission.ensureForUrl(baseUrl);
      final response = await client.get(Uri.parse('$baseUrl/System/Info/Public')).timeout(timeout);
      if (response.statusCode != 200) {
        _cold();
        Logger('Connectivity').info('Probe answered ${response.statusCode} after ${timer.elapsedMilliseconds}ms');
        return false;
      }
      // A captive portal or DNS block page happily returns 200 HTML for any
      // URL. Only Jellyfin's actual PublicSystemInfo counts.
      final body = jsonDecode(response.body);
      final jellyfin = body is Map && (body.containsKey('Id') || body.containsKey('Version'));
      if (jellyfin) {
        _everAnswered = true;
        if (generation == _generation) {
          _warmBase = baseUrl;
          _warmAt = _now();
        }
      } else {
        _cold();
      }
      return jellyfin;
    } catch (e) {
      log('Reachability probe failed for $baseUrl: $e');
      // Why, in the diagnostics file: a probe that timed out on a slow name
      // lookup or a lossy wifi reads the same as a server that is gone.
      Logger('Connectivity').info('Probe failed after ${timer.elapsedMilliseconds}ms: ${probeFailureReason(e)}');
      // The connection it was on may be the one that is dead - a NAT that
      // forgot it, a network that went away - so the next probe starts over,
      // and a request still hanging on it is cut off rather than left behind.
      // Unless the pool was already replaced while this one was out.
      if (generation == _generation) reset();
      return false;
    }
  }

  void _cold() {
    _warmAt = null;
    _warmBase = null;
  }

  /// Drops the kept connection, so the next probe connects (and looks the
  /// name up) again. With [abortInFlight] off a probe under way may finish.
  void reset({bool abortInFlight = true}) {
    _generation++;
    _cold();
    client.recycle(abortInFlight: abortInFlight);
  }
}

/// What made a reachability probe fail, in a few words and without the
/// address it was for.
String probeFailureReason(Object error) => switch (error) {
      TimeoutException() => 'timed out',
      HandshakeException() => 'TLS handshake failed',
      SocketException(:final osError) when osError != null => 'socket error ${osError.errorCode}',
      SocketException() => 'socket error',
      http.ClientException() => 'connection closed',
      FormatException() => 'not a Jellyfin answer',
      _ => '${error.runtimeType}',
    };

/// Result of [probeAndNormalizeUrl]: the resolved URL, whether a probe
/// succeeded, and whether the server only answered over plain http at an
/// internet address, which is not used without the user typing `http://`.
typedef ProbeResult = ({String url, bool probed, bool httpOnly});

/// Whether [url] (with or without scheme) points at this network: a private
/// or link-local IP, a Tailscale/CGNAT address, a `.local`-style name, or a
/// name that resolves to a private address. Plain http there stays on
/// networks the user controls; anywhere else it crosses the internet in
/// the clear.
Future<bool> isHomeNetworkUrl(String url) async {
  final host = (Uri.tryParse(hasHttpScheme(url) ? url : 'http://$url')?.host ?? '').toLowerCase();
  final parts = host.split('.').map(int.tryParse).toList();
  if (parts.length == 4 && parts.every((part) => part != null)) {
    final [a, b, _, _] = parts.cast<int>();
    // 100.64.0.0/10: Tailscale and carrier-grade NAT, a private overlay.
    if (a == 100 && b >= 64 && b <= 127) return true;
    if (a == 10 || a == 127 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168) || (a == 169 && b == 254)) {
      return true;
    }
  }
  if (kIsWeb) {
    // A browser can't look names up, so only what the address itself shows:
    // a self-hosted web client on the LAN is pointed at `192.168.1.10:8096`
    // or `nas.local`, and refusing http there would lock it out.
    if (host == 'localhost') return true;
    // IPv6 literals (Uri drops the brackets): loopback, unique local, link-local.
    if (host.contains(':') && (host == '::1' || host.startsWith(RegExp('f[cd]')) || host.startsWith('fe80'))) return true;
    return const ['.local', '.lan', '.home', '.home.arpa', '.internal'].any(host.endsWith);
  }
  return LocalNetworkPermission.isLocalUrl(url);
}

/// Tries https and http in parallel using [probeFn] if no scheme is provided.
/// Always returns a usable URL (falls back to https when both probes fail).
/// If a scheme is already present, returns the normalized URL without probing.
///
/// Without a typed scheme, http is only chosen for an address on the home
/// network. For an internet address it would have been a silent downgrade:
/// anyone able to block port 443 on the way could make the app send the
/// password and token unencrypted. Such a server is reported as `httpOnly`
/// instead, and the user can still type `http://` deliberately.
Future<ProbeResult> probeAndNormalizeUrl(
  String url,
  Future<String?> Function(String) probeFn, {
  Future<bool> Function(String url) isHomeNetwork = isHomeNetworkUrl,
}) async {
  if (!hasHttpScheme(url)) {
    final httpsUrl = normalizeUrl('https://$url');
    final httpUrl = normalizeUrl('http://$url');
    final httpFuture = probeFn(httpUrl);
    final httpsResult = await probeFn(httpsUrl);
    if (httpsResult != null) return (url: httpsResult, probed: true, httpOnly: false);
    final httpResult = await httpFuture;
    if (httpResult == null) return (url: httpsUrl, probed: false, httpOnly: false);
    // The web build can only reach what its page's origin allows anyway, and
    // a self-hosted http page needs its http server.
    if (kIsWeb || await isHomeNetwork(httpUrl)) return (url: httpResult, probed: true, httpOnly: false);
    return (url: httpsUrl, probed: false, httpOnly: true);
  }
  return (url: normalizeUrl(url), probed: true, httpOnly: false);
}

/// A server's base address, parsed once, building the URLs under it.
///
/// Every image of every item builds its URL here, so a page of posters is
/// thousands of URLs on the same base. Going through [Uri] for each - parse
/// the base, encode every segment and parameter, render it all - was most of
/// what turning a page of items into models cost.
///
/// Here the base is rendered by [Uri] once, and a URL is that prefix with the
/// segments and parameters appended as they are - but only when every one of
/// them is made of characters [Uri] leaves alone (letters, digits, `-._~`),
/// which ids, tags, sizes and tokens are. Anything else is built by [Uri] as
/// before, so the two ways cannot give different URLs.
class ServerUrlBuilder {
  ServerUrlBuilder._(this.base, this._prefix);

  /// The parsed base: scheme and host always set.
  final Uri base;

  /// [base] as [Uri] renders it without query or fragment, or null when its
  /// own path has a dot segment, which [Uri] would resolve against what
  /// follows it.
  final String? _prefix;

  static String? _lastUrl;
  static ServerUrlBuilder? _last;

  /// The builder for [url], or null when it is not an absolute address. The
  /// last one is kept: there is one server at a time.
  static ServerUrlBuilder? forBase(String? url) {
    if (url == null) return null;
    if (url == _lastUrl) return _last;
    final builder = _parse(url);
    _lastUrl = url;
    _last = builder;
    return builder;
  }

  static ServerUrlBuilder? _parse(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.scheme.isEmpty || parsed.host.isEmpty) return null;
    final segments = _nonEmpty(parsed.pathSegments);
    final prefix = segments.any(_isDotSegment) ? null : _viaUri(parsed, segments, null).toString();
    return ServerUrlBuilder._(parsed, prefix);
  }

  /// The URL of [pathSegments] under the base, with [queryParameters] - those
  /// with a value - in their order. Empty segments are left out.
  String url(List<String> pathSegments, [Map<String, String?>? queryParameters]) {
    final prefix = _prefix;
    if (prefix != null) {
      final out = StringBuffer(prefix);
      if (_appendPlain(out, pathSegments, queryParameters)) return out.toString();
    }
    return uri(pathSegments, queryParameters).toString();
  }

  /// The same as [url], as a [Uri].
  Uri uri(List<String> pathSegments, [Map<String, String?>? queryParameters, Uri? relative]) =>
      _viaUri(base, [..._nonEmpty(base.pathSegments), ..._nonEmpty(pathSegments)], queryParameters, relative);

  static bool _appendPlain(StringBuffer out, List<String> pathSegments, Map<String, String?>? queryParameters) {
    for (final segment in pathSegments) {
      if (segment.isEmpty) continue;
      if (!_isPlain(segment) || _isDotSegment(segment)) return false;
      out
        ..write('/')
        ..write(segment);
    }
    if (queryParameters == null) return true;
    var first = true;
    for (final entry in queryParameters.entries) {
      final value = entry.value;
      if (value == null) continue;
      if (entry.key.isEmpty || !_isPlain(entry.key) || !_isPlain(value)) return false;
      out
        ..write(first ? '?' : '&')
        ..write(entry.key);
      // [Uri] writes an empty value as the bare name: `?tag`, not `?tag=`.
      if (value.isNotEmpty) {
        out
          ..write('=')
          ..write(value);
      }
      first = false;
    }
    return true;
  }

  static Uri _viaUri(Uri base, List<String> segments, Map<String, String?>? queryParameters, [Uri? relative]) {
    final mergedQuery = <String, String>{...?(relative?.queryParameters)};
    if (queryParameters != null) {
      for (final entry in queryParameters.entries) {
        final value = entry.value;
        if (value == null) continue;
        mergedQuery[entry.key] = value;
      }
    }
    return Uri(
      scheme: base.scheme,
      userInfo: base.userInfo,
      host: base.host,
      port: base.hasPort ? base.port : null,
      pathSegments: segments,
      queryParameters: mergedQuery.isNotEmpty ? mergedQuery : null,
      fragment: relative?.hasFragment == true ? relative!.fragment : null,
    );
  }

  static List<String> _nonEmpty(List<String> segments) =>
      segments.where((s) => s.isNotEmpty).toList(growable: false);

  static bool _isDotSegment(String segment) => segment == '.' || segment == '..';

  /// Only characters [Uri] writes out unencoded, in a path segment and in a
  /// query alike: ASCII letters and digits, `-`, `.`, `_` and `~`.
  static bool _isPlain(String text) {
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if ((c >= 0x61 && c <= 0x7A) || // a-z
          (c >= 0x41 && c <= 0x5A) || // A-Z
          (c >= 0x30 && c <= 0x39) || // 0-9
          c == 0x2D || // -
          c == 0x2E || // .
          c == 0x5F || // _
          c == 0x7E) {
        // ~
        continue;
      }
      return false;
    }
    return true;
  }
}

Uri? tryParseServerBaseUri(String? url) => ServerUrlBuilder.forBase(url)?.base;

Uri? serverBaseUri(Ref ref) => tryParseServerBaseUri(ref.read(serverUrlProvider));

Uri? buildServerUriFromBase(
  String baseUrl, {
  List<String> pathSegments = const [],
  String? relativeUrl,
  Map<String, String?>? queryParameters,
}) {
  final builder = ServerUrlBuilder.forBase(baseUrl);
  if (builder == null) return null;

  Uri? relative;
  if (relativeUrl != null && relativeUrl.trim().isNotEmpty) {
    relative = Uri.tryParse(relativeUrl.trim());
  }

  if (relative?.hasScheme == true && relative?.host.isNotEmpty == true) {
    return relative;
  }

  return builder.uri([...?relative?.pathSegments, ...pathSegments], queryParameters, relative);
}

Uri? buildServerUri(
  Ref ref, {
  List<String> pathSegments = const [],
  String? relativeUrl,
  Map<String, String?>? queryParameters,
}) {
  final baseUrl = ref.read(serverUrlProvider);
  if (baseUrl == null || baseUrl.isEmpty) return null;
  return buildServerUriFromBase(
    baseUrl,
    pathSegments: pathSegments,
    relativeUrl: relativeUrl,
    queryParameters: queryParameters,
  );
}

String buildServerUrl(
  Ref ref, {
  List<String> pathSegments = const [],
  String? relativeUrl,
  Map<String, String?>? queryParameters,
}) {
  // Without a relative URL to resolve, by joining strings; see
  // [ServerUrlBuilder].
  if (relativeUrl == null || relativeUrl.trim().isEmpty) {
    return ServerUrlBuilder.forBase(ref.read(serverUrlProvider))?.url(pathSegments, queryParameters) ?? '';
  }
  return buildServerUri(
        ref,
        pathSegments: pathSegments,
        relativeUrl: relativeUrl,
        queryParameters: queryParameters,
      )?.toString() ??
      '';
}

/// Where the server hands out subtitle track [index] of [itemId] as
/// [extension] (`srt`, `vtt`, `ass`, or `pgssub` for a PGS track as the disc
/// had it), on the film's times. A track inside the video is
/// extracted from it the first time it is asked for. Carries the token: not
/// for the log.
String subtitleStreamUrl(
  Ref ref, {
  required String itemId,
  String? mediaSourceId,
  required int index,
  required String extension,
}) =>
    buildServerUrl(
      ref,
      pathSegments: [
        'Videos',
        itemId,
        mediaSourceId ?? itemId,
        'Subtitles',
        '$index',
        // From the start: a place further on moves the times of a track the
        // server converts, and is ignored for one it sends as it is.
        '0',
        'Stream.$extension',
      ],
      queryParameters: authQueryParameters(ref.read(userProvider)?.credentials.token),
    );

/// Query parameters that authenticate a media URL against any supported
/// server version.
///
/// Jellyfin 12 defaults `EnableLegacyAuthorization` to false, retiring the
/// Emby-inherited `api_key` parameter in favour of `ApiKey`. The two names
/// differ by more than case, so neither binds the other — emit both and a
/// single build authenticates against pre-12 and 12+ servers alike. The
/// server ignores whichever name it does not recognise.
///
/// Only for URLs handed to an external consumer that cannot set headers:
/// the video player, a download manager, the OS. Anything going through the
/// API client authenticates with the `Authorization` header instead.
Map<String, String?> authQueryParameters(String? token) => {
      'api_key': token,
      'ApiKey': token,
    };

class JellyResponse implements Interceptor {
  JellyResponse(this.ref);

  final Ref ref;

  @override
  FutureOr<Response<BodyType>> intercept<BodyType>(Chain<BodyType> chain) async {
    final Response<BodyType> response = await chain.proceed(chain.request);

    // A track without lyrics, a video without trickplay: nothing went wrong.
    if (isAbsentOptionalResource(response.statusCode, chain.request.url)) return response;

    if (!response.isSuccessful) {
      log('x- ${response.base.statusCode} - ${response.base.reasonPhrase} - ${response.error} - ${response.base.request?.method} ${response.base.request?.url.toString()}');
    }
    if (response.statusCode == 404) {
      chopperLogger.severe('404 NOT FOUND');
    }

    return response;
  }
}
