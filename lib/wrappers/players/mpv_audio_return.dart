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
/// reopened forever. A failure while paused is tried again when the film
/// plays ([resumed]): no sound is missed in between, and an output that comes
/// back meanwhile gets the try.
///
/// What it does goes to [report], one line per try: why it looked, on which
/// output, and whether the output opened - mpv says within [settle] when it
/// did not - and once that it stopped trying.
class MpvAudioReturn {
  MpvAudioReturn({
    this.delay = const Duration(seconds: 1),
    this.maxRetries = 3,
    this.settle = const Duration(seconds: 2),
    void Function(String line)? report,
  }) : _report = report ?? _silent;

  final Duration delay;
  final int maxRetries;
  final Duration settle;
  final void Function(String line) _report;

  static void _silent(String _) {}

  String? _lastPlayed;
  bool _offChosen = false;
  int _retries = 0;
  bool _gaveUp = false;
  Timer? _timer;
  Future<void> _looks = Future<void>.value();

  /// Why the next look runs.
  String _why = 'the sound outputs changed';

  /// A failure heard while paused, to try again when the film plays.
  Future<void> Function()? _held;

  /// The track just selected again, waiting [settle] to hear whether the
  /// output opened.
  String? _trying;
  Timer? _settleTimer;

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
    _gaveUp = false;
    _held = null;
  }

  /// The sound outputs came or went: [look] a moment later.
  void outputsChanged(Future<void> Function() look) {
    _retries = 0;
    _gaveUp = false;
    _held = null;
    _schedule(look, 'the sound outputs changed');
  }

  /// mpv could not open its output: [look] a moment later, a few times; while
  /// [paused], once the film plays again.
  void outputFailed(Future<void> Function() look, {bool paused = false}) {
    final trying = _trying;
    if (trying != null) {
      _settleTimer?.cancel();
      _trying = null;
      _report('$trying; the output did not open');
    }
    if (_retries >= maxRetries) {
      if (!_gaveUp) {
        _gaveUp = true;
        _report('sound: gave up after $maxRetries tries; trying again when the sound outputs change');
      }
      return;
    }
    if (paused) {
      _held = look;
      return;
    }
    _retry(look);
  }

  /// The film plays again: a failure heard while paused is tried now.
  void resumed() {
    final held = _held;
    _held = null;
    if (held != null && _retries < maxRetries) _retry(held);
  }

  void _retry(Future<void> Function() look) {
    _retries++;
    _schedule(look, 'the output failed (try $_retries of $maxRetries)');
  }

  void _schedule(Future<void> Function() look, String why) {
    _timer?.cancel();
    _timer = Timer(delay, () {
      _why = why;
      _looks = _looks.then((_) => look()).catchError((_) {});
    });
  }

  /// Reads mpv by [getProperty] and, when the sound is to come back,
  /// selects the track by [switchTo]. The track selected, or null. [device]
  /// names the output for the report.
  Future<String?> restore({
    required bool opening,
    required Future<String?> Function(String property) getProperty,
    required Future<void> Function(String aid) switchTo,
    String? device,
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
    final trying = 'sound: audio track $track selected again after $_why'
        '${device == null || device.isEmpty ? '' : ', output $device'}';
    _settleTimer?.cancel();
    _trying = trying;
    _settleTimer = Timer(settle, () {
      _trying = null;
      _report('$trying; the output opened');
    });
    return track;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _settleTimer?.cancel();
    _settleTimer = null;
  }
}
