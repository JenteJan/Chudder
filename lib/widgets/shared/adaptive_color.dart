import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// ignore: depend_on_referenced_packages
import 'package:material_color_utilities/material_color_utilities.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/themes_data.dart';

class AdaptiveColor extends ConsumerStatefulWidget {
  final Widget Function(ThemeData dark, ThemeData light) child;
  const AdaptiveColor({required this.child, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => AdaptiveColorState();
}

class AdaptiveColorState extends ConsumerState<AdaptiveColor> with WidgetsBindingObserver {
  /// Whether the system handed over colours of its own (Android 12 and on,
  /// a desktop's accent). Where it does not - iOS, older Android, the web -
  /// "dynamic" is the app's default colour, and the settings say so.
  static final systemColors = ValueNotifier<bool>(false);

  ColorScheme? _light;
  ColorScheme? _dark;

  // The type DynamicColorPlugin.getCorePalette hands out; material_color_utilities
  // has deprecated it, dynamic_color has not moved yet.
  // ignore: deprecated_member_use
  CorePalette? _corePalette;

  /// The last pair built, with what it was built from.
  ///
  /// Building a theme is six seed-colour schemes, each a tone-mapping pass
  /// through HCT space, and they were built on every rebuild of this widget
  /// whether or not anything they depend on had changed.
  (Object, ThemeData, ThemeData)? _built;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startFromLastTime();
    _fetchColors();
  }

  SharedHelper get _kept => SharedHelper(sharedPreferences: ref.read(sharedPreferencesProvider));

  /// The system answers after the first frame, which was drawn in the default
  /// colours and then faded into its own at every start. It starts in the ones
  /// of last time; [_fetchColors] sees to a wallpaper changed since.
  void _startFromLastTime() {
    try {
      final colors = _kept.systemPalette;
      // ignore: deprecated_member_use
      if (colors != null) _useSystemPalette(CorePalette.fromList(colors));
    } catch (error) {
      if (kDebugMode) debugPrint('dynamic_color: No colours from last time: $error');
    }
  }

  // ignore: deprecated_member_use
  void _useSystemPalette(CorePalette palette) {
    _light = palette.toColorScheme(brightness: Brightness.light);
    _dark = palette.toColorScheme(brightness: Brightness.dark);
    _corePalette = palette;
    systemColors.value = true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _fetchColors();
    }
  }

  Future<void> _fetchColors() async {
    try {
      final corePalette = await DynamicColorPlugin.getCorePalette();
      if (corePalette == _corePalette) {
        return;
      }
      if (!mounted) return;
      if (corePalette != null) {
        setState(() => _useSystemPalette(corePalette));
        // ignore: deprecated_member_use
        _kept.systemPalette = corePalette.asList();
        return;
      }
      // Colours from last time, and a system that has none any more.
      _kept.systemPalette = null;
      systemColors.value = false;
      setState(() => _corePalette = _light = _dark = null);
    } on PlatformException {
      if (kDebugMode) debugPrint('dynamic_color: Failed to obtain core palette.');
    }

    try {
      final accentColor = await DynamicColorPlugin.getAccentColor();
      if (accentColor != null && mounted) {
        systemColors.value = true;
        setState(() {
          _light = ColorScheme.fromSeed(seedColor: accentColor, brightness: Brightness.light);
          _dark = ColorScheme.fromSeed(seedColor: accentColor, brightness: Brightness.dark);
        });
        return;
      }
    } on PlatformException {
      if (kDebugMode) debugPrint('dynamic_color: Failed to obtain accent color.');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Linux and the web keep the base fonts: the Chinese-font helper probes
    // the filesystem for system fonts, which the browser cannot do.
    final themeColor = ref.watch(clientSettingsProvider.select((value) => value.themeColor));
    final schemeVariant = ref.watch(clientSettingsProvider.select((value) => value.schemeVariant));
    final singleColor = ref.watch(clientSettingsProvider.select((value) => value.singleColorTheme));
    // Only a chosen preset carries a second colour; a scheme handed to us by
    // the system is whatever the system decided it is.
    final accent = themeColor?.accentFor(singleColor: singleColor);
    final look = ref.watch(clientSettingsProvider.select((value) => value.buttonLook));

    // The system's colours only where they are used: with a preset chosen,
    // their arrival made the same two themes again.
    final system = themeColor == null ? (_light, _dark) : null;
    final key = (themeColor, schemeVariant, singleColor, system, look);
    final built = _built;
    final ThemeData lightTheme;
    final ThemeData darkTheme;
    if (built != null && built.$1 == key) {
      lightTheme = built.$2;
      darkTheme = built.$3;
    } else {
      final baseLightTheme = themeColor == null
          ? FladderTheme.theme(_light ?? FladderTheme.defaultScheme(Brightness.light), schemeVariant, look: look)
          : FladderTheme.theme(themeColor.schemeLight, schemeVariant, accent: accent, look: look);

      final baseDarkTheme = themeColor == null
          ? FladderTheme.theme(_dark ?? FladderTheme.defaultScheme(Brightness.dark), schemeVariant, look: look)
          : FladderTheme.theme(themeColor.schemeDark, schemeVariant, accent: accent, look: look);

      lightTheme = FladderTheme.withCjkFontFallback(baseLightTheme);
      darkTheme = FladderTheme.withCjkFontFallback(baseDarkTheme);
      _built = (key, lightTheme, darkTheme);
    }

    return ThemesData(
      light: lightTheme,
      dark: darkTheme,
      child: widget.child(darkTheme, lightTheme),
    );
  }
}
