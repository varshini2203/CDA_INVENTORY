// lib/widgets/common/light_date_picker.dart
//
// Shared date helpers used by "Billing Date" (New Products) and
// "Invoice Date" (Sales Invoice):
//   • showLightDatePicker  -> calendar with a clean LIGHT theme (white body,
//                             dark dates, green selected day) so it stays
//                             readable even when the app theme is dark.
//   • DmyDateFormatter     -> auto-adds the separator while typing
//                             (11122026 -> 11/12/2026 or 11-12-2026).
//   • formatDmy / parseDmy -> DateTime <-> "DD/MM/YYYY" text.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const Color _kHeader = Color(0xFF0D1B4B);
const Color _kGreen = Color(0xFF00A884);
const Color _kText = Color(0xFF1A1A2E);

/// "11/12/2026" (or with [sep] = '-' -> "11-12-2026").
String formatDmy(DateTime d, {String sep = '/'}) =>
    '${d.day.toString().padLeft(2, '0')}$sep'
        '${d.month.toString().padLeft(2, '0')}$sep'
        '${d.year}';

/// Reads "11/12/2026", "11-12-2026" or "11.12.2026". null when not a real date.
DateTime? parseDmy(String text) {
  final m = RegExp(r'^(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4})$')
      .firstMatch(text.trim());
  if (m == null) return null;
  final d = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final y = int.parse(m.group(3)!);
  if (mo < 1 || mo > 12 || d < 1 || y < 2000 || y > 2100) return null;
  final dt = DateTime(y, mo, d);
  // Rejects 31/02/2026 etc. (DateTime would roll it into March).
  if (dt.day != d || dt.month != mo) return null;
  return dt;
}

/// Puts the separator in automatically while typing.
class DmyDateFormatter extends TextInputFormatter {
  DmyDateFormatter({this.sep = '/'});
  final String sep;

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    // Let backspace work normally.
    if (newValue.text.length < oldValue.text.length) return newValue;

    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    final b = StringBuffer();
    for (var i = 0; i < digits.length && i < 8; i++) {
      if (i == 2 || i == 4) b.write(sep);
      b.write(digits[i]);
    }
    final text = b.toString();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Input formatters for a DD/MM/YYYY text field.
List<TextInputFormatter> dmyInputFormatters({String sep = '/'}) => [
  FilteringTextInputFormatter.allow(RegExp(r'[0-9/\-.]')),
  LengthLimitingTextInputFormatter(10),
  DmyDateFormatter(sep: sep),
];

WidgetStateProperty<Color?> _sel(Color selected, Color normal,
    {Color? disabled}) =>
    WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.selected)) return selected;
      if (disabled != null && states.contains(WidgetState.disabled)) {
        return disabled;
      }
      return normal;
    });

/// Light, readable calendar.
Future<DateTime?> showLightDatePicker({
  required BuildContext context,
  required DateTime initialDate,
  DateTime? firstDate,
  DateTime? lastDate,
  String helpText = 'Select Date',
}) {
  final first = firstDate ?? DateTime(2000);
  final last = lastDate ?? DateTime(2100);
  var initial = initialDate;
  if (initial.isBefore(first)) initial = first;
  if (initial.isAfter(last)) initial = last;

  return showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: first,
    lastDate: last,
    helpText: helpText,
    builder: (ctx, child) => Theme(
      data: ThemeData.light(useMaterial3: true).copyWith(
        colorScheme: const ColorScheme.light(
          primary: _kHeader,
          onPrimary: Colors.white,
          secondary: _kGreen,
          surface: Colors.white,
          onSurface: _kText,
        ),
        datePickerTheme: DatePickerThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          headerBackgroundColor: _kHeader,
          headerForegroundColor: Colors.white,
          dividerColor: Colors.grey.shade300,
          shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          weekdayStyle: const TextStyle(
              color: Color(0xFF475569), fontWeight: FontWeight.w700),
          dayStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          dayForegroundColor:
          _sel(Colors.white, _kText, disabled: Colors.grey.shade400),
          dayBackgroundColor: _sel(_kGreen, Colors.transparent),
          todayForegroundColor: _sel(Colors.white, _kGreen),
          todayBackgroundColor: _sel(_kGreen, Colors.transparent),
          todayBorder: const BorderSide(color: _kGreen, width: 1.5),
          yearForegroundColor: _sel(Colors.white, _kText),
          yearBackgroundColor: _sel(_kGreen, Colors.transparent),
          cancelButtonStyle:
          TextButton.styleFrom(foregroundColor: Colors.grey.shade700),
          confirmButtonStyle: TextButton.styleFrom(
              foregroundColor: _kGreen,
              textStyle: const TextStyle(fontWeight: FontWeight.w800)),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: _kGreen),
        ),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          labelStyle: TextStyle(color: Color(0xFF475569)),
        ),
      ),
      child: child!,
    ),
  );
}