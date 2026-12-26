import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/screens/video_player/components/subtitle_lift.dart';
import 'package:chudder/util/color_extensions.dart';
import 'package:chudder/util/subtitle_font.dart';
import 'package:chudder/util/subtitle_position_calculator.dart';

class SubtitleSettingsModel {
  final double fontSize;
  final FontWeight fontWeight;
  final double verticalOffset;
  final Color color;
  final Color outlineColor;
  final double outlineSize;
  final Color backGroundColor;
  final double shadow;
  const SubtitleSettingsModel({
    this.fontSize = 60,
    this.fontWeight = FontWeight.normal,
    this.verticalOffset = 0.10,
    this.color = Colors.white,
    this.outlineColor = const Color.fromRGBO(0, 0, 0, 0.85),
    this.outlineSize = 2,
    this.backGroundColor = const Color.fromARGB(0, 0, 0, 0),
    this.shadow = 0.6,
  });

  /// The defaults before 2026-12: an outline of 4 and two wide blurred
  /// shadows, which testers found took up a lot of room around every line.
  /// Settings still holding exactly those take the lighter ones.
  static const _oldDefaultOutline = 4.0;
  static const _oldDefaultShadow = 0.5;

  SubtitleSettingsModel copyWith({
    double? fontSize,
    FontWeight? fontWeight,
    double? verticalOffset,
    Color? color,
    Color? outlineColor,
    double? outlineSize,
    Color? backGroundColor,
    double? shadow,
  }) {
    return SubtitleSettingsModel(
      fontSize: fontSize ?? this.fontSize,
      fontWeight: fontWeight ?? this.fontWeight,
      verticalOffset: verticalOffset ?? this.verticalOffset,
      color: color ?? this.color,
      outlineColor: outlineColor ?? this.outlineColor,
      outlineSize: outlineSize ?? this.outlineSize,
      backGroundColor: backGroundColor ?? this.backGroundColor,
      shadow: shadow ?? this.shadow,
    );
  }

  /// The outline and shadow under the letters, at the size they are drawn.
  ///
  /// Both follow [drawnSize], not the [fontSize] setting: the letters shrink
  /// with the screen, and edges that stayed put were twice as heavy on a
  /// television, where the letters are drawn at half the size.
  TextStyle edgeStyle(double drawnSize) {
    final scale = drawnSize / 60;
    return style.copyWith(
      fontSize: drawnSize,
      shadows: (shadow > 0.01)
          ? [
              Shadow(
                blurRadius: 3 * scale,
                offset: Offset(0, 1.5 * scale),
                color: Colors.black.withValues(alpha: shadow),
              ),
            ]
          : null,
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = outlineSize * (drawnSize / 30)
        ..color = outlineColor
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  TextStyle get style {
    return TextStyle(
      height: 1.4,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontFamily: subtitleFontFamily,
      letterSpacing: 0.0,
      wordSpacing: 0.0,
      color: color,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'fontSize': fontSize,
      'fontWeight': fontWeight.value,
      'verticalOffset': verticalOffset,
      'color': color.toMap,
      'outlineColor': outlineColor.toMap,
      'outlineSize': outlineSize,
      'backGroundColor': backGroundColor.toMap,
      'shadow': shadow,
    };
  }

  String toJson() => json.encode(toMap());

  factory SubtitleSettingsModel.fromJson(String source) => SubtitleSettingsModel.fromMap(json.decode(source));

  factory SubtitleSettingsModel.fromMap(Map<String, dynamic> map) {
    final untouchedEdges = map['outlineSize'] == _oldDefaultOutline && map['shadow'] == _oldDefaultShadow;
    if (untouchedEdges) map = {...map}..remove('outlineSize')..remove('shadow');
    return const SubtitleSettingsModel().copyWith(
      // The browser writes 60.0 as 60, which reads back as a whole number.
      fontSize: (map['fontSize'] as num?)?.toDouble(),
      fontWeight: FontWeight.values.firstWhereOrNull((element) => element.value == map['fontWeight'] as int?),
      verticalOffset: (map['verticalOffset'] as num?)?.toDouble(),
      color: colorFromJson(map['color']),
      outlineColor: colorFromJson(map['outlineColor']),
      outlineSize: (map['outlineSize'] as num?)?.toDouble(),
      backGroundColor: colorFromJson(map['backGroundColor']),
      shadow: (map['shadow'] as num?)?.toDouble(),
    );
  }

  @override
  String toString() {
    return 'SubtitleSettingsModel(fontSize: $fontSize, fontWeight: $fontWeight, verticalOffset: $verticalOffset, color: $color, outlineColor: $outlineColor, outlineSize: $outlineSize, backGroundColor: $backGroundColor, shadow: $shadow)';
  }

  @override
  bool operator ==(covariant SubtitleSettingsModel other) {
    if (identical(this, other)) return true;

    return other.fontSize == fontSize &&
        other.fontWeight == fontWeight &&
        other.verticalOffset == verticalOffset &&
        other.color == color &&
        other.outlineColor == outlineColor &&
        other.outlineSize == outlineSize &&
        other.backGroundColor == backGroundColor &&
        other.shadow == shadow;
  }

  @override
  int get hashCode {
    return fontSize.hashCode ^
        fontWeight.hashCode ^
        verticalOffset.hashCode ^
        color.hashCode ^
        outlineColor.hashCode ^
        outlineSize.hashCode ^
        backGroundColor.hashCode ^
        shadow.hashCode;
  }
}

class SubtitleText extends ConsumerWidget {
  final SubtitleSettingsModel subModel;
  final EdgeInsets padding;
  final String text;
  final double offset;

  /// How tall the player's controls stand over the bottom edge; 0 while they
  /// are away. The text moves up only as far as they would cover it.
  final double controlsHeight;
  const SubtitleText({
    required this.subModel,
    required this.padding,
    required this.offset,
    required this.text,
    this.controlsHeight = 0,
    super.key,
  });

  /// Around the text, so its bottom edge is this far above the screen's.
  static const double _inset = 16;

  static const kTextScaleFactorReferenceWidth = 1920.0;
  static const kTextScaleFactorReferenceHeight = 1080.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    loadSubtitleFont();
    final cameraArea = ref.watch(videoPlayerSettingsProvider.select((value) => value.usesCameraArea));
    final fontSize = ref.read(subtitleSettingsProvider.select((value) => value.fontSize));

    return Padding(
      padding: (cameraArea ? EdgeInsets.zero : EdgeInsets.only(left: padding.left, right: padding.right))
          .add(const EdgeInsets.all(_inset)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale((fontSize *
              math.sqrt(
                ((constraints.maxWidth * constraints.maxHeight) /
                        (kTextScaleFactorReferenceWidth * kTextScaleFactorReferenceHeight))
                    .clamp(0.0, 1.0),
              )));

          // Measured as drawn: at its size, wrapped to the width it gets.
          double getTextHeight(String text, TextStyle style) {
            final textPainter = TextPainter(
              text: TextSpan(text: text, style: style),
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              // The Text below scales by it as well.
              textScaler: MediaQuery.textScalerOf(context),
            )..layout(maxWidth: math.max(0.0, constraints.maxWidth - 32));
            final height = textPainter.height;
            textPainter.dispose();
            return height;
          }

          double availableHeight = constraints.maxHeight;

          final double safeAvailableHeight =
              availableHeight.isFinite ? availableHeight : MediaQuery.sizeOf(context).height;

          final double desiredPosition = (safeAvailableHeight * offset).clamp(0.0, double.infinity);

          double textHeight = getTextHeight(text, subModel.style.copyWith(fontSize: textScale));
          final double safeTextHeight = textHeight.isFinite ? textHeight : 0.0;

          final double maxPosition = math.max(0.0, safeAvailableHeight - safeTextHeight);

          double position =
              (desiredPosition - safeTextHeight / 2).isFinite ? (desiredPosition - safeTextHeight / 2) : 0.0;

          position = position.clamp(0.0, maxPosition);
          final lift = (position +
                      SubtitlePositionCalculator.liftForControls(
                        restBottom: position + _inset,
                        controlsHeight: controlsHeight,
                      ))
                  .clamp(0.0, maxPosition) -
              position;

          return Visibility(
            visible: text.isEmpty ? false : true,
            child: IgnorePointer(
              // Up with the controls at once, back down with their fade. Only
              // the move animates: the lines are laid out once, and a new
              // line simply takes the place the move has reached.
              child: SubtitleLift(
                lift: lift,
                builder: (context, lift, child) => Transform.translate(offset: Offset(0, -lift), child: child),
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    Positioned(
                      bottom: position,
                      child: Container(
                        constraints: BoxConstraints(maxWidth: constraints.maxWidth, maxHeight: constraints.maxHeight),
                        decoration: BoxDecoration(
                          color: subModel.backGroundColor,
                          borderRadius: BorderRadius.circular(clampDouble(textScale / 10, 2, 12)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            text,
                            style: subModel.edgeStyle(textScale),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: position,
                      child: Container(
                        constraints: BoxConstraints(maxWidth: constraints.maxWidth, maxHeight: constraints.maxHeight),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            text,
                            style: subModel.style.copyWith(fontSize: textScale),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    )
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
