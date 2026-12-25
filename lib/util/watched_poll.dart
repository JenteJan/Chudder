import 'dart:async';
import 'dart:developer';

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/util/app_in_use.dart';

/// How often what is polled is asked for while its window is only in sight:
/// on a second screen, say, with the work in another window.
const kPollUnused = Duration(seconds: 30);

/// Runs [fetch] now and every [interval] after the last one was done, for as
/// long as the provider of [ref] is being looked at. Not with the window
/// minimised or the page under another, and less often while the app is not
/// the one in use; coming back asks at once. A round that fails is followed
/// by the next.
void pollWhileWatched(Ref ref, Duration interval, Future<void> Function() fetch) {
  var disposed = false;
  var covered = false;
  var fetching = false;
  Timer? next;
  Duration? waiting;

  bool shown() => switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };
  Duration? pace() => disposed || covered || !shown()
      ? null
      : appInUse.value || interval > kPollUnused
          ? interval
          : kPollUnused;

  late final void Function() plan;
  Future<void> round() async {
    next = null;
    fetching = true;
    // Out of a provider's onResume, in which nothing may be read.
    await null;
    try {
      if (!disposed) await fetch();
    } catch (e) {
      log('A poll failed: $e');
    }
    fetching = false;
    plan();
  }

  plan = () {
    if (fetching) return;
    waiting = pace();
    next?.cancel();
    next = waiting == null ? null : Timer(waiting!, round);
  };

  // Faster than what is being waited for: whatever is on screen is as old as
  // the slower pace let it get.
  void changed() {
    final wanted = pace();
    if (fetching || wanted == waiting) return;
    if (wanted != null && (waiting == null || wanted < waiting!)) {
      waiting = wanted;
      next?.cancel();
      round();
    } else {
      plan();
    }
  }

  final lifecycle = AppLifecycleListener(onStateChange: (_) => changed());
  appInUse.addListener(changed);
  ref.onCancel(() {
    covered = true;
    changed();
  });
  ref.onResume(() {
    covered = false;
    changed();
  });
  ref.onDispose(() {
    disposed = true;
    next?.cancel();
    lifecycle.dispose();
    appInUse.removeListener(changed);
  });
  waiting = interval;
  round();
}
