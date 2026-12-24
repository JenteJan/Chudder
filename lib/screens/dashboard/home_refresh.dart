import 'package:clock/clock.dart';

/// How often Home asks for its rows again while it is looked at.
const kHomeRefreshEvery = Duration(minutes: 2);

/// How often while the server tells the app what changes: only for what it
/// does not tell, such as an episode's air date passing.
const kHomeRefreshWhileTold = Duration(minutes: 15);

/// How often Home looks whether a refresh is due.
const kHomeRefreshCheck = Duration(minutes: 1);

/// When a home page - the usual one or the music one - is due a refresh by
/// itself. It is only asked while the page is looked at, so a page that was
/// out of sight catches up once, when it is shown again.
class HomeRefreshSchedule {
  HomeRefreshSchedule({this.toldSince, this.upToDate});

  /// Since when the server has told the app of every change, or null while it
  /// does not. Left out for a page whose rows do not follow what it tells.
  final DateTime? Function()? toldSince;

  /// Whether the rows' last fetches were answered: a change told but not
  /// fetched is missed all the same.
  final bool Function()? upToDate;

  /// When the page last asked, or was made.
  DateTime _asked = clock.now();

  /// When the last refresh that was answered asked, if the app was being told
  /// of changes by then. One from before that leaves a gap: another follows.
  DateTime? _refreshed;

  /// Runs [refresh], whoever asked for it: a pull puts off the next one too.
  Future<void> run(Future<void> Function() refresh) async {
    final at = _asked = clock.now();
    final told = toldSince?.call() != null;
    await refresh();
    _refreshed = told ? at : null;
  }

  bool get due {
    if (!_past(_asked, kHomeRefreshEvery)) return false;
    final refreshed = _refreshed;
    final told = toldSince?.call();
    final covered = refreshed != null && told != null && !told.isAfter(refreshed) && (upToDate?.call() ?? true);
    return !covered || _past(refreshed, kHomeRefreshWhileTold);
  }

  /// The check nearest the time is the one: a refresh begins a little after the
  /// check that asked for it, and would otherwise be a check late every time.
  static bool _past(DateTime time, Duration wait) => clock.now().difference(time) >= wait - kHomeRefreshCheck ~/ 2;
}
