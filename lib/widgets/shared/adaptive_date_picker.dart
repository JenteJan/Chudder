import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

/// The range a date can be picked in: a release, a birthday, a premiere.
final DateTime adaptiveDatePickerFirst = DateTime(1900);
final DateTime adaptiveDatePickerLast = DateTime(2100, 12, 31);

/// Picks a date: the Cupertino wheel in a sheet on iOS, Material's calendar
/// elsewhere. Null when nothing was picked.
Future<DateTime?> showAdaptiveDatePicker(
  BuildContext context, {
  DateTime? initialDateTime,
}) async {
  final ThemeData theme = Theme.of(context);
  // Held inside the range: a date outside it is an assertion in both pickers.
  final initial = _clamp(initialDateTime ?? DateTime.now());
  if (theme.platform == TargetPlatform.iOS) {
    return _buildCupertinoDatePicker(context, initialDateTime: initial);
  } else {
    return _buildMaterialDatePicker(context, initialDateTime: initial);
  }
}

DateTime _clamp(DateTime date) {
  if (date.isBefore(adaptiveDatePickerFirst)) return adaptiveDatePickerFirst;
  if (date.isAfter(adaptiveDatePickerLast)) return adaptiveDatePickerLast;
  return date;
}

Future<DateTime?> _buildCupertinoDatePicker(
  BuildContext context, {
  required DateTime initialDateTime,
}) async {
  DateTime? newDate;
  // Waits for the sheet to close: the wheel reports as it turns, and the
  // date is only there once the sheet is gone. Returned before, it was
  // always null.
  await showLookModalBottomSheet<void>(
    context: context,
    builder: (BuildContext sheetContext) {
      return LookSheet(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height / 3,
          child: CupertinoDatePicker(
            mode: CupertinoDatePickerMode.date,
            onDateTimeChanged: (value) => newDate = value,
            initialDateTime: initialDateTime,
            minimumDate: adaptiveDatePickerFirst,
            maximumDate: adaptiveDatePickerLast,
            dateOrder: DatePickerDateOrder.ymd,
          ),
        ),
      );
    },
  );
  return newDate;
}

Future<DateTime?> _buildMaterialDatePicker(
  BuildContext context, {
  required DateTime initialDateTime,
}) {
  return showDatePicker(
    context: context,
    initialDate: initialDateTime,
    firstDate: adaptiveDatePickerFirst,
    lastDate: adaptiveDatePickerLast,
  );
}
