import 'dart:io';

import 'package:clock/clock.dart';

/// The stream at [url] as a television may fetch it from the server itself:
/// without the sign-in, as anyone on the network can read what a Chromecast
/// plays. The server gives out a film by its id alone. Null when a television
/// has no way to the server at [url], so that this app has to pass it on.
///
/// [lookup] finds the addresses of a name. What it finds only rules an address
/// out: a television asks its own name server, and may still not get there.
Future<String?> directStreamUrl(
  String url, {
  Future<List<InternetAddress>> Function(String host) lookup = InternetAddress.lookup,
}) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    return null;
  }
  final literal = InternetAddress.tryParse(uri.host);
  if (literal == null && _onlyKnownHere(uri.host)) return null;
  final List<InternetAddress> found;
  try {
    found = literal != null ? [literal] : await lookup(uri.host).timeout(const Duration(seconds: 3));
  } catch (_) {
    return null;
  }
  if (!found.any(_reachableFromElsewhere)) return null;
  return uri
      .replace(
        queryParameters: {
          for (final MapEntry(:key, :value) in uri.queryParametersAll.entries)
            if (!_signIn.contains(key.toLowerCase())) key: value,
        },
      )
      .toString();
}

/// Whether a television gets a film from the server itself, by server: what it
/// showed so far.
class DirectRoute {
  /// [refused] are the servers it did not get to before and until when that
  /// holds; [onRefused] hears of each change, to be kept for the next cast.
  DirectRoute({this.resolve = directStreamUrl, Map<String, DateTime> refused = const {}, this.onRefused})
    : _refused = {...refused};

  final Future<String?> Function(String url) resolve;
  final void Function(Map<String, DateTime> refused)? onRefused;
  final _reached = <String>{};
  final Map<String, DateTime> _refused;

  /// One that got there before may well again: a server that restarts gives
  /// nothing either.
  static const secondLook = Duration(minutes: 10);

  /// One that never did has another network or name server than this device:
  /// that can be changed, but not from one evening to the next.
  static const firstLook = Duration(days: 14);

  /// [url] for the television to fetch itself, or null when it has to come
  /// through this app.
  Future<String?> urlFor(String url) async {
    final server = _server(url);
    final until = _refused[server];
    return until != null && clock.now().isBefore(until) ? null : resolve(url);
  }

  /// Whether the television has had anything from the server of [url].
  bool reached(String url) => _reached.contains(_server(url));

  void markReached(String url) => _reached.add(_server(url));

  /// It did not get it, or not fast enough.
  void refuse(String url) {
    _refused[_server(url)] = clock.now().add(reached(url) ? secondLook : firstLook);
    onRefused?.call({..._refused});
  }

  /// Through this app it did not play either: the way was not the trouble.
  void forgive(String url) {
    if (_refused.remove(_server(url)) != null) onRefused?.call({..._refused});
  }

  static String _server(String url) => Uri.parse(url).authority;
}

const _signIn = {'apikey', 'api_key', 'x-emby-token', 'x-mediabrowser-token'};

/// Names a television cannot look up: this device's own, a Tailscale one, and
/// those without a dot or announced on the network only.
bool _onlyKnownHere(String host) {
  final name = host.toLowerCase();
  return !name.contains('.') || name.endsWith('.local') || name.endsWith('.localhost') || name.endsWith('.ts.net');
}

bool _reachableFromElsewhere(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal) return false;
  final bytes = address.rawAddress;
  // Tailscale gives out 100.64.0.0/10 and fd7a:115c:a1e0::/48.
  if (address.type == InternetAddressType.IPv4) return !(bytes[0] == 100 && bytes[1] & 0xC0 == 64);
  return !(bytes[0] == 0xfd &&
      bytes[1] == 0x7a &&
      bytes[2] == 0x11 &&
      bytes[3] == 0x5c &&
      bytes[4] == 0xa1 &&
      bytes[5] == 0xe0);
}
