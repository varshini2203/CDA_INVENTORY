// lib/screens/reports/day_book_view.dart
//
// Reports → Details → "Day book" — Vyapar-style Day Book.
//
//   [Date ‹ 16/12/2026 ›] [ALL FIRMS ⌄]                  [Excel Report] [Print]
//   [search]
//   NAME ▾ | REF NO | TYPE ▾ | PAYMENT TYPE ▾ | TOTAL ▾ | MONEY IN | MONEY OUT | PRINT / SHARE
//   Total Money-In: ₹ …     Total Money-Out: ₹ …     Total Money In - Total Money Out: ₹ …
//
// Rows are built by DetailsReportsScreen (every sale, purchase, payment,
// return, expense and estimate, for every date); this view shows one day.

import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/models/purchase.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/invoice_pdf_service.dart';
import 'package:cda_inventory/services/purchase_pdf_service.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

/// One line of the Day Book.
class DayBookRow {
  final DateTime date;
  final String name;
  final String ref;
  final String type; // Sale, Purchase, Payment-In, Payment-Out, Credit Note, …
  final String paymentType;
  final double total;
  final double moneyIn;
  final double moneyOut;
  final String? branch; // raw branch value
  final Invoice? invoice; // for Print / Share
  final Purchase? purchase; // for Print / Share

  const DayBookRow({
    required this.date,
    required this.name,
    required this.ref,
    required this.type,
    required this.paymentType,
    required this.total,
    this.moneyIn = 0,
    this.moneyOut = 0,
    this.branch,
    this.invoice,
    this.purchase,
  });
}

class DayBookView extends StatefulWidget {
  final List<DayBookRow> rows;
  final DateTime initialDate;
  final String? initialBranch;

  const DayBookView({super.key, required this.rows, required this.initialDate, this.initialBranch});

  @override
  State<DayBookView> createState() => _DayBookViewState();
}

class _DayBookViewState extends State<DayBookView> {
  static const Color kBg = Color(0xFFF0F4F8);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF5F7FA);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kTeal = Color(0xFF0E9F8E);
  static const Color kRed = Color(0xFFE5484D);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  final _d = DateFormat('dd/MM/yyyy');

  late DateTime _date = DateTime(widget.initialDate.year, widget.initialDate.month, widget.initialDate.day);
  late String? _branch = normalizeBranch(widget.initialBranch);
  final _search = TextEditingController();
  String? _fType;
  String? _fPay;
  String _sort = 'none'; // none | name | total
  bool _asc = true;
  bool _busy = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _sameDay(DateTime a) => a.year == _date.year && a.month == _date.month && a.day == _date.day;

  List<DayBookRow> get _day => widget.rows
      .where((r) => _sameDay(r.date) && (_branch == null || normalizeBranch(r.branch) == _branch))
      .toList();

  List<DayBookRow> get _rows {
    final q = _search.text.trim().toLowerCase();
    final l = _day.where((r) {
      if (_fType != null && r.type != _fType) return false;
      if (_fPay != null && r.paymentType != _fPay) return false;
      if (q.isEmpty) return true;
      return '${r.name} ${r.ref} ${r.type} ${r.paymentType} ${r.total.toStringAsFixed(2)}'.toLowerCase().contains(q);
    }).toList();
    if (_sort == 'name') {
      l.sort((a, b) => _asc ? a.name.toLowerCase().compareTo(b.name.toLowerCase()) : b.name.toLowerCase().compareTo(a.name.toLowerCase()));
    } else if (_sort == 'total') {
      l.sort((a, b) => _asc ? a.total.compareTo(b.total) : b.total.compareTo(a.total));
    }
    return l;
  }

  String _m(double v) => v == 0 ? '' : _money.format(v).replaceAll('.00', '');

  void _snack(String m, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(m), backgroundColor: error ? kRed : kTeal, behavior: SnackBarBehavior.floating));
  }

  Future<void> _run(Future<void> Function() f, String err) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      _snack('$err: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _fileStem => 'Day_Book_${DateFormat('dd-MM-yyyy').format(_date)}';
  String get _firm => _branch == null ? 'All Firms' : branchDisplayName(_branch);

  // ── Excel ───────────────────────────────────────────────────────────────
  Future<void> _excel() async {
    final rows = _rows;
    if (rows.isEmpty) {
      _snack('No transactions on this date', error: true);
      return;
    }
    await _run(() async {
      final book = xl.Excel.createExcel();
      final sh = book['Day Book'];
      final bold = xl.CellStyle(bold: true);
      sh.appendRow([xl.TextCellValue('Day Book — ${_d.format(_date)} — $_firm')]);
      sh.appendRow([xl.TextCellValue('')]);
      sh.appendRow([
        for (final c in ['Name', 'Ref No', 'Type', 'Payment Type', 'Total', 'Money In', 'Money Out'])
          xl.TextCellValue(c),
      ]);
      for (var c = 0; c < 7; c++) {
        sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 2)).cellStyle = bold;
      }
      double ti = 0, to = 0;
      for (final r in rows) {
        ti += r.moneyIn;
        to += r.moneyOut;
        sh.appendRow([
          xl.TextCellValue(r.name),
          xl.TextCellValue(r.ref),
          xl.TextCellValue(r.type),
          xl.TextCellValue(r.paymentType),
          xl.DoubleCellValue(r.total),
          xl.DoubleCellValue(r.moneyIn),
          xl.DoubleCellValue(r.moneyOut),
        ]);
      }
      sh.appendRow([xl.TextCellValue('')]);
      sh.appendRow([xl.TextCellValue('Total Money-In'), xl.DoubleCellValue(ti)]);
      sh.appendRow([xl.TextCellValue('Total Money-Out'), xl.DoubleCellValue(to)]);
      sh.appendRow([xl.TextCellValue('Money In - Money Out'), xl.DoubleCellValue(ti - to)]);
      for (var c = 0; c < 7; c++) {
        sh.setColumnWidth(c, c == 0 ? 28 : 16);
      }
      if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
      await ExcelExportService.download(book.encode() ?? <int>[], '$_fileStem.xlsx');
      _snack('Excel exported');
    }, 'Excel export failed');
  }

  // ── Print (PDF) ─────────────────────────────────────────────────────────
  Future<void> _print() async {
    final rows = _rows;
    if (rows.isEmpty) {
      _snack('No transactions on this date', error: true);
      return;
    }
    await _run(() async {
      double ti = 0, to = 0;
      for (final r in rows) {
        ti += r.moneyIn;
        to += r.moneyOut;
      }
      String rs(double v) => v == 0 ? '' : 'Rs. ${NumberFormat('#,##,##0.00', 'en_IN').format(v)}';
      const navy = PdfColor.fromInt(0xFF0A1628);
      final doc = pw.Document();
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
          pw.Text('Day Book', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: navy)),
          pw.Text('${_d.format(_date)}  ·  $_firm  ·  ${rows.length} transactions',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: ['Name', 'Ref No', 'Type', 'Payment Type', 'Total', 'Money In', 'Money Out'],
            data: [
              for (final r in rows)
                [r.name, r.ref, r.type, r.paymentType, rs(r.total), rs(r.moneyIn), rs(r.moneyOut)],
            ],
            headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: navy),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
            cellAlignments: {4: pw.Alignment.centerRight, 5: pw.Alignment.centerRight, 6: pw.Alignment.centerRight},
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          ),
          pw.SizedBox(height: 12),
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            pw.Text('Total Money-In: ${rs(ti).isEmpty ? 'Rs. 0.00' : rs(ti)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.teal700)),
            pw.Text('Total Money-Out: ${rs(to).isEmpty ? 'Rs. 0.00' : rs(to)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.red700)),
            pw.Text('Money In - Money Out: Rs. ${NumberFormat('#,##,##0.00', 'en_IN').format(ti - to)}',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: navy)),
          ]),
        ],
      ));
      final Uint8List bytes = await doc.save();
      await Printing.layoutPdf(name: '$_fileStem.pdf', onLayout: (_) async => bytes);
    }, 'Print failed');
  }

  Future<Uint8List?> _docPdf(DayBookRow r) async {
    if (r.invoice != null) return InvoicePdfService.generate(r.invoice!);
    if (r.purchase != null) return PurchasePdfService.generate(r.purchase!);
    return null;
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    double ti = 0, to = 0;
    for (final r in rows) {
      ti += r.moneyIn;
      to += r.moneyOut;
    }
    return Container(
      color: Colors.white,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _datePicker(),
            const SizedBox(width: 16),
            _firmBox(),
            const Spacer(),
            _topIcon(Icons.grid_on_rounded, 'Excel Report', const Color(0xFF1E9E48), _excel),
            _topIcon(Icons.print_outlined, 'Print', kText, _print),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 260,
              height: 36,
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(color: kText, fontSize: 13.5),
                cursorColor: kBlue,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kSub),
                  hintText: 'Search',
                  hintStyle: const TextStyle(color: kSub, fontSize: 13),
                  filled: true,
                  fillColor: Colors.white,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  enabledBorder:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBorder)),
                  focusedBorder:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBlue)),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(builder: (context, c) {
            final w = c.maxWidth < 900 ? 900.0 : c.maxWidth;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: w,
                child: Column(children: [
                  _header(),
                  Expanded(
                    child: rows.isEmpty
                        ? const Center(child: Text('No transactions to show', style: TextStyle(color: kText)))
                        : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => _row(rows[i], i)),
                  ),
                ]),
              ),
            );
          }),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
          child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 20, runSpacing: 6, children: [
            Text('Total Money-In: ${_money.format(ti)}',
                style: const TextStyle(color: kTeal, fontSize: 14, fontWeight: FontWeight.w700)),
            Text('Total Money-Out: ${_money.format(to)}',
                style: const TextStyle(color: kRed, fontSize: 14, fontWeight: FontWeight.w700)),
            Text('Total Money In - Total Money Out: ${_money.format(ti - to)}',
                style: TextStyle(color: ti - to < 0 ? kRed : kTeal, fontSize: 14, fontWeight: FontWeight.w700)),
          ]),
        ),
      ]),
    );
  }

  Widget _datePicker() => Container(
    height: 36,
    decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        color: const Color(0xFFA0A7B4),
        child: const Text('Date', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
      ),
      IconButton(
        tooltip: 'Previous day',
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.chevron_left_rounded, size: 20, color: kText),
        onPressed: () => setState(() => _date = _date.subtract(const Duration(days: 1))),
      ),
      InkWell(
        onTap: () async {
          final d = await showLightDatePicker(context: context, initialDate: _date, helpText: 'Day Book date');
          if (d != null) setState(() => _date = DateTime(d.year, d.month, d.day));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(_d.format(_date), style: const TextStyle(color: kText, fontSize: 13.5, fontWeight: FontWeight.w600)),
        ),
      ),
      IconButton(
        tooltip: 'Next day',
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.chevron_right_rounded, size: 20, color: kText),
        onPressed: () => setState(() => _date = _date.add(const Duration(days: 1))),
      ),
    ]),
  );

  Widget _firmBox() => Container(
    height: 36,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: _branch ?? '',
        dropdownColor: Colors.white,
        style: const TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w600),
        iconEnabledColor: kText,
        items: [
          const DropdownMenuItem(value: '', child: Text('ALL FIRMS', style: TextStyle(color: kText))),
          for (final e in kBranchOptions.entries)
            if (e.key != null)
              DropdownMenuItem(value: e.key!, child: Text(e.value.toUpperCase(), style: const TextStyle(color: kText))),
        ],
        onChanged: (v) => setState(() => _branch = (v == null || v.isEmpty) ? null : v),
      ),
    ),
  );

  Widget _topIcon(IconData i, String t, Color c, VoidCallback onTap) => InkWell(
    onTap: _busy ? null : onTap,
    borderRadius: BorderRadius.circular(6),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(i, color: c, size: 24),
        const SizedBox(height: 2),
        Text(t, style: const TextStyle(color: kText, fontSize: 10.5)),
      ]),
    ),
  );

  static const List<(String, double, bool)> _cols = [
    ('NAME', 2.0, false),
    ('REF NO', 1.0, false),
    ('TYPE', 1.2, false),
    ('PAYMENT TYPE', 1.3, false),
    ('TOTAL', 1.1, true),
    ('MONEY IN', 1.1, true),
    ('MONEY OUT', 1.1, true),
    ('PRINT / SHARE', 1.1, false),
  ];
  int _f(double x) => (x * 100).round();

  Widget _header() {
    final day = _day;
    final types = <String>{for (final r in day) r.type}.toList()..sort();
    final pays = <String>{for (final r in day) r.paymentType}.toList()..sort();
    List<(String, String)> menu(int i) => switch (i) {
      0 => [('s:name:1', 'A to Z'), ('s:name:0', 'Z to A'), ('s:none:1', 'Default order')],
      2 => [('t:', 'All'), for (final t in types) ('t:$t', t)],
      3 => [('p:', 'All'), for (final p in pays) ('p:$p', p.isEmpty ? '(none)' : p)],
      4 => [('s:total:0', 'High to Low'), ('s:total:1', 'Low to High')],
      _ => const [],
    };
    return Container(
      height: 40,
      decoration: const BoxDecoration(color: kHead, border: Border(bottom: BorderSide(color: kBorder))),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(children: [
        for (var i = 0; i < _cols.length; i++)
          Expanded(
            flex: _f(_cols[i].$2),
            child: Container(
              padding: const EdgeInsets.only(left: 8, right: 2),
              decoration: const BoxDecoration(border: Border(right: BorderSide(color: kBorder))),
              child: Row(children: [
                Expanded(
                  child: Text(_cols[i].$1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: _cols[i].$3 ? TextAlign.right : TextAlign.left,
                      style: const TextStyle(color: kSub, fontSize: 12, fontWeight: FontWeight.w700)),
                ),
                if (menu(i).isNotEmpty)
                  PopupMenuButton<String>(
                    color: Colors.white,
                    tooltip: 'Filter / sort',
                    constraints: const BoxConstraints(maxHeight: 400),
                    onSelected: (v) => setState(() {
                      if (v.startsWith('s:')) {
                        final p = v.split(':');
                        _sort = p[1];
                        _asc = p[2] == '1';
                      } else if (v.startsWith('t:')) {
                        _fType = v.length > 2 ? v.substring(2) : null;
                      } else if (v.startsWith('p:')) {
                        _fPay = v == 'p:' ? null : v.substring(2);
                      }
                    }),
                    itemBuilder: (_) => [
                      for (final m in menu(i))
                        PopupMenuItem(
                            value: m.$1, height: 36, child: Text(m.$2, style: const TextStyle(color: kText, fontSize: 13))),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        (i == 2 && _fType != null) || (i == 3 && _fPay != null)
                            ? Icons.filter_alt_rounded
                            : Icons.filter_alt_outlined,
                        size: 16,
                        color: (i == 2 && _fType != null) || (i == 3 && _fPay != null) ? kBlue : kSub,
                      ),
                    ),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _row(DayBookRow r, int idx) {
    Widget txt(int c, String s, {Color color = kText}) => Expanded(
      flex: _f(_cols[c].$2),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(s,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: _cols[c].$3 ? TextAlign.right : TextAlign.left,
            style: TextStyle(color: color, fontSize: 13)),
      ),
    );
    final hasDoc = r.invoice != null || r.purchase != null;
    final file = '${r.type.replaceAll(' ', '_')}_${r.ref.isEmpty ? DateFormat('dd-MM-yyyy').format(r.date) : r.ref}.pdf';
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: idx.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
        border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
      ),
      child: Row(children: [
        txt(0, r.name.isEmpty ? '-' : r.name),
        txt(1, r.ref),
        txt(2, r.type),
        txt(3, r.paymentType),
        txt(4, _m(r.total).isEmpty ? '₹ 0' : _m(r.total)),
        txt(5, _m(r.moneyIn), color: kTeal),
        txt(6, _m(r.moneyOut), color: kRed),
        Expanded(
          flex: _f(_cols[7].$2),
          child: !hasDoc
              ? const SizedBox()
              : Row(children: [
            IconButton(
              tooltip: 'Print',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.print_outlined, size: 19, color: kSub),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                final b = await _docPdf(r);
                if (b != null) await Printing.layoutPdf(name: file, onLayout: (_) async => b);
              }, 'Print failed'),
            ),
            IconButton(
              tooltip: 'Share',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.reply_rounded, size: 19, color: kSub),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                final b = await _docPdf(r);
                if (b != null) await Printing.sharePdf(bytes: b, filename: file);
              }, 'Share failed'),
            ),
          ]),
        ),
      ]),
    );
  }
}
