import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/bootstrap/app_bootstrap.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/incognito_mode_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/debug_banner.dart';
import 'package:chudder/util/input_detector.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/util/resolution_checker.dart';

enum InputDevice {
  touch,
  pointer,
  dPad,
}

/// What the arrows and OK came from, once a pad has been used: a keyboard's
/// keys, which can type, or a controller or a remote, which cannot. See
/// PadKeys in util/on_screen_keyboard_policy.dart.
enum PadSource { keyboard, controller }

enum ViewSize {
  phone,
  tablet,
  desktop,
  television;

  const ViewSize();

  String label(BuildContext context) => switch (this) {
        ViewSize.phone => context.localized.phone,
        ViewSize.tablet => context.localized.tablet,
        ViewSize.desktop => context.localized.desktop,
        ViewSize.television => context.localized.television,
      };

  bool operator >(ViewSize other) => index > other.index;
  bool operator >=(ViewSize other) => index >= other.index;
  bool operator <(ViewSize other) => index < other.index;
  bool operator <=(ViewSize other) => index <= other.index;
}

enum LayoutMode {
  single,
  dual;

  const LayoutMode();

  String label(BuildContext context) => switch (this) {
        LayoutMode.single => context.localized.layoutModeSingle,
        LayoutMode.dual => context.localized.layoutModeDual,
      };

  bool operator >(ViewSize other) => index > other.index;
  bool operator >=(ViewSize other) => index >= other.index;
  bool operator <(ViewSize other) => index < other.index;
  bool operator <=(ViewSize other) => index <= other.index;
}

class AdaptiveLayout extends InheritedWidget {
  final AdaptiveLayoutModel data;

  const AdaptiveLayout({
    super.key,
    required this.data,
    required super.child,
  });

  static AdaptiveLayoutModel of(BuildContext context) {
    final inherited = context.dependOnInheritedWidgetOfExactType<AdaptiveLayout>();
    assert(inherited != null, 'No AdaptiveLayout found in context');
    return inherited!.data;
  }

  static AdaptiveLayout? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AdaptiveLayout>();
  }

  static ViewSize layoutOf(BuildContext context) {
    final AdaptiveLayout? result = maybeOf(context);
    return result!.data.viewSize;
  }

  static PosterDefaults poster(BuildContext context) {
    final AdaptiveLayout? result = maybeOf(context);
    return result!.data.posterDefaults;
  }

  static ScrollController scrollOf(BuildContext context, HomeTabs tab) {
    final AdaptiveLayout? result = maybeOf(context);
    return result?.data.controller[tab] ?? ScrollController();
  }

  static bool isDesktop(BuildContext context) {
    final AdaptiveLayout? result = maybeOf(context);
    return result?.data.isDesktop ?? false;
  }

  static EdgeInsets adaptivePadding(BuildContext context, {double horizontalPadding = 12}) {
    final viewPadding = MediaQuery.paddingOf(context);
    final textDirection = Directionality.of(context);
    final directionalPadding = EdgeInsetsDirectional.only(
      start: AdaptiveLayout.of(context).sideBarWidth + horizontalPadding,
      end: horizontalPadding,
    ).resolve(textDirection);

    // Keep system safe-area insets physical; only app layout spacing should be directional.
    return EdgeInsets.only(
      left: viewPadding.left + directionalPadding.left,
      right: viewPadding.right + directionalPadding.right,
    );
  }

  static LayoutMode layoutModeOf(BuildContext context) => maybeOf(context)!.data.layoutMode;
  static ViewSize viewSizeOf(BuildContext context) => maybeOf(context)!.data.viewSize;

  /// What is in the user's hand this minute: a pad (a remote, or a desktop's
  /// arrow keys), a pointer or a finger. Changes as the user does. For "is
  /// this a television", ask [televisionOf]: a desktop that has been steered
  /// with the arrows is still a desk.
  static InputDevice inputDeviceOf(BuildContext context) => maybeOf(context)!.data.inputDevice;

  /// Whether the app runs as a television - a lean-back device, or a computer
  /// started as a media centre (--htpc) - whatever is in the user's hand.
  ///
  /// The one answer to "is this the sofa": no small player to minimise into,
  /// title-safe insets, the artwork's own play button, the app's own
  /// keyboard. Not [inputDeviceOf] being a pad: the arrow keys on a desktop
  /// made it a television in a dozen places, and Esc closed the film there.
  static bool televisionOf(BuildContext context) => maybeOf(context)?.data.television ?? false;

  /// What the last pad input came from, for the few that ask; only they are
  /// built again when it changes. See [AdaptiveLayoutModel.padSource].
  static PadSource? padSourceOf(BuildContext context) {
    final pad = context.dependOnInheritedWidgetOfExactType<_PadInHand>();
    return pad != null ? pad.source : maybeOf(context)?.data.padSource;
  }

  @override
  bool updateShouldNotify(AdaptiveLayout oldWidget) => data != oldWidget.data;
}

/// See [AdaptiveLayout.padSourceOf].
class _PadInHand extends InheritedWidget {
  const _PadInHand({required this.source, required super.child});

  final PadSource? source;

  @override
  bool updateShouldNotify(_PadInHand oldWidget) => source != oldWidget.source;
}

const defaultTitleBarHeight = 35.0;

class AdaptiveLayoutBuilder extends ConsumerStatefulWidget {
  final AdaptiveLayoutModel? adaptiveLayout;
  final Widget Function(BuildContext context) child;
  const AdaptiveLayoutBuilder({
    this.adaptiveLayout,
    required this.child,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _AdaptiveLayoutBuilderState();
}

class _AdaptiveLayoutBuilderState extends ConsumerState<AdaptiveLayoutBuilder> {
  List<LayoutPoints> layoutPoints = [
    LayoutPoints(start: 0, end: 599, type: ViewSize.phone),
    LayoutPoints(start: 600, end: 1919, type: ViewSize.tablet),
    LayoutPoints(start: 1920, end: 2560, type: ViewSize.desktop),
    LayoutPoints(start: 2561, end: double.infinity, type: ViewSize.television),
  ];
  late ViewSize viewSize = ViewSize.tablet;
  late LayoutMode layoutMode = LayoutMode.single;
  late TargetPlatform currentPlatform = defaultTargetPlatform;

  final Map<HomeTabs, ScrollController> scrollControllers = {
    for (var item in HomeTabs.values) item: ScrollController(),
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      checkLeanBackMode();
    });
  }

  Future<void> checkLeanBackMode() async {
    final currentArgs = ref.read(argumentsStateProvider);
    final isForced = ref.read(clientSettingsProvider).forceLeanBackMode;

    bool shouldEnable = currentArgs.leanBackMode || isForced;

    if (!shouldEnable && defaultTargetPlatform == TargetPlatform.android) {
      shouldEnable = await resolveLeanBackEnabled();
    }

    if (!shouldEnable) return;

    leanBackMode = true;
    // As main() does when it knows from the start (see there).
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;

    if (!currentArgs.leanBackMode) {
      ref.read(argumentsStateProvider.notifier).update((state) => state.copyWith(leanBackMode: true));
    }

    if (!isForced) {
      ref.read(clientSettingsProvider.notifier).setForceLeanBackMode(true);
    }
  }

  @override
  void didChangeDependencies() {
    calculateLayout();
    calculateSize();
    super.didChangeDependencies();
  }

  bool get isDesktop {
    if (kIsWeb) return false;
    return [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ].contains(currentPlatform);
  }

  void calculateLayout() {
    ViewSize? newType;
    for (var element in layoutPoints) {
      if (MediaQuery.sizeOf(context).width > element.start && MediaQuery.sizeOf(context).width < element.end) {
        newType = element.type;
      }
    }
    viewSize = newType ?? ViewSize.tablet;
  }

  void calculateSize() {
    LayoutMode newSize;
    if (MediaQuery.sizeOf(context).width > 0 && MediaQuery.sizeOf(context).width < 960) {
      newSize = LayoutMode.single;
    } else {
      newSize = LayoutMode.dual;
    }
    layoutMode = newSize;
  }

  @override
  Widget build(BuildContext context) {
    // Two flags, not the whole arguments object: this sits above every page,
    // and a change to any other argument rebuilt all of them.
    final (htpcMode, isAndroidTV) =
        ref.watch(argumentsStateProvider.select((value) => (value.htpcMode, value.leanBackMode)));
    final television = ref.watch(televisionProvider);
    // The window's size decides, except in HTPC mode, which is a television
    // whatever the window.
    final selectedViewSize = htpcMode ? ViewSize.television : viewSize;
    final selectedLayoutMode = htpcMode ? LayoutMode.dual : layoutMode;

    final posterDefaults = const PosterDefaults(size: 350, ratio: 0.55);

    final currentLayout = widget.adaptiveLayout ??
        AdaptiveLayoutModel(
          viewSize: selectedViewSize,
          layoutMode: selectedLayoutMode,
          inputDevice: InputDevice.pointer,
          platform: currentPlatform,
          isDesktop: isDesktop,
          sideBarWidth: 0,
          topBarHeight: 0,
          controller: scrollControllers,
          posterDefaults: posterDefaults,
          statusBarHeight: MediaQuery.paddingOf(context).top,
        );

    final mediaQuery = MediaQuery.of(context);

    final useAdditionalPadding = isDesktop || kIsWeb || isAndroidTV;

    final isOffline = ref.watch(offlineStateProvider);
    final isIncognitoMode = ref.watch(incognitoProvider);

    final hasStatusBanner = isOffline || isIncognitoMode;

    final statusBarHeight = mediaQuery.padding.top;

    final bannerHeight = hasStatusBanner ? 32.0 : 0.0;

    final topPadding = isAndroidTV
        ? hasStatusBanner
            ? 21.0
            : 4.0
        : kIsWeb
            ? 12.0 + bannerHeight
            : defaultTitleBarHeight;

    return InputDetector(
      isDesktop: isDesktop,
      htpcMode: htpcMode,
      child: (input, pad) => MediaQuery(
        data: mediaQuery.copyWith(
          navigationMode: input == InputDevice.dPad ? NavigationMode.directional : NavigationMode.traditional,
          padding: (useAdditionalPadding
              ? EdgeInsets.only(top: topPadding, bottom: 16)
              : mediaQuery.padding.copyWith(
                  top: defaultTargetPlatform == TargetPlatform.iOS
                      ? math.max(24, bannerHeight + statusBarHeight)
                      : bannerHeight + statusBarHeight,
                )),
          viewPadding: useAdditionalPadding
              ? EdgeInsets.only(top: topPadding, bottom: 16)
              : mediaQuery.viewPadding.copyWith(top: mediaQuery.viewPadding.top + bannerHeight),
        ),
        child: AdaptiveLayout(
          data: currentLayout.copyWith(
            viewSize: selectedViewSize,
            layoutMode: selectedLayoutMode,
            inputDevice: input,
            padSource: pad,
            television: television,
            platform: currentPlatform,
            isDesktop: isDesktop,
            controller: scrollControllers,
            posterDefaults: posterDefaults,
          ),
          child: _PadInHand(
            source: pad,
            child: Builder(
              builder: (context) => isDesktop
                  ? ResolutionChecker(
                      child: widget.adaptiveLayout == null
                          ? DebugBanner(child: widget.child(context))
                          : widget.child(context),
                    )
                  : widget.adaptiveLayout == null
                      ? DebugBanner(child: widget.child(context))
                      : widget.child(context),
            ),
          ),
        ),
      ),
    );
  }
}
