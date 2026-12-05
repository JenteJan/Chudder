import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/theme.dart';

/// The system's Chinese fonts behind every text style, on the platforms whose
/// own fallback needs the hint.
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('Windows text falls back to Microsoft YaHei', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final theme = FladderTheme.withCjkFontFallback(ThemeData());
    expect(theme.textTheme.bodyMedium?.fontFamilyFallback, ['Microsoft YaHei']);
    expect(theme.primaryTextTheme.titleLarge?.fontFamilyFallback, [
      'Microsoft YaHei',
    ]);
  });

  test('Apple text falls back to PingFang', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final theme = FladderTheme.withCjkFontFallback(ThemeData());
    expect(
      theme.textTheme.bodyMedium?.fontFamilyFallback,
      contains('PingFang SC'),
    );
  });

  test('Linux is left to fontconfig', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final base = ThemeData();
    expect(identical(FladderTheme.withCjkFontFallback(base), base), isTrue);
  });
}
