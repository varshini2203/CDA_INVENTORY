// lib/screens/reports/all_transactions_view.dart
//
// Reports → Details → "All Transactions" — Vyapar-style.
//
//   All Transactions ........................................ [Excel Report] [Print]
//   [This Month ⌄] [01/12/2026 To 31/12/2026] [All Transactions ⌄] [All Firms ⌄] [search]
//   [Transactions] [Money In] [Money Out] [Sale] [Purchase] …
//   # | DATE | REF NO | PARTY NAME | CATEGORY | TYPE | TOTAL | PAYMENT TYPE |
//   PAID | RECEIVED | BALANCE | STATUS | print · share
//
// Excel Report = the same file Vyapar gives: sheet "All Transactions"
// (Date, Reference No, Party Name, Category Name, Type, Total, Payment
// Type, Paid, Received, Balance, Payment Status, Description) + sheet
// "Item Details".
//
// Money In / Money Out on the cards are real cash: a Payment-In counts only
// its advance (the rest is already in the invoices it paid), purchases are
// money out, cancelled sales and estimates count nothing.

import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/models/invoice_line_item.dart';
import 'package:cda_inventory/models/purchase.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/invoice_pdf_service.dart';
import 'package:cda_inventory/services/pdf_export_service.dart';
import 'package:cda_inventory/services/purchase_pdf_service.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

/// One transaction of the All Transactions report.
class TxnRow {
  final DateTime date;
  final String ref;
  final String party;
  final String category;
  final String type;
  final double total;
  final String paymentType;
  final double paid; // money we paid on this document
  final double received; // money we received on this document
  final double balance;
  final String status;
  final String description;
  final String? branch;
  final double cashIn; // counted in the Money In card
  final double cashOut; // counted in the Money Out card
  final List<InvoiceLineItem> items;
  final Invoice? invoice;
  final Purchase? purchase;

  const TxnRow({
    required this.date,
    required this.ref,
    required this.party,
    required this.type,
    required this.total,
    this.category = '',
    this.paymentType = '',
    this.paid = 0,
    this.received = 0,
    this.balance = 0,
    this.status = '',
    this.description = '',
    this.branch,
    this.cashIn = 0,
    this.cashOut = 0,
    this.items = const [],
    this.invoice,
    this.purchase,
  });
}

enum _Period { today, thisMonth, lastMonth, thisQuarter, thisYear, all, custom }

extension on _Period {
  String get label => switch (this) {
    _Period.today => 'Today',
    _Period.thisMonth => 'This Month',
    _Period.lastMonth => 'Last Month',
    _Period.thisQuarter => 'This Quarter',
    _Period.thisYear => 'This Year',
    _Period.all => 'All Time',
    _Period.custom => 'Custom',
  };
}

class AllTransactionsView extends StatefulWidget {
  final List<TxnRow> rows;
  final DateTime initialFrom;
  final DateTime initialTo;
  final String? initialBranch;

  const AllTransactionsView({
    super.key,
    required this.rows,
    required this.initialFrom,
    required this.initialTo,
    this.initialBranch,
  });

  @override
  State<AllTransactionsView> createState() => _AllTransactionsViewState();
}

class _AllTransactionsViewState extends State<AllTransactionsView> {
  static const Color kBg = Color(0xFFF0F4F8);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF5F7FA);
  static const Color kPill = Color(0xFFE6F0FB);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kTeal = Color(0xFF0E9F8E);
  static const Color kRed = Color(0xFFE5484D);
  static const Color kAmber = Color(0xFFE08E00);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  final _d = DateFormat('dd/MM/yyyy');

  late DateTime _from = widget.initialFrom;
  late DateTime _to = widget.initialTo;
  _Period _period = _Period.custom;
  late String? _branch = normalizeBranch(widget.initialBranch);
  String? _type;
  String? _pay;
  final _search = TextEditingController();
  bool _newestFirst = true;
  bool _busy = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  List<TxnRow> get _base => widget.rows.where((r) {
    if (_period != _Period.all) {
      final x = _day(r.date);
      if (x.isBefore(_day(_from)) || x.isAfter(_day(_to))) return false;
    }
    return _branch == null || normalizeBranch(r.branch) == _branch;
  }).toList();

  List<TxnRow> get _rows {
    final q = _search.text.trim().toLowerCase();
    final l = _base.where((r) {
      if (_type != null && r.type != _type) return false;
      if (_pay != null && r.paymentType != _pay) return false;
      if (q.isEmpty) return true;
      return [
        r.ref, r.party, r.category, r.type, r.paymentType, r.status, r.description,
        r.total.toStringAsFixed(2),
        for (final li in r.items) ...[li.description, ...li.serialNumbers],
      ].join(' ').toLowerCase().contains(q);
    }).toList()
      ..sort((a, b) => _newestFirst ? b.date.compareTo(a.date) : a.date.compareTo(b.date));
    return l;
  }

  String _m(double v) => _money.format(v).replaceAll('.00', '');
  String _mz(double v) => v.abs() < 0.005 ? '' : _m(v);

  void _setPeriod(_Period p) {
    final now = DateTime.now();
    setState(() {
      _period = p;
      switch (p) {
        case _Period.today:
          _from = _day(now);
          _to = _day(now);
        case _Period.thisMonth:
          _from = DateTime(now.year, now.month, 1);
          _to = DateTime(now.year, now.month + 1, 0);
        case _Period.lastMonth:
          _from = DateTime(now.year, now.month - 1, 1);
          _to = DateTime(now.year, now.month, 0);
        case _Period.thisQuarter:
          final q = (now.month - 1) ~/ 3;
          _from = DateTime(now.year, q * 3 + 1, 1);
          _to = DateTime(now.year, q * 3 + 4, 0);
        case _Period.thisYear:
          _from = DateTime(now.year, 1, 1);
          _to = DateTime(now.year, 12, 31);
        case _Period.all:
          final ds = widget.rows.map((r) => r.date).toList()..sort();
          if (ds.isNotEmpty) {
            _from = ds.first;
            _to = ds.last;
          }
        case _Period.custom:
          break;
      }
    });
  }

  Future<void> _pickRange() async {
    final f = await showLightDatePicker(context: context, initialDate: _from, helpText: 'From date');
    if (f == null || !mounted) return;
    final t = await showLightDatePicker(
        context: context, initialDate: _to.isBefore(f) ? f : _to, firstDate: f, helpText: 'To date');
    if (t == null) return;
    setState(() {
      _period = _Period.custom;
      _from = f;
      _to = t;
    });
  }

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

  String get _stem {
    final f = DateFormat('dd_MM_yy');
    return 'AllTransactionsReport_${f.format(_from)}_to_${f.format(_to)}';
  }

  String get _filterText => [
    _period == _Period.all ? 'All dates' : '${_d.format(_from)} to ${_d.format(_to)}',
    _branch == null ? 'All Firms' : branchDisplayName(_branch),
    _type ?? 'All Transactions',
    if (_pay != null) 'Payment: $_pay',
    if (_search.text.trim().isNotEmpty) 'Search: "${_search.text.trim()}"',
  ].join('  ·  ');

  // ── Excel (Vyapar layout) ───────────────────────────────────────────────
  Future<void> _excel() async {
    final rows = _rows.reversed.toList(); // oldest first, like Vyapar
    if (rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    await _run(() async {
      final book = xl.Excel.createExcel();
      final bold = xl.CellStyle(bold: true);
      final stamp = DateFormat('MMM d, yyyy \'at\' h:mm a').format(DateTime.now());
      xl.CellValue t(String s) => xl.TextCellValue(s);
      xl.CellValue? n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));

      final sh = book['All Transactions'];
      sh.appendRow([t('Generated on $stamp  ·  $_filterText')]);
      sh.appendRow([t('')]);
      const h = ['Date', 'Reference No', 'Party Name', 'Category Name', 'Type', 'Total', 'Payment Type', 'Paid',
        'Received', 'Balance', 'Payment Status', 'Description'];
      sh.appendRow([for (final c in h) t(c)]);
      for (var c = 0; c < h.length; c++) {
        sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 2)).cellStyle = bold;
      }
      for (final r in rows) {
        sh.appendRow([
          t(_d.format(r.date)),
          t(r.ref),
          t(r.party),
          t(r.category),
          t(r.type),
          n(r.total),
          t(r.paymentType),
          r.paid > 0.005 ? n(r.paid) : null,
          r.received > 0.005 ? n(r.received) : null,
          n(r.balance),
          t(r.status),
          t(r.description),
        ]);
      }
      final widths = [12.0, 14, 26, 16, 16, 13, 22, 13, 13, 12, 14, 40];
      for (var c = 0; c < widths.length; c++) {
        sh.setColumnWidth(c, widths[c].toDouble());
      }

      final it = book['Item Details'];
      it.appendRow([t('Generated on $stamp')]);
      it.appendRow([t('')]);
      const ih = ['Date', 'Invoice No./Txn No.', 'Party Name', 'Item Name', 'Item Code', 'HSN/SAC', 'Category',
        'Description', 'Challan/Order No.', 'Quantity', 'Unit', 'UnitPrice', 'Discount Percent', 'Discount',
        'Tax Percent', 'Tax', 'Transaction Type', 'Amount'];
      it.appendRow([for (final c in ih) t(c)]);
      for (var c = 0; c < ih.length; c++) {
        it.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 2)).cellStyle = bold;
      }
      for (final r in rows) {
        for (final li in r.items) {
          it.appendRow([
            t(_d.format(r.date)),
            t(r.ref),
            t(r.party),
            t(li.description),
            t(li.skuCode ?? ''),
            t(''),
            t(''),
            t(li.serialNumbers.isEmpty ? '' : 'SN: ${li.serialNumbers.join(', ')}'),
            t(''),
            t('${li.quantity}'),
            t(li.unit == 'NONE' ? '' : li.unit),
            n(li.unitPrice),
            n(li.discountPercent),
            n(li.discountAmount),
            n(li.taxPercent),
            n(li.taxAmount),
            t(r.type),
            n(li.lineTotal),
          ]);
        }
      }
      for (var c = 0; c < ih.length; c++) {
        it.setColumnWidth(c, c == 3 ? 36 : 13);
      }
      if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
      await ExcelExportService.download(book.encode() ?? <int>[], '$_stem.xlsx');
      _snack('Excel exported (${rows.length} transactions)');
    }, 'Excel export failed');
  }

  // ── Print (PDF) ─────────────────────────────────────────────────────────
  Future<void> _print({required bool download}) async {
    final rows = _rows;
    if (rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    await _run(() async {
      final s = _sums(rows);
      String rs(double v) => v.abs() < 0.005 ? '' : 'Rs. ${NumberFormat('#,##,##0.00', 'en_IN').format(v)}';
      const navy = PdfColor.fromInt(0xFF0A1628);
      final doc = pw.Document();
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(22),
        build: (_) => [
          pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
          pw.Text('All Transactions', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: navy)),
          pw.Text('$_filterText  ·  ${rows.length} transactions',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
          pw.SizedBox(height: 6),
          pw.Text(
              'Money In: ${rs(s.inn)}   Money Out: ${rs(s.out)}   Net: Rs. ${NumberFormat('#,##,##0.00', 'en_IN').format(s.inn - s.out)}',
              style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: ['#', 'Date', 'Ref No', 'Party Name', 'Type', 'Total', 'Payment Type', 'Paid', 'Received', 'Balance', 'Status'],
            data: [
              for (var i = 0; i < rows.length; i++)
                [
                  '${i + 1}',
                  _d.format(rows[i].date),
                  rows[i].ref,
                  rows[i].party,
                  rows[i].type,
                  rs(rows[i].total),
                  rows[i].paymentType,
                  rs(rows[i].paid),
                  rs(rows[i].received),
                  rs(rows[i].balance),
                  rows[i].status,
                ],
            ],
            headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: navy),
            cellStyle: const pw.TextStyle(fontSize: 7.8),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
            cellAlignments: {
              for (final c in [5, 7, 8, 9]) c: pw.Alignment.centerRight,
            },
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          ),
        ],
      ));
      final Uint8List bytes = await doc.save();
      if (download) {
        await PdfExportService.download(bytes, '$_stem.pdf');
      } else {
        await Printing.layoutPdf(name: '$_stem.pdf', onLayout: (_) async => bytes);
      }
    }, 'PDF failed');
  }

  ({double inn, double out, double sale, double purchase, int count}) _sums(List<TxnRow> rows) {
    double i = 0, o = 0, s = 0, p = 0;
    for (final r in rows) {
      i += r.cashIn;
      o += r.cashOut;
      if (r.type == 'Sale') s += r.total;
      if (r.type == 'Purchase') p += r.total;
    }
    return (inn: i, out: o, sale: s, purchase: p, count: rows.length);
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final s = _sums(rows);
    final byType = <String, double>{};
    for (final r in rows) {
      byType[r.type] = (byType[r.type] ?? 0) + r.total;
    }
    return Container(
      color: kBg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
          child: Row(children: [
            const Expanded(
                child: Text('All Transactions', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kText))),
            _topIcon(Icons.grid_on_rounded, 'Excel Report', const Color(0xFF1E9E48), _excel),
            PopupMenuButton<bool>(
              tooltip: 'Print / Export PDF',
              color: Colors.white,
              enabled: !_busy,
              onSelected: (dl) => _print(download: dl),
              itemBuilder: (_) => const [
                PopupMenuItem(value: false, child: Text('Print', style: TextStyle(color: kText))),
                PopupMenuItem(value: true, child: Text('Export PDF', style: TextStyle(color: kText))),
              ],
              child: _iconLabel(Icons.print_outlined, 'Print', kText),
            ),
          ]),
        ),
        _card(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              _menuPill<_Period>(_period.label, [for (final p in _Period.values) (p, p.label)],
                      (p) => p == _Period.custom ? _pickRange() : _setPeriod(p)),
              _pill(
                onTap: _pickRange,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.calendar_month_outlined, size: 16, color: kText),
                  const SizedBox(width: 6),
                  Text('${_d.format(_from)}   To   ${_d.format(_to)}',
                      style: const TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w600)),
                ]),
              ),
              _menuPill<String>(
                _type ?? 'All Transactions',
                [
                  ('', 'All Transactions'),
                  for (final t in (<String>{for (final r in _base) r.type}.toList()..sort())) (t, t),
                ],
                    (v) => setState(() => _type = v.isEmpty ? null : v),
              ),
              _menuPill<String>(
                _branch == null ? 'All Firms' : branchDisplayName(_branch),
                [('', 'All Firms'), for (final e in kBranchOptions.entries) if (e.key != null) (e.key!, e.value)],
                    (v) => setState(() => _branch = v.isEmpty ? null : v),
              ),
              SizedBox(
                width: 240,
                height: 36,
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(color: kText, fontSize: 13.5),
                  cursorColor: kBlue,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kSub),
                    hintText: 'Search party, ref, item…',
                    hintStyle: const TextStyle(color: kSub, fontSize: 13),
                    filled: true,
                    fillColor: Colors.white,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: kBorder)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: kBlue)),
                  ),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 8, children: [
              _stat('Transactions', '${s.count}', kText),
              _stat('Money In', _m(s.inn), kTeal),
              _stat('Money Out', _m(s.out), kRed),
              _stat('Net (In − Out)', _m(s.inn - s.out), s.inn - s.out < 0 ? kRed : kTeal),
              for (final e in byType.entries.where((e) => e.key != 'Sale [Cancelled]'))
                _stat(e.key, _m(e.value), kText),
            ]),
          ]),
        ),
        Expanded(child: _card(padding: EdgeInsets.zero, bottom: 12, child: _table(rows))),
      ]),
    );
  }

  Widget _card({required Widget child, EdgeInsets padding = EdgeInsets.zero, double bottom = 8}) => Container(
    margin: EdgeInsets.fromLTRB(12, 0, 12, bottom),
    padding: padding,
    decoration: BoxDecoration(
        color: Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: kBorder)),
    child: child,
  );

  Widget _stat(String label, String value, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
        color: kHead, borderRadius: BorderRadius.circular(8), border: Border.all(color: kBorder)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: const TextStyle(color: kSub, fontSize: 11.5, fontWeight: FontWeight.w600)),
      const SizedBox(height: 2),
      Text(value, style: TextStyle(color: c, fontSize: 15, fontWeight: FontWeight.w800)),
    ]),
  );

  Widget _iconLabel(IconData i, String t, Color c) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(i, color: c, size: 24),
      const SizedBox(height: 2),
      Text(t, style: const TextStyle(color: kText, fontSize: 10.5)),
    ]),
  );

  Widget _topIcon(IconData i, String t, Color c, VoidCallback onTap) =>
      InkWell(onTap: _busy ? null : onTap, borderRadius: BorderRadius.circular(6), child: _iconLabel(i, t, c));

  Widget _pill({required Widget child, VoidCallback? onTap}) => Material(
    color: kPill,
    shape: const StadiumBorder(),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: child),
    ),
  );

  Widget _menuPill<T>(String label, List<(T, String)> items, ValueChanged<T> onSel) => PopupMenuButton<T>(
    color: Colors.white,
    tooltip: '',
    position: PopupMenuPosition.under,
    constraints: const BoxConstraints(maxHeight: 420),
    onSelected: onSel,
    itemBuilder: (_) => [
      for (final it in items)
        PopupMenuItem<T>(value: it.$1, child: Text(it.$2, style: const TextStyle(color: kText, fontSize: 13.5))),
    ],
    child: _pill(
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: const TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(width: 4),
        const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: kText),
      ]),
    ),
  );

  static const List<(String, double, bool)> _cols = [
    ('#', 0.45, false),
    ('DATE', 1.0, false),
    ('REF NO.', 0.9, false),
    ('PARTY NAME', 1.9, false),
    ('CATEGORY', 1.0, false),
    ('TYPE', 1.15, false),
    ('TOTAL', 1.1, true),
    ('PAYMENT TYPE', 1.3, false),
    ('PAID', 1.0, true),
    ('RECEIVED', 1.0, true),
    ('BALANCE', 0.95, true),
    ('STATUS', 0.9, false),
    ('', 0.95, false),
  ];
  int _f(double x) => (x * 100).round();

  Widget _table(List<TxnRow> rows) {
    double tot = 0, paid = 0, rec = 0, bal = 0;
    for (final r in rows) {
      if (r.type != 'Sale [Cancelled]') tot += r.total;
      paid += r.paid;
      rec += r.received;
      bal += r.balance;
    }
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth < 1200 ? 1200.0 : c.maxWidth;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: w,
          child: Column(children: [
            _header(),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('No transactions to show', style: TextStyle(color: kSub)))
                  : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => _row(rows[i], i)),
            ),
            Container(
              color: kHead,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
              child: Row(children: [
                Expanded(
                    flex: _f(0.45 + 1.0 + 0.9 + 1.9 + 1.0 + 1.15),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text('${rows.length} rows', style: const TextStyle(color: kSub, fontSize: 12.5)),
                    )),
                _foot(6, tot),
                Expanded(flex: _f(1.3), child: const SizedBox()),
                _foot(8, paid),
                _foot(9, rec),
                _foot(10, bal),
                Expanded(flex: _f(0.9 + 0.95), child: const SizedBox()),
              ]),
            ),
          ]),
        ),
      );
    });
  }

  Widget _foot(int c, double v) => Expanded(
    flex: _f(_cols[c].$2),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(_m(v),
          textAlign: TextAlign.right,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: kText, fontWeight: FontWeight.w800, fontSize: 12.5)),
    ),
  );

  Widget _header() {
    final pays = <String>{for (final r in _base) if (r.paymentType.isNotEmpty) r.paymentType}.toList()..sort();
    final types = <String>{for (final r in _base) r.type}.toList()..sort();
    List<(String, String)> menu(int i) => switch (i) {
      1 => [('d:1', 'Newest first'), ('d:0', 'Oldest first')],
      5 => [('t:', 'All'), for (final t in types) ('t:$t', t)],
      7 => [('p:', 'All'), for (final p in pays) ('p:$p', p)],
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
                      style: const TextStyle(color: kSub, fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
                if (menu(i).isNotEmpty)
                  PopupMenuButton<String>(
                    color: Colors.white,
                    tooltip: 'Filter / sort',
                    constraints: const BoxConstraints(maxHeight: 400),
                    onSelected: (v) => setState(() {
                      if (v.startsWith('d:')) _newestFirst = v == 'd:1';
                      if (v.startsWith('t:')) _type = v == 't:' ? null : v.substring(2);
                      if (v.startsWith('p:')) _pay = v == 'p:' ? null : v.substring(2);
                    }),
                    itemBuilder: (_) => [
                      for (final m in menu(i))
                        PopupMenuItem(
                            value: m.$1, height: 36, child: Text(m.$2, style: const TextStyle(color: kText, fontSize: 13))),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.all(5),
                      child: Icon(
                        (i == 5 && _type != null) || (i == 7 && _pay != null)
                            ? Icons.filter_alt_rounded
                            : Icons.filter_alt_outlined,
                        size: 15,
                        color: (i == 5 && _type != null) || (i == 7 && _pay != null) ? kBlue : kSub,
                      ),
                    ),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }

  Color _statusColor(String s) => switch (s) {
    'Paid' => kTeal,
    'Partial' => kAmber,
    'Unpaid' || 'Overdue' => kRed,
    _ => kSub,
  };

  Widget _row(TxnRow r, int idx) {
    Widget txt(int c, String s, {Color color = kText, FontWeight w = FontWeight.w400}) => Expanded(
      flex: _f(_cols[c].$2),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(s,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: _cols[c].$3 ? TextAlign.right : TextAlign.left,
            style: TextStyle(color: color, fontSize: 12.8, fontWeight: w)),
      ),
    );
    final hasDoc = r.invoice != null || r.purchase != null;
    final file = '${r.type.replaceAll(RegExp(r'[^A-Za-z]'), '_')}_${r.ref.isEmpty ? DateFormat('dd-MM-yyyy').format(r.date) : r.ref}.pdf';
    Future<Uint8List?> pdf() async => r.invoice != null
        ? InvoicePdfService.generate(r.invoice!)
        : (r.purchase != null ? PurchasePdfService.generate(r.purchase!) : null);
    return Tooltip(
      message: r.description,
      waitDuration: const Duration(milliseconds: 600),
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: idx.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
          border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
        ),
        child: Row(children: [
          txt(0, '${idx + 1}', color: kSub),
          txt(1, _d.format(r.date)),
          txt(2, r.ref),
          txt(3, r.party),
          txt(4, r.category),
          txt(5, r.type, color: r.type.contains('Cancelled') ? kSub : kText),
          txt(6, _m(r.total)),
          txt(7, r.paymentType),
          txt(8, _mz(r.paid), color: kRed),
          txt(9, _mz(r.received), color: kTeal),
          txt(10, _m(r.balance), color: r.balance > 0.01 ? kRed : kText),
          txt(11, r.status, color: _statusColor(r.status), w: FontWeight.w600),
          Expanded(
            flex: _f(_cols[12].$2),
            child: !hasDoc
                ? const SizedBox()
                : Row(children: [
              IconButton(
                tooltip: 'Print',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.print_outlined, size: 18, color: kSub),
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                  final b = await pdf();
                  if (b != null) await Printing.layoutPdf(name: file, onLayout: (_) async => b);
                }, 'Print failed'),
              ),
              IconButton(
                tooltip: 'Share',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.reply_rounded, size: 18, color: kSub),
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                  final b = await pdf();
                  if (b != null) await Printing.sharePdf(bytes: b, filename: file);
                }, 'Share failed'),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
