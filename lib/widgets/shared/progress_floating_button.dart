import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/simple_duration_picker.dart';
import 'package:chudder/widgets/shared/look_button.dart';

bool get _isDesktop {
  if (kIsWeb) return false;
  return [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
  ].contains(defaultTargetPlatform);
}

class RestartableTimerController {
  RestartableTimer? _timer;
  late Duration _duration = const Duration(seconds: 1);
  late Function()? _onTimeout;

  late Duration _timeLeft = _duration;
  set setTimeLeft(Duration value) {
    _timeLeftController.add(value);
    _timeLeft = value;
  }

  final StreamController<Duration> _timeLeftController = StreamController<Duration>.broadcast();
  final StreamController<bool> _isActiveController = StreamController<bool>.broadcast();

  /// Whether a running countdown keeps the screen on. Not over a film: the
  /// player holds the same lock, and a countdown that let go of it when it was
  /// closed left the screen to go dark in the middle of the film.
  final bool keepsScreenOn;

  RestartableTimerController(Duration duration, {Function()? onTimeout, this.keepsScreenOn = true}) {
    _duration = duration;
    _onTimeout = onTimeout;
  }

  /// How often the time left is told: often enough that the ring round the
  /// button, some 140 pixels long, moves on by about half a pixel. Each step
  /// draws the screen again.
  Duration get _step => Duration(milliseconds: (_duration.inMilliseconds ~/ 300).clamp(32, 100));

  void playPause() {
    if (_timer?.isActive == true) {
      cancel();
    } else {
      play();
    }
  }

  void play() {
    _timer?.cancel();
    _timer = _startTimer();
    _isActiveController.add(_timer?.isActive ?? true);
  }

  RestartableTimer _startTimer() {
    if (keepsScreenOn && !_isDesktop) {
      WakelockPlus.enable();
    }
    final step = _step;
    return RestartableTimer(
      step,
      () {
        if (_timeLeft < step) {
          setTimeLeft = _duration;
          _onTimeout?.call();
        } else {
          setTimeLeft = _timeLeft - step;
        }
        _timer?.reset();
      },
    );
  }

  bool get timerIsActive => _timer?.isActive ?? false;

  Stream<bool> get isActive => _isActiveController.stream;

  Stream<Duration> get timeLeft => _timeLeftController.stream;

  void setDuration(Duration value) {
    _duration = value;
    if (_timer?.isActive != true) return;
    _timer?.cancel();
    _timer = _startTimer();
  }

  void cancel() {
    if (keepsScreenOn && _timer?.isActive == true) {
      WakelockPlus.disable();
    }
    _timer?.cancel();
    _timer = null;
    _isActiveController.add(false);
  }

  void reset() {
    setTimeLeft = _duration;
    _timer?.reset();
  }

  void dispose() {
    if (keepsScreenOn && _timer?.isActive == true) {
      WakelockPlus.disable();
    }
    _timer?.cancel();
  }
}

class ProgressFloatingButton extends ConsumerStatefulWidget {
  final RestartableTimerController? controller;
  final Function()? onTimeOut;
  final Function(Duration? newDuration)? onLongPress;

  /// Whether it can be seen: faded out, the ring is not drawn for nobody.
  final bool visible;

  /// How the button in the ring is filled: quieter beside a main action.
  final LookRole role;

  /// The glyph that starts the count; the play wedge when left out.
  final Widget? startIcon;

  /// What a press does, said for whether it is counting now.
  final String Function(bool counting)? tooltip;
  const ProgressFloatingButton({
    this.controller,
    this.onTimeOut,
    this.onLongPress,
    this.visible = true,
    this.role = LookRole.primary,
    this.startIcon,
    this.tooltip,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ProgressFloatingButtonState();
}

class _ProgressFloatingButtonState extends ConsumerState<ProgressFloatingButton> {
  late RestartableTimerController timer;
  late bool isActive = false;

  List<StreamSubscription> subscriptions = [];

  @override
  void initState() {
    super.initState();
    timer = widget.controller ??
        RestartableTimerController(
          const Duration(seconds: 1),
          onTimeout: widget.onTimeOut ?? () {},
        );
    subscriptions.addAll([
      timer.timeLeft.listen((_) {
        if (widget.visible) setState(() {});
      }),
      timer.isActive.listen((event) => setState(() => isActive = event))
    ]);
  }

  @override
  void dispose() {
    timer.cancel();
    for (var element in subscriptions) {
      element.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTap: () {
        HapticFeedback.vibrate();
        setState(() {
          timer.reset();
        });
      },
      onLongPress: widget.onLongPress != null
          ? () async {
              HapticFeedback.vibrate();
              final newTimer =
                  await showSimpleDurationPicker(context: context, initialValue: timer._duration, showNever: false);
              widget.onLongPress?.call(newTimer);
              if (newTimer != null) {
                setState(() {
                  timer.setDuration(newTimer);
                });
              }
            }
          : null,
      child: _CountdownButton(
        fraction: timer._duration.inMilliseconds == 0 ? 0 : timer._timeLeft.inMilliseconds / timer._duration.inMilliseconds,
        counting: isActive,
        role: widget.role,
        startIcon: widget.startIcon,
        tooltip: widget.tooltip?.call(isActive),
        onTap: isActive ? timer.cancel : timer.play,
      ),
    );
  }
}

/// A round button in the chosen look with what is left of the countdown as a
/// ring round it. It was a square Material button inside a square progress
/// frame, which no other control in the app looked like.
class _CountdownButton extends StatelessWidget {
  const _CountdownButton({
    required this.fraction,
    required this.counting,
    required this.role,
    required this.startIcon,
    required this.tooltip,
    required this.onTap,
  });

  final double fraction;
  final bool counting;
  final LookRole role;
  final Widget? startIcon;
  final String? tooltip;
  final VoidCallback onTap;

  static const double size = 48;
  static const double ring = 3;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Only paint: the ring has nothing to press.
          IgnorePointer(
            child: CircularProgressIndicator(
              value: fraction.clamp(0.0, 1.0),
              strokeWidth: ring,
              strokeCap: StrokeCap.round,
              color: look.primaryFill,
              backgroundColor: look.primaryFill.withValues(alpha: 0.18),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(ring + 3),
            child: LookButton(
              role: role,
              tooltip: tooltip,
              radius: BorderRadius.circular(size),
              padding: EdgeInsets.zero,
              onTap: onTap,
              child: counting
                  ? const Icon(IconsaxPlusBold.pause, size: 20)
                  : startIcon ?? const ChudderPlayIcon(size: 20),
            ),
          ),
        ],
      ),
    );
  }
}

class CustomTrackShape extends RoundedRectSliderTrackShape {
  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight;
    final trackLeft = offset.dx;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight!) / 2;
    final trackWidth = parentBox.size.width;
    return Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight);
  }
}
