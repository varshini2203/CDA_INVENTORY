// lib/widgets/reports/simple_date_picker.dart
//
// Simple, reliable date picker for the report pages:
//
//   FROM DATE
//   [◀]  [ December ▾ ]  [ 2026 ▾ ]  [▶]
//    S  M  T  W  T  F  S
//          1  2  3  4  5
//    6  7  8 …
//   [Today]                       [Cancel] [OK]
//
// Month and Year can be changed straight from the dropdowns or the arrows
// (the Flutter calendar's month paging did not work on the web page).

import 'package:flutter/material.dart';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

Future<DateTime?> pickReportDate(
    BuildContext context, {
      required DateTime initial,
      DateTime? first,
      DateTime? last,
      String title = 'SELECT DATE',
    }) {
  final f = first ?? DateTime(2000, 1, 1);
  final l = last ?? DateTime(DateTime.now().year + 2, 12, 31);
  var init = DateTime(initial.year, initial.month, initial.day);
  if (init.isBefore(f)) init = f;
  if (init.isAfter(l)) init = l;
  return showDialog<DateTime>(
    context: context,
    builder: (_) => _PickerDialog(initial: init, first: f, last: l, title: title),
  );
}

class _PickerDialog extends StatefulWidget {
  final DateTime initial, first, last;
  final String title;
  const _PickerDialog({required this.initial, required this.first, required this.last, required this.title});

  @override
  State<_PickerDialog> createState() => _PickerDialogState();
}

class _PickerDialogState extends State<_PickerDialog> {
  static const kBlue = Color(0xFF2F6FE4);
  static const kText = Color(0xFF111827);
  static const kSub = Color(0xFF6B7280);

  late DateTime _sel = widget.initial;
  late int _year = widget.initial.year;
  late int _month = widget.initial.month;

  bool _ok(DateTime d) => !d.isBefore(widget.first) && !d.isAfter(widget.last);

  void _shift(int by) {
    var m = _month + by, y = _year;
    while (m < 1) {
      m += 12;
      y--;
    }
    while (m > 12) {
      m -= 12;
      y++;
    }
    if (y < widget.first.year || y > widget.last.year) return;
    setState(() {
      _month = m;
      _year = y;
    });
  }

  void _setMonthYear(int m, int y) {
    setState(() {
      _month = m;
      _year = y;
      // keep the same day in the new month when possible
      final days = DateTime(y, m + 1, 0).day;
      final d = DateTime(y, m, _sel.day > days ? days : _sel.day);
      if (_ok(d)) _sel = d;
    });
  }

  Widget _drop<T>(T value, List<T> items, String Function(T) label, ValueChanged<T> onChanged, double width) =>
      Container(
        width: width,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(border: Border.all(color: const Color(0xFFD1D5DB)), borderRadius: BorderRadius.circular(6)),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            menuMaxHeight: 320,
            dropdownColor: Colors.white,
            style: const TextStyle(fontSize: 14, color: kText, fontWeight: FontWeight.w600),
            items: [for (final i in items) DropdownMenuItem<T>(value: i, child: Text(label(i)))],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final firstDay = DateTime(_year, _month, 1);
    final lead = firstDay.weekday % 7; // Sunday first
    final days = DateTime(_year, _month + 1, 0).day;
    final today = DateTime.now();
    final years = [for (var y = widget.first.year; y <= widget.last.year; y++) y];

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: SizedBox(
        width: 360,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title, style: const TextStyle(fontSize: 12, color: kSub, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
            const SizedBox(height: 4),
            Text(
              '${['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][_sel.weekday - 1]}, '
                  '${_sel.day.toString().padLeft(2, '0')}/${_sel.month.toString().padLeft(2, '0')}/${_sel.year}',
              style: const TextStyle(fontSize: 22, color: kText, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            Row(children: [
              IconButton(
                tooltip: 'Previous month',
                onPressed: () => _shift(-1),
                icon: const Icon(Icons.chevron_left_rounded, color: kText),
              ),
              Expanded(
                child: _drop<int>(_month, [for (var m = 1; m <= 12; m++) m], (m) => _months[m - 1],
                        (m) => _setMonthYear(m, _year), 130),
              ),
              const SizedBox(width: 8),
              _drop<int>(_year, years, (y) => '$y', (y) => _setMonthYear(_month, y), 92),
              IconButton(
                tooltip: 'Next month',
                onPressed: () => _shift(1),
                icon: const Icon(Icons.chevron_right_rounded, color: kText),
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              for (final d in ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
                Expanded(
                  child: Text(d,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12, color: kSub, fontWeight: FontWeight.w700)),
                ),
            ]),
            const SizedBox(height: 6),
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
              children: [
                for (var i = 0; i < lead; i++) const SizedBox(),
                for (var d = 1; d <= days; d++)
                  Builder(builder: (_) {
                    final date = DateTime(_year, _month, d);
                    final sel = date == DateTime(_sel.year, _sel.month, _sel.day);
                    final isToday = date == DateTime(today.year, today.month, today.day);
                    final ok = _ok(date);
                    return InkWell(
                      customBorder: const CircleBorder(),
                      onTap: ok ? () => setState(() => _sel = date) : null,
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: sel ? kBlue : null,
                          border: isToday && !sel ? Border.all(color: kBlue) : null,
                        ),
                        child: Text('$d',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                              color: !ok ? const Color(0xFFD1D5DB) : (sel ? Colors.white : kText),
                            )),
                      ),
                    );
                  }),
              ],
            ),
            const SizedBox(height: 8),
            Row(children: [
              TextButton(
                onPressed: () {
                  final t = DateTime(today.year, today.month, today.day);
                  if (_ok(t)) {
                    setState(() {
                      _sel = t;
                      _month = t.month;
                      _year = t.year;
                    });
                  }
                },
                child: const Text('Today'),
              ),
              const Spacer(),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              const SizedBox(width: 4),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: kBlue, foregroundColor: Colors.white, elevation: 0),
                onPressed: () => Navigator.pop(context, _sel),
                child: const Text('OK'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}