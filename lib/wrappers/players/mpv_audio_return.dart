import 'dart:async';

/// What mpv logs when it cannot open the sound output again: an output that
/// went away (headphones switched off) and was reopened, or one asked for
/// that is not there.
const mpvAudioOutputFailed = 'Could not open/initialize audio device';

/// The audio track to select again so the sound comes back, or null to leave
/// mpv alone.
///
/// When the sound output goes away mid-film mpv opens it again; when that
/// fails it gives up on the audio track itself - deselects it, `aid` reads
/// `no` - and plays on in silence. It never tries again: the output coming
/// back, or another chosen, finds no output to reopen. Selecting the track
/// again opens one.
///
/// [aid] is mpv's `aid` now, [lastPlayed] the last track it played in this
/// file. Nothing is done while a file is [opening] or there is none
/// ([idle]: its own picks are coming), or when Chudder was asked for no
/// sound ([offChosen]). `auto` is no way back: mpv sets the track choice to
/// `auto` when it gives up, and setting what is set changes nothing.
String? audioTrackToRestore({
  required bool opening,
  required bool idle,
  required bool offChosen,
  required String? aid,
  required String? lastPlayed,
}) {
  if (opening || idle || offChosen || aid != 'no') return null;
  if (lastPlayed == null || !_isTrackId(lastPlayed)) return null;
  return lastPlayed;
}

bool _isTrackId(String aid) => int.tryParse(aid) != null;

/// Brings the sound back after mpv gave up on its output (see
/// [audioTrackToRestore]).
///
/// It hears of the track mpv plays ([played]), of Chudder's own picks
/// ([chose]) and of a new file ([fileStarting]); a change of the output list
/// ([outputsChanged]) or a failed output ([outputFailed]) has it look, a
/// moment later, so a flurry of device changes makes one look. Looks run one
/// at a time; a failed output is tried again at most [maxRetries] times
/// before an output list change, so an output that cannot open is not
/// reopened forever.
class MpvAudioReturn {
  MpvAudioReturn({
    this.delay = const Duration(seconds: 1),
    this.maxRetries = 3,
  });

  final Duration delay;
  final int maxRetries;

  String? _lastPlayed;
  bool _offChosen = false;
  int _retries = 0;
  Timer? _timer;
  Future<void> _looks = Future<void>.value();

  /// The last track mpv played in this file.
  String? get lastPlayed => _lastPlayed;

  /// mpv's `aid` changed to [aid].
  void played(String aid) {
    if (_isTrackId(aid)) _lastPlayed = aid;
  }

  /// Chudder asked mpv for [aid] (`no`, `auto` or a track id).
  void chose(String aid) {
    _offChosen = aid == 'no';
    if (_isTrackId(aid)) _lastPlayed = aid;
  }

  /// A new file starts: what the one before played is no guide.
  void fileStarting() {
    _lastPlayed = null;
    _retries = 0;
  }

  /// The sound outputs came or went: [look] a moment later.
  void outputsChanged(Future<void> Function() look) {
    _retries = 0;
    _schedule(look);
  }

  /// mpv could not open its output: [look] a moment later, a few times.
  void outputFailed(Future<void> Function() look) {
    if (_retries >= maxRetries) return;
    _retries++;
    _schedule(look);
  }

  void _schedule(Future<void> Function() look) {
    _timer?.cancel();
    _timer = Timer(delay, () {
      _looks = _looks.then((_) => look()).catchError((_) {});
    });
  }

  /// Reads mpv by [getProperty] and, when the sound is to come back,
  /// selects the track by [switchTo]. The track selected, or null.
  Future<String?> restore({
    required bool opening,
    required Future<String?> Function(String property) getProperty,
    required Future<void> Function(String aid) switchTo,
  }) async {
    final aid = await getProperty('aid');
    final idle = await getProperty('idle-active');
    final track = audioTrackToRestore(
      opening: opening,
      idle: idle != 'no',
      offChosen: _offChosen,
      aid: aid,
      lastPlayed: _lastPlayed,
    );
    if (track == null) return null;
    await switchTo(track);
    return track;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
