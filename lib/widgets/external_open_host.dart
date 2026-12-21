import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/screens/login/lock_screen.dart';
import 'package:chudder/services/external_open.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/local_media_play.dart';

final _log = Logger('ExternalOpen');

/// What [ExternalOpenHost] does with a file; the app's own unless a test
/// stands in.
class ExternalOpenActions {
  const ExternalOpenActions();

  /// The library's entry for [file] (see LocalMediaNotifier.entryForOpenedFile).
  Future<LocalMediaEntry?> entryFor(ActionSite site, ExternalFile file) =>
      site.read(localMediaProvider.notifier).entryForOpenedFile(file.location, displayName: file.displayName);

  /// Loads [entry] in place of whatever plays; see [loadLocalMedia].
  Future<bool> load(ActionSite site, LocalMediaEntry entry) => loadLocalMedia(site, entry);

  /// Opens the player for what was loaded; see [showLocalMediaPlayer].
  Future<void> show(ActionSite site) => showLocalMediaPlayer(site);
}

/// Plays the files handed to the app from outside it (see [ExternalOpenQueue]):
/// those that came before the app got here, once it has, and every one after.
///
/// It sits in the home screen, so a file opened before anyone is signed in
/// waits for the sign-in; one opened while the lock screen is up (pushed over
/// the home screen) waits for the unlock. Files play through the Local files
/// path, as if picked there.
///
/// One after another: a file handed over while another loads waits for that
/// load, then takes over from it; with the player open the new file plays in
/// it rather than in a second one.
class ExternalOpenHost extends ConsumerStatefulWidget {
  const ExternalOpenHost({super.key, required this.child, this.queue, this.actions = const ExternalOpenActions()});

  final Widget child;

  /// The app's queue unless a test brings its own.
  final ExternalOpenQueue? queue;

  final ExternalOpenActions actions;

  @override
  ConsumerState<ExternalOpenHost> createState() => _ExternalOpenHostState();
}

class _ExternalOpenHostState extends ConsumerState<ExternalOpenHost> {
  late final ExternalOpenQueue _queue = widget.queue ?? ExternalOpenQueue.instance;
  StreamSubscription<void>? _arrivals;

  /// The loads, one after another.
  Future<void> _loading = Future.value();

  /// The player this host opened, until it is left: a second file plays in
  /// it, never in a player of its own. Kept here as well as in the player's
  /// own flag, which is set only once the opened route has built.
  Future<void>? _showing;

  @override
  void initState() {
    super.initState();
    _arrivals = _queue.arrivals.listen((_) => _drainSoon());
    if (!_queue.isEmpty) _drainSoon();
  }

  @override
  void dispose() {
    _arrivals?.cancel();
    super.dispose();
  }

  /// After the frame: the files may come while the tree is being built.
  void _drainSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _drain());
    WidgetsBinding.instance.scheduleFrame();
  }

  void _drain() {
    // Left in the queue until the lock screen is gone (see build).
    if (!mounted || ref.read(lockScreenActiveProvider)) return;
    final files = _queue.takeAll();
    if (files.isEmpty) return;
    final site = ActionSite.of(context);
    final unplayable = files.where((file) => !file.playable).toList();
    if (unplayable.isNotEmpty) {
      site.snack(site.l10n.openWithUnsupported(unplayable.map((file) => file.name).join(', ')));
    }
    final playable = files.where((file) => file.playable).toList();
    if (playable.isEmpty) return;
    _loading = _loading.then((_) => _open(site, playable));
  }

  /// Several files opened together (a selection) are all added; the first
  /// plays, and the queue goes on to those of the same show.
  Future<void> _open(ActionSite site, List<ExternalFile> files) async {
    try {
      LocalMediaEntry? first;
      for (final file in files) {
        final entry = await widget.actions.entryFor(site, file);
        first ??= entry;
      }
      if (first == null) {
        site.snack(site.l10n.openWithUnsupported(files.map((file) => file.name).join(', ')));
        return;
      }
      if (!await widget.actions.load(site, first)) return;
      if (_showing != null) return;
      final showing = _showing = widget.actions.show(site);
      unawaited(
        showing.whenComplete(() {
          if (identical(_showing, showing)) _showing = null;
        }),
      );
    } catch (error, stackTrace) {
      _log.warning('${files.first.location} could not be opened', error, stackTrace);
      site.snack(site.l10n.errorOpeningMedia);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(lockScreenActiveProvider, (_, locked) {
      if (!locked) _drainSoon();
    });
    return widget.child;
  }
}
