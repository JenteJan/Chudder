import 'dart:io';

import 'package:logging/logging.dart';

final _log = Logger('Cast.drop');

/// Notes for the log whether the Chromecast at [address] still takes a
/// connection after the session with it dropped or was refused, at once and
/// for a minute after. That tells a television that left the network, or
/// stopped answering, from a session lost while it was there all along.
Future<List<bool>> checkAfterDrop(
  String address, {
  int port = 8009,
  List<Duration> pauses = const [Duration.zero, Duration(seconds: 15), Duration(seconds: 45)],
  Duration limit = const Duration(seconds: 3),
}) async {
  final answers = <bool>[];
  var after = Duration.zero;
  for (final pause in pauses) {
    await Future<void>.delayed(pause);
    after += pause;
    final watch = Stopwatch()..start();
    try {
      (await Socket.connect(address, port, timeout: limit)).destroy();
      answers.add(true);
      _log.info('${after.inSeconds}s after: the device takes a connection (${watch.elapsedMilliseconds}ms)');
    } on SocketException catch (error) {
      answers.add(false);
      _log.info(
        '${after.inSeconds}s after: the device takes no connection '
        '(${error.osError?.message ?? 'no answer'}, ${watch.elapsedMilliseconds}ms)',
      );
    }
  }
  return answers;
}
