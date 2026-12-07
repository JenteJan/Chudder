import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/widgets/shared/back_again_to_close.dart';

/// What back does on Home once the tab has nothing left of its own to pop.
///
/// Back means "go to the first tab" only while we are ON a tab. A details
/// screen, settings or the player is not a destination, so there is no tab
/// there - and treating that as "not the first tab" turned every back gesture
/// on those screens into a navigate() to the Dashboard. auto_route then
/// reshuffled the stack to surface it, deleting the tab routes underneath; a
/// few pops later the stack no longer matched anything the navigation knew,
/// which is what took the drawer away with it.
///
/// Back only reaches here once the tab has nothing left of its own to pop:
/// the pages opened on a tab are on the tab's own navigator, and back takes
/// those off first. That leaves two cases.
///  - on a later tab: go to the first tab rather than closing the app.
///  - already on the first tab: close the app.
///
/// Closing used to be left to the navigator. Every tab's navigator has a say
/// in whether Home may be popped, though, and a tab further along that still
/// holds pages says no - so it is done here, out loud.
///
/// A television asks for that last back twice ([BackAgainToClose]): one that
/// came late from the remote closed the app from the home screen. It is held
/// here for that rather than left to the navigator, which would close at once.
class HomeBackScope extends ConsumerStatefulWidget {
  /// Whether the first tab is on screen.
  final bool onFirstTab;

  /// Whether the tab is on its own page.
  final bool atTabRoot;

  /// Something over Home answers back itself (the full-screen music player).
  final bool backTakenOver;

  /// Which page is on top of the tab: another one takes a television's
  /// offer to close back.
  final Object? pageKey;

  /// Goes to the first tab, from a later one.
  final VoidCallback toFirstTab;

  final Widget child;

  const HomeBackScope({
    required this.onFirstTab,
    required this.atTabRoot,
    required this.toFirstTab,
    required this.child,
    this.backTakenOver = false,
    this.pageKey,
    super.key,
  });

  @override
  ConsumerState<HomeBackScope> createState() => _HomeBackScopeState();
}

class _HomeBackScopeState extends ConsumerState<HomeBackScope> {
  final _backAgainToClose = BackAgainToClose();

  @override
  void didUpdateWidget(covariant HomeBackScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Gone somewhere else: a back from there is not the second of two.
    if (widget.pageKey != oldWidget.pageKey ||
        widget.onFirstTab != oldWidget.onFirstTab ||
        widget.atTabRoot != oldWidget.atTabRoot) {
      _backAgainToClose.cancel();
    }
  }

  @override
  void dispose() {
    _backAgainToClose.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final closesApp = widget.atTabRoot && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final television = ref.watch(argumentsStateProvider.select((value) => value.leanBackMode));
    final asksTwice = closesApp && television;
    return PopScope(
      canPop: !widget.backTakenOver && widget.onFirstTab && !asksTwice,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || widget.backTakenOver) return;
        if (!widget.onFirstTab) {
          widget.toFirstTab();
          return;
        }
        if (!closesApp) return;
        if (asksTwice && !_backAgainToClose.confirm(context)) return;
        SystemNavigator.pop();
      },
      child: widget.child,
    );
  }
}
