import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/subtitle_settings_model.dart';

void main() {
  test('the outline and shadow follow the size the letters are drawn at', () {
    const settings = SubtitleSettingsModel();
    final desktop = settings.edgeStyle(60);
    final television = settings.edgeStyle(30);
    expect(television.fontSize, 30);
    expect(television.foreground!.strokeWidth, desktop.foreground!.strokeWidth / 2);
    expect(television.shadows!.single.blurRadius, desktop.shadows!.single.blurRadius / 2);
  });

  test('the default edges are light: a thin outline and one small shadow', () {
    final edges = const SubtitleSettingsModel().edgeStyle(60);
    expect(edges.foreground!.strokeWidth, 4);
    expect(edges.shadows, hasLength(1));
    expect(edges.shadows!.single.blurRadius, lessThanOrEqualTo(4));
  });

  test('settings still on the old heavy defaults take the new ones', () {
    final old = SubtitleSettingsModel.fromMap({'fontSize': 52.0, 'outlineSize': 4.0, 'shadow': 0.5});
    expect(old.outlineSize, const SubtitleSettingsModel().outlineSize);
    expect(old.shadow, const SubtitleSettingsModel().shadow);
    expect(old.fontSize, 52, reason: 'the rest is kept');
  });

  test('edges someone chose are kept', () {
    final chosen = SubtitleSettingsModel.fromMap({'outlineSize': 4.0, 'shadow': 0.8});
    expect(chosen.outlineSize, 4);
    expect(chosen.shadow, 0.8);
    final thick = SubtitleSettingsModel.fromMap({'outlineSize': 9.0, 'shadow': 0.5});
    expect(thick.outlineSize, 9);
    expect(thick.shadow, 0.5);
    expect(SubtitleSettingsModel.fromMap({'color': null}).color, Colors.white);
  });
}
