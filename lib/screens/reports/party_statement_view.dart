// lib/screens/reports/party_statement_view.dart
//
// Reports → Details → "Party Statement" — Vyapar-style.
//
//   [This Year ⌄] [Between 01/01/2026 To 31/12/2026] [Select Party ▾] [All Firms ⌄]   [Excel Report] [Print]
//   View : (•) Vyapar  ( ) Accounting
//   Vyapar:     DATE | TXN TYPE | REF NO | PAYMENT TYPE | TOTAL | RECEIVED / PAID |
//               TXN BALANCE | RECEIVABLE BALANCE | PAYABLE BALANCE | PRINT / SHARE
//   Accounting: DATE | TXN TYPE | REF NO | DEBIT | CREDIT | RUNNING BALANCE
//   Party Statement Summary: Total Sale · Total Purchase · Total Expense ·
//                            Total Money-In · Total Money-out · Total Receivable / Payable
//
// Rows are the same lines as All Transactions (TxnRow), for one party.
// Running balance (what the party owes us, + = receivable, − = payable):
//   Sale +balance · Payment-In −advance · Credit Note / Sale Return −balance
//   Purchase −balance · Payment-Out +paid. Lines before "From" make the
//   Opening Balance.

import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/screens/reports/all_transactions_view.dart' show TxnRow;
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/invoice_pdf_service.dart';
import 'package:cda_inventory/services/purchase_pdf_service.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

enum _Period { thisMonth, lastMonth, thisQuarter, thisYear, lastYear, all, custom }

extension on _Period {
  String get label => switch (this) {
    _Period.thisMonth => 'This Month',
    _Period.lastMonth => 'Last Month',
    _Period.thisQuarter => 'This Quarter',
    _Period.thisYear => 'This Year',
    _Period.lastYear => 'Last Year',
    _Period.all => 'All Time',
    _Period.custom => 'Custom',
  };
}

class _Line {
  final TxnRow r;
  final double delta; // change in "party owes us"
  double running = 0;
  _Line(this.r, this.delta);
}

class PartyStatementView extends StatefulWidget {
  final List<TxnRow> rows;
  final DateTime initialFrom;
  final DateTime initialTo;
  final String? initialBranch;
  final String? initialParty;

  const PartyStatementView({
    super.key,
    required this.rows,
    required this.initialFrom,
    required this.initialTo,
    this.initialBranch,
    this.initialParty,
  });

  @override
  State<PartyStatementView> createState() => _PartyStatementViewState();
}

class _PartyStatementViewState extends State<PartyStatementView> {
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF5F7FA);
  static const Color kGreen = Color(0xFF0E9F6E);
  static const Color kRed = Color(0xFFE5484D);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kPill = Color(0xFFE6F0FB);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  final _d = DateFormat('dd/MM/yyyy');

  late DateTime _from = widget.initialFrom;
  late DateTime _to = widget.initialTo;
  _Period _period = _Period.custom;
  late String? _branch = normalizeBranch(widget.initialBranch);
  late String? _party = widget.initialParty;
  bool _accounting = false;
  bool _busy = false;

  static String _k(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Every party name (as first seen), sorted.
  List<String> get _parties {
    final m = <String, String>{};
    for (final r in widget.rows) {
      if (r.type == 'Estimate' || r.party.trim().isEmpty || r.party.trim() == '-') continue;
      m.putIfAbsent(_k(r.party), () => r.party.trim());
    }
    return m.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  static double _delta(TxnRow r) => switch (r.type) {
    'Sale' => r.balance,
    'Payment-In' => -r.cashIn,
    'Credit Note' || 'Sale Return' => -r.balance,
    'Purchase' => -r.balance,
    'Payment-Out' => r.paid,
    _ => 0,
  };

  /// (opening balance, lines in the period with running balance)
  (double, List<_Line>) get _statement {
    final p = _party;
    if (p == null) return (0, const []);
    final all = widget.rows
        .where((r) =>
    r.type != 'Estimate' &&
        _k(r.party) == _k(p) &&
        (_branch == null || normalizeBranch(r.branch) == _branch))
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    var opening = 0.0;
    final lines = <_Line>[];
    for (final r in all) {
      final x = _day(r.date);
      if (_period != _Period.all && x.isBefore(_day(_from))) {
        opening += _delta(r);
      } else if (_period == _Period.all || !x.isAfter(_day(_to))) {
        lines.add(_Line(r, _delta(r)));
      }
    }
    var run = opening;
    for (final l in lines) {
      run += l.delta;
      l.running = run;
    }
    return (opening, lines);
  }

  ({double sale, double purchase, double expense, double moneyIn, double moneyOut}) _summary(List<_Line> l) {
    double s = 0, p = 0, e = 0, i = 0, o = 0;
    for (final x in l) {
      final r = x.r;
      switch (r.type) {
        case 'Sale':
          s += r.total;
        case 'Credit Note' || 'Sale Return':
          s -= r.total;
        case 'Purchase':
          p += r.total;
        case 'Purchase Return':
          p -= r.total;
        case 'Expense':
          e += r.total;
      }
      i += r.cashIn;
      o += r.cashOut;
    }
    return (sale: s, purchase: p, expense: e, moneyIn: i, moneyOut: o);
  }

  // Accounting view: Debit = party owes us more, Credit = less.
  (double, double) _drCr(_Line l) {
    final r = l.r;
    return switch (r.type) {
      'Sale' => (r.total, r.received),
      'Payment-In' => (0, r.total),
      'Credit Note' || 'Sale Return' => (r.paid, r.total),
      'Purchase' => (r.paid, r.total),
      'Payment-Out' => (r.total, 0),
      'Purchase Return' => (r.total, r.received),
      _ => (0, 0),
    };
  }

  void _setPeriod(_Period p) {
    final now = DateTime.now();
    setState(() {
      _period = p;
      switch (p) {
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
        case _Period.lastYear:
          _from = DateTime(now.year - 1, 1, 1);
          _to = DateTime(now.year - 1, 12, 31);
        case _Period.all:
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
        SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));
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

  String get _periodText => _period == _Period.all ? 'All dates' : '${_d.format(_from)} to ${_d.format(_to)}';
  String get _stem =>
      'PartyStatement_${(_party ?? 'party').replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}_${DateFormat('dd_MM_yy').format(_from)}_to_${DateFormat('dd_MM_yy').format(_to)}';

  String _bal(double v) => v.abs() < 0.005 ? '₹ 0' : _money.format(v.abs()).replaceAll('.00', '');

  // ── Excel ───────────────────────────────────────────────────────────────
  Future<void> _excel() async {
    if (_party == null) {
      _snack('Select a party first', error: true);
      return;
    }
    await _run(() async {
      final (opening, lines) = _statement;
      final s = _summary(lines);
      final book = xl.Excel.createExcel();
      final sh = book['Party Statement'];
      final bold = xl.CellStyle(bold: true);
      xl.CellValue t(String v) => xl.TextCellValue(v);
      xl.CellValue n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
      sh.appendRow([t('Party Statement — $_party — $_periodText')]);
      sh.appendRow([t('')]);
      final h = _accounting
          ? ['Date', 'Txn Type', 'Ref No', 'Debit', 'Credit', 'Running Balance']
          : ['Date', 'Txn Type', 'Ref No', 'Payment Type', 'Total', 'Received / Paid', 'Txn Balance',
        'Receivable Balance', 'Payable Balance'];
      sh.appendRow([for (final c in h) t(c)]);
      for (var c = 0; c < h.length; c++) {
        sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 2)).cellStyle = bold;
      }
      sh.appendRow([
        t(_d.format(_from)), t('Opening Balance'), t(''),
        if (_accounting) ...[t(''), t(''), n(opening)] else ...[
          t(''), t(''), t(''), t(''),
          n(opening > 0 ? opening : 0), n(opening < 0 ? -opening : 0),
        ],
      ]);
      for (final l in lines) {
        final r = l.r;
        if (_accounting) {
          final (dr, cr) = _drCr(l);
          sh.appendRow([t(_d.format(r.date)), t(r.type), t(r.ref), n(dr), n(cr), n(l.running)]);
        } else {
          sh.appendRow([
            t(_d.format(r.date)), t(r.type), t(r.ref), t(r.paymentType), n(r.total),
            n(r.received > 0 ? r.received : r.paid), n(r.balance),
            n(l.running > 0 ? l.running : 0), n(l.running < 0 ? -l.running : 0),
          ]);
        }
      }
      final close = lines.isEmpty ? opening : lines.last.running;
      sh.appendRow([t('')]);
      sh.appendRow([t('Total Sale (Sale - Sale Return)'), n(s.sale)]);
      sh.appendRow([t('Total Purchase (Purchase - Purchase Return)'), n(s.purchase)]);
      sh.appendRow([t('Total Expense'), n(s.expense)]);
      sh.appendRow([t('Total Money-In'), n(s.moneyIn)]);
      sh.appendRow([t('Total Money-out'), n(s.moneyOut)]);
      sh.appendRow([t(close >= 0 ? 'Total Receivable' : 'Total Payable'), n(close.abs())]);
      for (var c = 0; c < h.length; c++) {
        sh.setColumnWidth(c, c == 0 ? 30 : 16);
      }
      if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
      await ExcelExportService.download(book.encode() ?? <int>[], '$_stem.xlsx');
      _snack('Excel exported');
    }, 'Excel export failed');
  }

  // ── Print ───────────────────────────────────────────────────────────────
  Future<void> _print() async {
    if (_party == null) {
      _snack('Select a party first', error: true);
      return;
    }
    await _run(() async {
      final (opening, lines) = _statement;
      final s = _summary(lines);
      final close = lines.isEmpty ? opening : lines.last.running;
      final nf = NumberFormat('#,##,##0.00', 'en_IN');
      String rs(double v) => 'Rs. ${nf.format(v)}';
      const navy = PdfColor.fromInt(0xFF0A1628);
      final doc = pw.Document();
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
          pw.Text('Party Statement — $_party', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
          pw.Text('$_periodText  ·  ${_branch == null ? 'All Firms' : branchDisplayName(_branch)}',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: ['Date', 'Txn Type', 'Ref No', 'Payment Type', 'Total', 'Received / Paid', 'Txn Balance', 'Receivable', 'Payable'],
            data: [
              [_d.format(_from), 'Opening Balance', '', '', '', '', '', opening > 0 ? rs(opening) : '', opening < 0 ? rs(-opening) : ''],
              for (final l in lines)
                [
                  _d.format(l.r.date), l.r.type, l.r.ref, l.r.paymentType, rs(l.r.total),
                  rs(l.r.received > 0 ? l.r.received : l.r.paid), rs(l.r.balance),
                  l.running > 0 ? rs(l.running) : '', l.running < 0 ? rs(-l.running) : '',
                ],
            ],
            headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: navy),
            cellStyle: const pw.TextStyle(fontSize: 8),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
            cellAlignments: {for (final c in [4, 5, 6, 7, 8]) c: pw.Alignment.centerRight},
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          ),
          pw.SizedBox(height: 12),
          pw.Text('Party Statement Summary', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: navy)),
          pw.SizedBox(height: 4),
          pw.Text('Total Sale: ${rs(s.sale)}    Total Purchase: ${rs(s.purchase)}    Total Expense: ${rs(s.expense)}'),
          pw.Text('Total Money-In: ${rs(s.moneyIn)}    Total Money-out: ${rs(s.moneyOut)}'),
          pw.Text('${close >= 0 ? 'Total Receivable' : 'Total Payable'}: ${rs(close.abs())}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        ],
      ));
      final Uint8List bytes = await doc.save();
      await Printing.layoutPdf(name: '$_stem.pdf', onLayout: (_) async => bytes);
    }, 'Print failed');
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final (opening, lines) = _statement;
    final s = _summary(lines);
    final close = lines.isEmpty ? opening : lines.last.running;

    Widget pill({required Widget child, VoidCallback? onTap}) => Material(
      color: kPill,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: child),
      ),
    );
    Widget iconLabel(IconData i, String t, Color c, VoidCallback f) => InkWell(
      onTap: _busy ? null : f,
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
    Widget radio(bool acc, String label) => InkWell(
      onTap: () => setState(() => _accounting = acc),
      child: Padding(
        padding: const EdgeInsets.only(right: 18),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(_accounting == acc ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
              size: 20, color: _accounting == acc ? kBlue : kSub),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: kText, fontSize: 13.5)),
        ]),
      ),
    );

    return Container(
      color: Colors.white,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                PopupMenuButton<_Period>(
                  color: Colors.white,
                  tooltip: '',
                  position: PopupMenuPosition.under,
                  onSelected: (p) => p == _Period.custom ? _pickRange() : _setPeriod(p),
                  itemBuilder: (_) => [
                    for (final p in _Period.values)
                      PopupMenuItem(value: p, child: Text(p.label, style: const TextStyle(color: kText))),
                  ],
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(_period.label, style: const TextStyle(color: kText, fontSize: 18, fontWeight: FontWeight.w600)),
                    const Icon(Icons.keyboard_arrow_down_rounded, color: kText),
                  ]),
                ),
                InkWell(
                  onTap: _pickRange,
                  child: Container(
                    height: 34,
                    decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(
                        color: const Color(0xFFA0A7B4),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: const Text('Between', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text('${_d.format(_from)}    To    ${_d.format(_to)}',
                            style: const TextStyle(color: kText, fontSize: 13)),
                      ),
                    ]),
                  ),
                ),
                SizedBox(width: 260, child: _partyPicker()),
                pill(
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _branch ?? '',
                      isDense: true,
                      dropdownColor: Colors.white,
                      style: const TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w600),
                      iconEnabledColor: kText,
                      items: [
                        const DropdownMenuItem(value: '', child: Text('All Firms', style: TextStyle(color: kText))),
                        for (final e in kBranchOptions.entries)
                          if (e.key != null)
                            DropdownMenuItem(value: e.key!, child: Text(e.value, style: const TextStyle(color: kText))),
                      ],
                      onChanged: (v) => setState(() => _branch = (v == null || v.isEmpty) ? null : v),
                    ),
                  ),
                ),
              ]),
            ),
            if (_busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
            iconLabel(Icons.grid_on_rounded, 'Excel Report', const Color(0xFF1E9E48), _excel),
            iconLabel(Icons.print_outlined, 'Print', kText, _print),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(children: [
            const Text('View :  ', style: TextStyle(color: kText, fontSize: 13.5)),
            radio(false, 'Vyapar'),
            radio(true, 'Accounting'),
          ]),
        ),
        Expanded(
          child: _party == null
              ? const Center(child: Text('Select a party to see the statement', style: TextStyle(color: kSub)))
              : (_accounting ? _accountingTable(opening, lines) : _vyaparTable(opening, lines)),
        ),
        _summaryBox(s, close),
      ]),
    );
  }

  Widget _partyPicker() => Autocomplete<String>(
    initialValue: TextEditingValue(text: _party ?? ''),
    optionsBuilder: (v) {
      final q = v.text.trim().toLowerCase();
      final all = _parties;
      return q.isEmpty ? all : all.where((p) => p.toLowerCase().contains(q));
    },
    onSelected: (p) => setState(() => _party = p),
    fieldViewBuilder: (context, ctrl, focus, onSubmit) => SizedBox(
      height: 34,
      child: TextField(
        controller: ctrl,
        focusNode: focus,
        style: const TextStyle(color: kText, fontSize: 13),
        cursorColor: kBlue,
        onSubmitted: (_) => onSubmit(),
        decoration: InputDecoration(
          hintText: 'Select Party',
          hintStyle: const TextStyle(color: kSub, fontSize: 12.5),
          filled: true,
          fillColor: Colors.white,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          suffixIcon: ctrl.text.isEmpty
              ? const Icon(Icons.arrow_drop_down_rounded, color: kSub)
              : IconButton(
            icon: const Icon(Icons.close_rounded, size: 16, color: kSub),
            onPressed: () {
              ctrl.clear();
              setState(() => _party = null);
            },
          ),
          enabledBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBorder)),
          focusedBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBlue)),
        ),
      ),
    ),
    optionsViewBuilder: (context, onSel, options) => Align(
      alignment: Alignment.topLeft,
      child: Material(
        color: Colors.white,
        elevation: 6,
        borderRadius: BorderRadius.circular(6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320, maxWidth: 260),
          child: ListView(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            children: [
              for (final o in options)
                InkWell(
                  onTap: () => onSel(o),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Text(o, style: const TextStyle(color: kText, fontSize: 13)),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _table(List<(String, int, bool)> cols, List<List<(String, Color)>> rows, {Widget Function(int i)? trailing}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth < 1050 ? 1050.0 : c.maxWidth;
        Widget cell(int k, String s, Color col, {bool head = false}) => Expanded(
          flex: cols[k].$2,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(s,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: cols[k].$3 ? TextAlign.right : TextAlign.left,
                style: TextStyle(
                    color: col, fontSize: head ? 11.5 : 12.8, fontWeight: head ? FontWeight.w700 : FontWeight.w400)),
          ),
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: w,
            child: Column(children: [
              Container(
                color: kHead,
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Row(children: [for (var k = 0; k < cols.length; k++) cell(k, cols[k].$1, kSub, head: true)]),
              ),
              Expanded(
                child: rows.isEmpty
                    ? const Center(child: Text('No transactions to show', style: TextStyle(color: kSub)))
                    : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) => Container(
                    height: 42,
                    decoration: BoxDecoration(
                      color: i.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
                      border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
                    ),
                    child: Row(children: [
                      for (var k = 0; k < rows[i].length; k++) cell(k, rows[i][k].$1, rows[i][k].$2),
                      if (trailing != null) Expanded(flex: cols.last.$2, child: trailing(i)),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        );
      }),
    );
  }

  Widget _vyaparTable(double opening, List<_Line> lines) {
    const cols = [
      ('DATE', 10, false),
      ('TXN TYPE', 12, false),
      ('REF NO', 9, false),
      ('PAYMENT TYPE', 13, false),
      ('TOTAL', 11, true),
      ('RECEIVED / PAID', 12, true),
      ('TXN BALANCE', 11, true),
      ('RECEIVABLE BALANCE', 13, true),
      ('PAYABLE BALANCE', 12, true),
      ('PRINT / SHARE', 10, false),
    ];
    String m(double v) => _money.format(v).replaceAll('.00', '');
    final rows = <List<(String, Color)>>[
      [
        (_d.format(_from), kSub), ('Opening Balance', kSub), ('', kText), ('', kText), ('', kText), ('', kText),
        ('', kText), (opening > 0 ? _bal(opening) : '', kGreen), (opening < 0 ? _bal(opening) : '', kRed),
      ],
      for (final l in lines)
        [
          (_d.format(l.r.date), kText),
          (l.r.type, kText),
          (l.r.ref, kText),
          (l.r.paymentType, kText),
          (m(l.r.total), kText),
          (m(l.r.received > 0 ? l.r.received : l.r.paid), kText),
          (m(l.r.balance), l.r.balance > 0.01 ? kRed : kText),
          (l.running > 0.004 ? _bal(l.running) : '', kGreen),
          (l.running < -0.004 ? _bal(l.running) : '', kRed),
        ],
    ];
    return _table(cols, rows, trailing: (i) {
      if (i == 0) return const SizedBox();
      final r = lines[i - 1].r;
      if (r.invoice == null && r.purchase == null) return const SizedBox();
      Future<Uint8List> pdf() =>
          r.invoice != null ? InvoicePdfService.generate(r.invoice!) : PurchasePdfService.generate(r.purchase!);
      final file = '${r.type}_${r.ref.isEmpty ? DateFormat('dd-MM-yyyy').format(r.date) : r.ref}.pdf';
      return Row(children: [
        IconButton(
          tooltip: 'Print',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.print_outlined, size: 18, color: kSub),
          onPressed: () => _run(() async {
            final b = await pdf();
            await Printing.layoutPdf(name: file, onLayout: (_) async => b);
          }, 'Print failed'),
        ),
        IconButton(
          tooltip: 'Share',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.reply_rounded, size: 18, color: kSub),
          onPressed: () => _run(() async {
            final b = await pdf();
            await Printing.sharePdf(bytes: b, filename: file);
          }, 'Share failed'),
        ),
      ]);
    });
  }

  Widget _accountingTable(double opening, List<_Line> lines) {
    const cols = [
      ('DATE', 12, false),
      ('TXN TYPE', 16, false),
      ('REF NO', 12, false),
      ('DEBIT', 14, true),
      ('CREDIT', 14, true),
      ('RUNNING BALANCE', 16, true),
    ];
    String m(double v) => v.abs() < 0.005 ? '' : _money.format(v).replaceAll('.00', '');
    String rb(double v) => '${_bal(v)} ${v > 0.004 ? 'Dr' : (v < -0.004 ? 'Cr' : '')}';
    final rows = <List<(String, Color)>>[
      [(_d.format(_from), kSub), ('Opening Balance', kSub), ('', kText), ('', kText), ('', kText), (rb(opening), kText)],
      for (final l in lines)
            () {
          final (dr, cr) = _drCr(l);
          return <(String, Color)>[
            (_d.format(l.r.date), kText),
            (l.r.type, kText),
            (l.r.ref, kText),
            (m(dr), kText),
            (m(cr), kText),
            (rb(l.running), l.running >= 0 ? kGreen : kRed),
          ];
        }(),
    ];
    return _table(cols, rows);
  }

  Widget _summaryBox(({double sale, double purchase, double expense, double moneyIn, double moneyOut}) s, double close) {
    Widget item(String a, String b, String? sub) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$a: ${_money.format(b == '' ? 0 : double.parse(b))}', style: const TextStyle(color: kText, fontSize: 12.5)),
        if (sub != null) Text(sub, style: const TextStyle(color: kSub, fontSize: 11)),
      ]),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 6, offset: const Offset(0, -1))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Party Statement Summary', style: TextStyle(color: kText, fontSize: 15, fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              item('Total Sale', s.sale.toString(), '(Sale - Sale Return)'),
              item('Total Money-In', s.moneyIn.toString(), null),
            ]),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              item('Total Purchase', s.purchase.toString(), '(Purchase - Purchase Return)'),
              item('Total Money-out', s.moneyOut.toString(), null),
            ]),
          ),
          Expanded(child: item('Total Expense', s.expense.toString(), null)),
          Container(width: 1, height: 60, color: kBorder),
          const SizedBox(width: 20),
          SizedBox(
            width: 170,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(close >= 0 ? 'Total Receivable' : 'Total Payable',
                  style: const TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w700)),
              Text(_money.format(close.abs()),
                  style: TextStyle(color: close >= 0 ? kGreen : kRed, fontSize: 14, fontWeight: FontWeight.w700)),
            ]),
          ),
        ]),
      ]),
    );
  }
}