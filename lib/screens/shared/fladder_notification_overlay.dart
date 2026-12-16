import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/api_result.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

class FladderSnack {
  static final FladderSnack _instance = FladderSnack._internal();
  factory FladderSnack() => _instance;
  FladderSnack._internal();

  static BuildContext? _storedContext;

  static void setContext(BuildContext context) {
    _storedContext = context;
  }

  /// The overlay to show over from [context]: its own, or - for the root
  /// navigator's context, which an action falls back to once the page it
  /// started on has gone (see ActionSite) - the navigator's.
  static OverlayState _overlayOf(BuildContext context) =>
      Overlay.maybeOf(context) ?? Navigator.maybeOf(context, rootNavigator: true)?.overlay ?? Overlay.of(context);

  final Queue<_NotificationEntry> _notifications = Queue();
  int _nextId = 0;

  int _getIndexById(int id) {
    var index = 0;
    for (final entry in _notifications) {
      if (entry.id == id) return index;
      index++;
    }
    return 0;
  }

  int get _notificationCount => _notifications.length;

  /// [tag] names what the notice is about: a notice with the same tag that is
  /// still up is taken down for this one, so news that keeps coming (settings
  /// arriving from another device) says the latest once rather than stacking.
  ///
  /// The handle takes it down early, for a notice that stops being true
  /// before its time is up.
  static FladderSnackHandle show(
    String message, {
    BuildContext? context,
    Duration? duration,
    bool permanent = false,
    String? actionLabel,
    VoidCallback? onActionPressed,
    bool showCloseButton = false,
    Object? tag,
  }) {
    return _insert(
      ValueNotifier(message),
      context: context,
      duration: duration,
      permanent: permanent,
      actionLabel: actionLabel,
      onActionPressed: onActionPressed,
      showCloseButton: showCloseButton,
      tag: tag,
    );
  }

  /// A notice for work that takes a while - Bazarr listening to a film's
  /// audio, a translation: a spinner and [message], up until
  /// [FladderSnackProgress.done] or [FladderSnackProgress.close]. Small and
  /// at the top, where a panel over the picture covered the film for minutes.
  static FladderSnackProgress progress(String message, {BuildContext? context}) {
    final text = ValueNotifier(message);
    final busy = ValueNotifier(true);
    final handle = _insert(text, context: context, permanent: true, busy: busy);
    return FladderSnackProgress._(text, busy, handle.close);
  }

  /// A notice that stays one notice: its text can be changed while it is up,
  /// and it is taken down through the handle - so a run of events that each
  /// would have stacked a notice of their own (one jump after another in the
  /// player) keeps saying the latest in the one place. Stays up until
  /// [FladderSnackHandle.close], or the person swipes it away.
  static FladderSnackHandle showLive(
    String message, {
    BuildContext? context,
    String? actionLabel,
    VoidCallback? onActionPressed,
  }) =>
      _insert(
        ValueNotifier(message),
        context: context,
        permanent: true,
        actionLabel: actionLabel,
        onActionPressed: onActionPressed,
      );

  /// An offer that runs out, said from across the room: [icon] and [message]
  /// large at the bottom centre, over a bar that empties over [duration] so
  /// how long is left can be seen (a television's "press Back again to
  /// close"). Apart from the notices at the top, which it does not push
  /// around. Nothing in it can be selected or tapped, so the remote's
  /// selection stays where it was. Gone when [duration] is up or through the
  /// handle; one with the same [tag] still up is replaced, as with [show].
  static FladderSnackHandle countdown(
    String message, {
    required IconData icon,
    required Duration duration,
    BuildContext? context,
    Object? tag,
  }) {
    final text = ValueNotifier(message);
    final effectiveContext = context ?? _storedContext;
    if (effectiveContext == null || !effectiveContext.mounted) {
      debugPrint('FladderNotificationManager: No valid context available');
      return FladderSnackHandle._(text, () {}).._open = false;
    }
    if (tag != null) _countdowns.remove(tag)?.close();

    final widgetKey = GlobalKey<_CountdownNoticeState>();
    late final OverlayEntry overlayEntry;
    late final FladderSnackHandle handle;
    late final Timer timer;
    var closing = false;
    // Once: the timer and the handle can ask at about the same time.
    Future<void> remove() async {
      if (closing) return;
      closing = true;
      handle._open = false;
      timer.cancel();
      if (tag != null && _countdowns[tag] == handle) _countdowns.remove(tag);
      final state = widgetKey.currentState;
      if (state != null && state.mounted) await state.dismiss().timeout(_dismissGrace, onTimeout: () {});
      overlayEntry.remove();
    }

    overlayEntry = OverlayEntry(
      builder: (context) => _CountdownNotice(key: widgetKey, icon: icon, message: text, duration: duration),
    );
    _overlayOf(effectiveContext).insert(overlayEntry);
    handle = FladderSnackHandle._(text, remove);
    timer = Timer(duration, remove);
    if (tag != null) _countdowns[tag] = handle;
    return handle;
  }

  /// The [countdown] notices up now, by tag.
  static final Map<Object, FladderSnackHandle> _countdowns = {};

  /// How long the fade out may take before the notice is taken down anyway.
  /// The fade runs on the notice's ticker, and a ticker that is muted or
  /// thrown away midway never finishes: waiting on it alone left notices up
  /// for good.
  static const _dismissGrace = Duration(milliseconds: 600);

  static FladderSnackHandle _insert(
    ValueNotifier<String> message, {
    BuildContext? context,
    Duration? duration,
    bool permanent = false,
    String? actionLabel,
    VoidCallback? onActionPressed,
    bool showCloseButton = false,
    ValueListenable<bool>? busy,
    Object? tag,
  }) {
    final effectiveContext = context ?? _storedContext;
    if (effectiveContext == null || !effectiveContext.mounted) {
      debugPrint('FladderNotificationManager: No valid context available');
      return FladderSnackHandle._(message, () {}).._open = false;
    }

    final overlay = _overlayOf(effectiveContext);
    final instance = FladderSnack();
    if (tag != null) {
      for (final open in instance._notifications.where((entry) => entry.tag == tag).toList()) {
        open.close(animate: false);
      }
    }
    final id = instance._nextId++;

    final effectiveDuration = duration ?? const Duration(seconds: 5);

    late OverlayEntry overlayEntry;
    final widgetKey = GlobalKey<_NotificationOverlayWidgetState>();
    late final FladderSnackHandle handle;
    late final _NotificationEntry entry;
    var closing = false;

    // Once: a timer, a swipe and the handle can all ask at about the same time.
    Future<void> removeNotification({bool animate = true}) async {
      if (closing) return;
      closing = true;
      handle._open = false;
      entry.timer?.cancel();
      instance._notifications.remove(entry);
      final state = widgetKey.currentState;
      if (animate && state != null && state.mounted) {
        await state.dismiss().timeout(_dismissGrace, onTimeout: () {});
      }
      // Whether or not it was ever built. A notice whose time ran out before
      // its first frame - put up while the app was in the background, where
      // no frames are drawn - was not "mounted" yet, so it was left in the
      // overlay with its timer spent, and stayed up from the next frame on.
      overlayEntry.remove();
      instance._updatePositions();
    }

    overlayEntry = OverlayEntry(
      builder: (context) => _NotificationOverlayWidget(
        key: widgetKey,
        id: id,
        message: message,
        onDismiss: removeNotification,
        onSwiped: () => removeNotification(animate: false),
        onShown: () {
          // The time it stays counts from when it can be seen, not from when
          // it was asked for: one put up in the background still says its
          // piece when the app comes back.
          if (permanent || closing || entry.timer != null) return;
          entry.timer = Timer(effectiveDuration, removeNotification);
        },
        tapToDismiss: actionLabel == null && busy == null,
        actionLabel: actionLabel,
        onActionPressed: onActionPressed,
        showCloseButton: showCloseButton,
        busy: busy,
      ),
    );

    entry = _NotificationEntry(id: id, tag: tag, overlayEntry: overlayEntry, close: removeNotification);

    instance._notifications.add(entry);
    overlay.insert(overlayEntry);

    return handle = FladderSnackHandle._(message, removeNotification);
  }

  static void showException(
    Object exception, {
    StackTrace? stackTrace,
    BuildContext? context,
    Duration? duration,
    bool permanent = false,
    String? actionLabel,
    VoidCallback? onActionPressed,
    bool showCloseButton = false,
  }) {
    if (stackTrace != null) {
      debugPrint(stackTrace.toString());
    }

    show(
      exception.toString(),
      context: context,
      duration: duration,
      permanent: permanent,
      actionLabel: actionLabel,
      onActionPressed: onActionPressed,
      showCloseButton: showCloseButton,
    );
  }

  static Future<ApiResult<T>> showResponse<T>(
    Future<ApiResult<T>?> future, {
    String? successTitle,
    String Function(String error)? errorTitle,
  }) async {
    try {
      final result = await future;
      if (result == null) {
        return ApiResult.failure(ApiError(message: "No result returned"));
      }
      if (result.isSuccess) {
        if (successTitle != null) {
          show(successTitle);
        }
      } else {
        final err = result.errorMessage;
        throw Exception(err);
      }
      return result;
    } catch (e) {
      show(errorTitle != null ? errorTitle(e.toString()) : "An error occurred: $e");
      rethrow;
    }
  }

  void clearAll() {
    for (final entry in _notifications.toList()) {
      entry.close(animate: false);
    }
  }

  /// The notices up now, for tests.
  @visibleForTesting
  static int get openCount => FladderSnack()._notifications.length;

  void _updatePositions() {
    for (var i = 0; i < _notifications.length; i++) {
      final entry = _notifications.elementAt(i);
      if (entry.overlayEntry.mounted) {
        entry.overlayEntry.markNeedsBuild();
      }
    }
  }
}

class _NotificationEntry {
  final int id;
  final Object? tag;
  final OverlayEntry overlayEntry;
  final Future<void> Function({bool animate}) close;

  /// Started once the notice is first built; none for a permanent one.
  Timer? timer;

  _NotificationEntry({
    required this.id,
    required this.tag,
    required this.overlayEntry,
    required this.close,
  });
}

class _NotificationOverlayWidget extends StatefulWidget {
  final int id;
  final ValueListenable<String> message;
  final ValueListenable<bool>? busy;
  final VoidCallback onDismiss;

  /// Swiped away: taken down at once, its own slide having been the way out.
  final VoidCallback onSwiped;

  /// First built, and so on the screen.
  final VoidCallback onShown;

  /// A tap anywhere on it takes it down: for a notice with nothing to press.
  final bool tapToDismiss;
  final String? actionLabel;
  final VoidCallback? onActionPressed;
  final bool showCloseButton;

  const _NotificationOverlayWidget({
    super.key,
    required this.id,
    required this.message,
    required this.onDismiss,
    required this.onSwiped,
    required this.onShown,
    this.tapToDismiss = false,
    this.actionLabel,
    this.onActionPressed,
    this.showCloseButton = false,
    this.busy,
  });

  @override
  State<_NotificationOverlayWidget> createState() => _NotificationOverlayWidgetState();
}

class _NotificationOverlayWidgetState extends State<_NotificationOverlayWidget> with SingleTickerProviderStateMixin {
  late AnimationController _animationController;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );

    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: Curves.easeOut,
      ),
    );

    _animationController.forward();
    widget.onShown();
  }

  Future<void> dismiss() async {
    if (!mounted) return;
    await _animationController.reverse();
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewSize = AdaptiveLayout.viewSizeOf(context);
    final inputDevice = AdaptiveLayout.inputDeviceOf(context);
    final screenSize = MediaQuery.sizeOf(context);

    final positioning = _getPositioning(viewSize, screenSize);

    _slideAnimation = Tween<Offset>(
      begin: positioning.slideOffset,
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeOutCubic,
    ));

    final manager = FladderSnack();
    final currentIndex = manager._getIndexById(widget.id);
    final totalNotifications = manager._notificationCount;
    // Taller than the card, so two at once read as two. At 30 the second one
    // came down across the first and left both half-readable.
    final verticalOffset = (totalNotifications - 1 - currentIndex) * 76.0;

    return Positioned(
      top: positioning.top != null ? positioning.top! + verticalOffset : null,
      left: positioning.left,
      right: positioning.right,
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: SlideTransition(
          position: _slideAnimation,
          child: Padding(
            padding: positioning.padding,
            child: Align(
              alignment: positioning.alignment,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: positioning.maxWidth ?? double.infinity,
                ),
                child: _NotificationCard(
                  id: widget.id,
                  message: widget.message,
                  busy: widget.busy,
                  onDismiss: widget.onDismiss,
                  onSwiped: widget.onSwiped,
                  tapToDismiss: widget.tapToDismiss,
                  actionLabel: widget.actionLabel,
                  onActionPressed: () {
                    if (inputDevice == InputDevice.dPad && widget.onActionPressed != null) {
                      _showActionDialog(context);
                    } else {
                      widget.onActionPressed?.call();
                    }
                  },
                  showCloseButton: widget.showCloseButton,
                  showActionInline: inputDevice != InputDevice.dPad,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showActionDialog(BuildContext context) {
    showTvDialog(
      context: context,
      builder: (dialogContext) => LookAlertDialog(
        title: Text(widget.message.value),
        actions: [
          LookDialogAction(
            label: widget.actionLabel ?? context.localized.ok,
            onTap: () {
              Navigator.of(dialogContext).pop();
              widget.onActionPressed?.call();
              widget.onDismiss();
            },
            autofocus: true,
          ),
        ],
      ),
    );
  }

  _NotificationPositioning _getPositioning(ViewSize viewSize, Size screenSize) {
    // Top centre on every layout. They used to arrive from a different edge on
    // each one - the right on a desktop, the full width of a phone - so the
    // same message appeared somewhere different depending on what you happened
    // to be using, and on a phone it read as a banner across the screen rather
    // than as a notice.
    final maxWidth = switch (viewSize) {
      ViewSize.phone => 480.0,
      ViewSize.tablet => 520.0,
      ViewSize.desktop => 560.0,
      // Far enough in to clear the overscan a television may crop.
      ViewSize.television => screenSize.width / 2.2,
    };

    return _NotificationPositioning(
      top: 0,
      left: 0,
      right: 0,
      alignment: Alignment.center,
      maxWidth: maxWidth,
      slideOffset: const Offset(0, -1),
      padding: EdgeInsets.only(
        top: _topInset(context) + 12,
        left: 12,
        right: 12,
      ),
    );
  }

  /// Clear of the status bar: the app's own top padding, or the system's for
  /// the window where a layer of the app has taken that padding over (or off).
  static double _topInset(BuildContext context) {
    final view = View.maybeOf(context);
    final system = view == null ? 0.0 : view.padding.top / view.devicePixelRatio;
    return math.max(MediaQuery.paddingOf(context).top, system);
  }
}

class _NotificationPositioning {
  final double? top;
  final double? left;
  final double? right;
  final double? maxWidth;
  final Offset slideOffset;
  final EdgeInsets padding;
  final Alignment alignment;

  _NotificationPositioning({
    this.top,
    this.left,
    this.right,
    this.maxWidth,
    required this.slideOffset,
    required this.padding,
    required this.alignment,
  });
}

class _NotificationCard extends StatelessWidget {
  final int id;
  final ValueListenable<String> message;
  final ValueListenable<bool>? busy;
  final VoidCallback onDismiss;
  final VoidCallback onSwiped;
  final bool tapToDismiss;
  final String? actionLabel;
  final VoidCallback? onActionPressed;
  final bool showCloseButton;
  final bool showActionInline;

  const _NotificationCard({
    required this.id,
    required this.message,
    this.busy,
    required this.onDismiss,
    required this.onSwiped,
    this.tapToDismiss = false,
    this.actionLabel,
    this.onActionPressed,
    this.showCloseButton = false,
    this.showActionInline = true,
  });

  @override
  Widget build(BuildContext context) {
    final hasAction = actionLabel != null && onActionPressed != null;
    final showAction = hasAction && showActionInline;
    final viewSize = AdaptiveLayout.viewSizeOf(context);
    final isPhone = viewSize == ViewSize.phone;

    // They all arrive from the top now, so up is the way to send one back.
    const dismissDirection = DismissDirection.vertical;

    final radius = BorderRadius.circular(32);

    // A raised surface with the app's own outline, rather than a slab of the
    // accent colour: every other floating thing here - cards, sheets, dialogs -
    // is built from the surface roles, and a saturated panel with inverted text
    // read as something gone wrong rather than as a passing notice.
    final scheme = Theme.of(context).colorScheme;
    final foregroundColor = scheme.onSurface;

    final card = Dismissible(
      key: ValueKey(id),
      direction: dismissDirection,
      onDismissed: (_) => onSwiped(),
      child: _SnackSurface(
        radius: radius,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Row(
            mainAxisSize: isPhone ? MainAxisSize.max : MainAxisSize.min,
            spacing: 12,
            children: [
              if (busy case final busy?)
                ValueListenableBuilder<bool>(
                  valueListenable: busy,
                  builder: (context, working, _) => working
                      ? const SizedBox.square(dimension: 18, child: LookSpinner())
                      : const SizedBox.shrink(),
                ),
              if (isPhone)
                Expanded(child: _MessageText(message: message, color: foregroundColor))
              else
                Flexible(child: _MessageText(message: message, color: foregroundColor)),
              if (showAction)
                LookButton(
                  role: LookRole.primary,
                  onTap: () {
                    onActionPressed!();
                    onDismiss();
                  },
                  child: Text(actionLabel!),
                ),
              if (showCloseButton && !showAction)
                // The theme's colours, so the look can mark it when the
                // remote lands on it (a pinned colour vanished on a lit fill).
                LookCloseButton(onTap: onDismiss),
            ],
          ),
        ),
      ),
    );
    if (!tapToDismiss) return card;
    // A pointer's tap only: nothing here takes the selection, so a remote
    // never lands on a passing notice and is never held by one.
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onDismiss, child: card);
  }
}

class NotificationManagerInitializer extends StatelessWidget {
  final Widget child;

  const NotificationManagerInitializer({
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) {
        FladderSnack.setContext(context);
      }
    });

    return child;
  }
}

/// The snack's card: the raised surface with its outline in classic, and the
/// look's panel - frosted glass, a plain spotlight surface - in the others,
/// the same as the dialogs and sheets. [radius] is its corners in every look;
/// its fill is the look's own (the panel's, classic's raised surface).
class _SnackSurface extends StatelessWidget {
  const _SnackSurface({required this.radius, required this.child});

  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shadow = [
      BoxShadow(
        color: Colors.black.withAlpha(60),
        blurRadius: 18,
        offset: const Offset(0, 6),
      ),
    ];
    final look = ButtonLookData.of(context).look;
    if (look == ButtonLook.classic) {
      return Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: radius,
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
          boxShadow: shadow,
        ),
        child: child,
      );
    }
    // Over the player the snack sits above playing video, in the navigator's
    // overlay outside the player's own no-frost zone: frosted there, the blur
    // ran again with every frame for as long as the snack stayed (up to 8 s
    // for the subtitle ones). It takes the see-through pane instead.
    final overVideo = ProviderScope.containerOf(context, listen: false).read(isVideoPlayerRouteOpenProvider);
    // A shadow under frosted glass only shows through it as a dark slab.
    if (look == ButtonLook.glass) return LookPanel(radius: radius, blur: !overVideo, child: child);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: shadow),
      child: LookPanel(radius: radius, child: child),
    );
  }
}

class _MessageText extends StatelessWidget {
  const _MessageText({required this.message, required this.color});

  final ValueListenable<String> message;
  final Color color;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: message,
        builder: (context, text, _) => Text(
          text,
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500, color: color),
        ),
      );
}

/// The notice [FladderSnack.countdown] puts up: the snack's card, larger, at
/// the bottom centre, with the time left as a bar under the text.
class _CountdownNotice extends StatefulWidget {
  const _CountdownNotice({required this.icon, required this.message, required this.duration, super.key});

  final IconData icon;
  final ValueListenable<String> message;
  final Duration duration;

  @override
  State<_CountdownNotice> createState() => _CountdownNoticeState();
}

class _CountdownNoticeState extends State<_CountdownNotice> with TickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 200))..forward();

  /// From full to empty over the notice's time.
  late final _left = AnimationController(vsync: this, duration: widget.duration, value: 1)..reverse();

  Future<void> dismiss() async {
    if (!mounted) return;
    _left.stop();
    await _fade.reverse();
  }

  @override
  void dispose() {
    _fade.dispose();
    _left.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final style = theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w500, color: scheme.onSurface);
    return Positioned(
      left: 0,
      right: 0,
      // Well clear of the overscan a television may crop.
      bottom: MediaQuery.paddingOf(context).bottom + screen.height * 0.07,
      child: IgnorePointer(
        child: ExcludeFocus(
          child: FadeTransition(
            opacity: CurvedAnimation(parent: _fade, curve: Curves.easeOut),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: math.max(screen.width * 0.6, 320)),
                child: _SnackSurface(
                  radius: BorderRadius.circular(32),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 22, 32, 22),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 20,
                      children: [
                        Icon(widget.icon, size: 36, color: scheme.primary),
                        Flexible(
                          child: IntrinsicWidth(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 14,
                              children: [
                                ValueListenableBuilder<String>(
                                  valueListenable: widget.message,
                                  builder: (context, text, _) => Text(text, style: style),
                                ),
                                AnimatedBuilder(
                                  animation: _left,
                                  builder: (context, _) => LinearProgressIndicator(
                                    value: _left.value,
                                    minHeight: 4,
                                    borderRadius: BorderRadius.circular(2),
                                    color: scheme.primary,
                                    backgroundColor: scheme.onSurface.withValues(alpha: 0.15),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A notice from [FladderSnack.show] or [FladderSnack.showLive], to change
/// and take down.
class FladderSnackHandle {
  FladderSnackHandle._(this._message, this._close);

  final ValueNotifier<String> _message;
  final VoidCallback _close;
  bool _open = true;

  /// Whether the notice is still up: not closed, timed out or swiped away.
  bool get isOpen => _open;

  /// What the notice says now.
  set message(String value) => _message.value = value;

  /// Takes the notice down.
  void close() => _close();
}

/// A notice from [FladderSnack.progress], for the work it stands for to move
/// along and end.
class FladderSnackProgress {
  FladderSnackProgress._(this._message, this._busy, this._close);

  final ValueNotifier<String> _message;
  final ValueNotifier<bool> _busy;
  final VoidCallback _close;
  Timer? _closing;

  /// What is happening now.
  set message(String value) => _message.value = value;

  /// The work is over: [message] in place of the spinner for a few seconds.
  void done(String message, {Duration duration = const Duration(seconds: 5)}) {
    _busy.value = false;
    _message.value = message;
    _closing?.cancel();
    _closing = Timer(duration, close);
  }

  /// Takes the notice down at once.
  void close() {
    _closing?.cancel();
    _close();
  }
}
