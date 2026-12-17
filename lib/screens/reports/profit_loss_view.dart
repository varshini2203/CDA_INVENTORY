// lib/screens/reports/profit_loss_view.dart
//
// Reports → Details → "Profit & Loss" — Vyapar-style.
//
//   From [..] To [..]  [All Firms ⌄]                                  [xls] [print]
//   PROFIT AND LOSS REPORT
//   View : (•) Vyapar  ( ) Accounting
//   Particulars ............................................. Amount
//   Sale (+) · Credit Note (-) · Sale FA (+) · Purchase (-) · Debit Note (+) ·
//   Purchase FA (-) · Direct Expenses (-) · Tax Payable (-) · Tax Receivable (+)
//   · Opening Stock (-) · Closing Stock (+) · Gross Profit · Other Income (+)
//   · Indirect Expenses (-) · Net Profit
//
// Like Vyapar, Sale and Purchase are WITH tax; the GST is then taken out as
// "GST Payable" (on sales) and added back as "GST Receivable" (on purchases).
// The numbers come from DetailsReportsScreen through [compute].

import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

/// Every figure of the report for one period.
class PnlData {
  final double sale, creditNote, purchase, debitNote;
  final double directExpenses, paymentInDiscount;
  final double gstPayable, tcsPayable, gstReceivable, tdsReceivable;
  final double openingStock, closingStock;
  final double otherIncome, indirectExpenses;
  final bool stockEstimated;

  const PnlData({
    this.sale = 0,
    this.creditNote = 0,
    this.purchase = 0,
    this.debitNote = 0,
    this.directExpenses = 0,
    this.paymentInDiscount = 0,
    this.gstPayable = 0,
    this.tcsPayable = 0,
    this.gstReceivable = 0,
    this.tdsReceivable = 0,
    this.openingStock = 0,
    this.closingStock = 0,
    this.otherIncome = 0,
    this.indirectExpenses = 0,
    this.stockEstimated = true,
  });

  double get grossProfit =>
      sale - creditNote - purchase + debitNote - directExpenses - paymentInDiscount - gstPayable - tcsPayable +
          gstReceivable + tdsReceivable - openingStock + closingStock;
  double get netProfit => grossProfit + otherIncome - indirectExpenses;
}

enum _Kind { plus, minus, head, total, sub }

class ProfitLossView extends StatefulWidget {
  final PnlData Function(DateTime from, DateTime to, String? branch) compute;
  final DateTime initialFrom;
  final DateTime initialTo;
  final String? initialBranch;

  const ProfitLossView({
    super.key,
    required this.compute,
    required this.initialFrom,
    required this.initialTo,
    this.initialBranch,
  });

  @override
  State<ProfitLossView> createState() => _ProfitLossViewState();
}

class _ProfitLossViewState extends State<ProfitLossView> {
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF2F4F7);
  static const Color kGreen = Color(0xFF0E9F6E);
  static const Color kRed = Color(0xFFE5484D);
  static const Color kBlue = Color(0xFF2F6FE4);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  final _d = DateFormat('dd/MM/yyyy');

  late DateTime _from = widget.initialFrom;
  late DateTime _to = widget.initialTo;
  late String? _branch = normalizeBranch(widget.initialBranch);
  bool _accounting = false;
  bool _busy = false;

  PnlData get _p => widget.compute(_from, _to, _branch);

  /// (label, amount, kind) in Vyapar's order.
  List<(String, double, _Kind)> _lines(PnlData p) => [
    ('Sale (+)', p.sale, _Kind.plus),
    ('Credit Note (-)', p.creditNote, _Kind.minus),
    ('Sale FA (+)', 0, _Kind.plus),
    ('Purchase (-)', p.purchase, _Kind.minus),
    ('Debit Note (+)', p.debitNote, _Kind.plus),
    ('Purchase FA (-)', 0, _Kind.minus),
    ('Direct Expenses(-)', 0, _Kind.head),
    ('Other Direct Expenses (-)', p.directExpenses, _Kind.minus),
    ('Payment-in Discount (-)', p.paymentInDiscount, _Kind.minus),
    ('Tax Payable (-)', 0, _Kind.head),
    ('GST Payable (-)', p.gstPayable, _Kind.minus),
    ('TCS Payable (-)', p.tcsPayable, _Kind.minus),
    ('Tax Receivable (+)', 0, _Kind.head),
    ('GST Receivable (+)', p.gstReceivable, _Kind.plus),
    ('TDS Receivable (+)', p.tdsReceivable, _Kind.plus),
    ('Opening Stock (-)', p.openingStock, _Kind.minus),
    ('Closing Stock (+)', p.closingStock, _Kind.plus),
    ('Opening Stock FA (-)', 0, _Kind.minus),
    ('Closing Stock FA (+)', 0, _Kind.plus),
    ('Gross Profit', p.grossProfit, _Kind.total),
    ('Other Income (+)', p.otherIncome, _Kind.plus),
    ('Indirect Expenses(-)', 0, _Kind.head),
    ('Other Expense (-)', p.indirectExpenses, _Kind.minus),
    ('Loan Interest Expense (-)', 0, _Kind.minus),
    ('Loan Processing Fee Expense (-)', 0, _Kind.minus),
    ('Loan Charges Expense (-)', 0, _Kind.minus),
    ('Net Profit', p.netProfit, _Kind.total),
  ];

  bool _isSub(String label) => const {
    'Other Direct Expenses (-)', 'Payment-in Discount (-)', 'GST Payable (-)', 'TCS Payable (-)',
    'GST Receivable (+)', 'TDS Receivable (+)', 'Other Expense (-)', 'Loan Interest Expense (-)',
    'Loan Processing Fee Expense (-)', 'Loan Charges Expense (-)',
  }.contains(label);

  /// Accounting view: (Debit side, Credit side) of the Trading and the P&L account.
  ((List<(String, double)>, List<(String, double)>), (List<(String, double)>, List<(String, double)>)) _accounts(
      PnlData p) {
    final gp = p.grossProfit;
    final tradeDr = <(String, double)>[
      ('Opening Stock', p.openingStock),
      ('Purchase (less Debit Note)', p.purchase - p.debitNote),
      ('Direct Expenses', p.directExpenses + p.paymentInDiscount),
      ('GST Payable (net)', p.gstPayable + p.tcsPayable - p.gstReceivable - p.tdsReceivable),
      if (gp >= 0) ('Gross Profit c/d', gp),
    ];
    final tradeCr = <(String, double)>[
      ('Sale (less Credit Note)', p.sale - p.creditNote),
      ('Closing Stock', p.closingStock),
      if (gp < 0) ('Gross Loss c/d', -gp),
    ];
    final np = p.netProfit;
    final plDr = <(String, double)>[
      if (gp < 0) ('Gross Loss b/d', -gp),
      ('Indirect Expenses', p.indirectExpenses),
      if (np >= 0) ('Net Profit', np),
    ];
    final plCr = <(String, double)>[
      if (gp >= 0) ('Gross Profit b/d', gp),
      ('Other Income', p.otherIncome),
      if (np < 0) ('Net Loss', -np),
    ];
    return ((tradeDr, tradeCr), (plDr, plCr));
  }

  Future<void> _pick(bool from) async {
    final d = await showLightDatePicker(
        context: context,
        initialDate: from ? _from : _to,
        firstDate: from ? null : _from,
        helpText: from ? 'From date' : 'To date');
    if (d == null) return;
    setState(() {
      if (from) {
        _from = d;
        if (_to.isBefore(d)) _to = d;
      } else {
        _to = d;
      }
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

  String get _period => '${_d.format(_from)} to ${_d.format(_to)}'
      '${_branch == null ? '' : '  ·  ${branchDisplayName(_branch)}'}';
  String get _stem {
    final f = DateFormat('dd_MM_yy');
    return 'ProfitAndLoss_${f.format(_from)}_to_${f.format(_to)}';
  }

  Future<void> _excel() => _run(() async {
    final p = _p;
    final book = xl.Excel.createExcel();
    final sh = book['Profit and Loss'];
    final bold = xl.CellStyle(bold: true);
    sh.appendRow([xl.TextCellValue('Profit and Loss Report — $_period')]);
    sh.appendRow([xl.TextCellValue('')]);
    sh.appendRow([xl.TextCellValue('Particulars'), xl.TextCellValue('Amount')]);
    var r = 2;
    for (var c = 0; c < 2; c++) {
      sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r)).cellStyle = bold;
    }
    for (final l in _lines(p)) {
      r++;
      sh.appendRow([
        xl.TextCellValue(_isSub(l.$1) ? '    ${l.$1}' : l.$1),
        if (l.$3 != _Kind.head) xl.DoubleCellValue(double.parse(l.$2.toStringAsFixed(2))),
      ]);
      if (l.$3 == _Kind.total || l.$3 == _Kind.head) {
        sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: r)).cellStyle = bold;
      }
    }
    if (p.stockEstimated) {
      sh.appendRow([xl.TextCellValue('')]);
      sh.appendRow([xl.TextCellValue(_stockNote)]);
    }
    sh.setColumnWidth(0, 40);
    sh.setColumnWidth(1, 18);
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    await ExcelExportService.download(book.encode() ?? <int>[], '$_stem.xlsx');
    _snack('Excel exported');
  }, 'Excel export failed');

  Future<void> _print() => _run(() async {
    final p = _p;
    final nf = NumberFormat('#,##,##0.00', 'en_IN');
    String rs(double v) => '${v < 0 ? '-' : ''}Rs. ${nf.format(v.abs())}';
    const navy = PdfColor.fromInt(0xFF0A1628);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (_) => [
        pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
        pw.Text('Profit and Loss Report', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
        pw.Text(_period, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 12),
        pw.Container(
          color: const PdfColor.fromInt(0xFFF2F4F7),
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: pw.Row(children: [
            pw.Expanded(child: pw.Text('Particulars', style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
            pw.Text('Amount', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          ]),
        ),
        for (final l in _lines(p))
          pw.Container(
            padding: pw.EdgeInsets.fromLTRB(_isSub(l.$1) ? 18 : 6, 4, 6, 4),
            decoration: const pw.BoxDecoration(
                border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5))),
            child: pw.Row(children: [
              pw.Expanded(
                child: pw.Text(l.$1,
                    style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: l.$3 == _Kind.total ? pw.FontWeight.bold : pw.FontWeight.normal)),
              ),
              if (l.$3 != _Kind.head)
                pw.Text(rs(l.$2),
                    style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: l.$3 == _Kind.total ? pw.FontWeight.bold : pw.FontWeight.normal,
                        color: l.$3 == _Kind.minus
                            ? PdfColors.red700
                            : (l.$3 == _Kind.total && l.$2 < 0 ? PdfColors.red700 : PdfColors.green800))),
            ]),
          ),
        if (p.stockEstimated) ...[
          pw.SizedBox(height: 10),
          pw.Text(_stockNote, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
        ],
      ],
    ));
    final Uint8List bytes = await doc.save();
    await Printing.layoutPdf(name: '$_stem.pdf', onLayout: (_) async => bytes);
  }, 'Print failed');

  static const String _stockNote =
      'Opening / Closing Stock = New Products stock × purchase price, worked back from today using '
      'the purchases and the items sold in between (an estimate).';

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final p = _p;
    Widget dateBox(String label, DateTime d, bool from) => Row(mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: const TextStyle(color: kSub, fontSize: 13)),
      const SizedBox(width: 6),
      InkWell(
        onTap: () => _pick(from),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kBorder))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(_d.format(d), style: const TextStyle(color: kText, fontSize: 13.5)),
            const SizedBox(width: 6),
            const Icon(Icons.calendar_month_outlined, size: 17, color: kSub),
          ]),
        ),
      ),
    ]);
    Widget roundBtn(IconData i, String tip, Color c, VoidCallback f) => Tooltip(
      message: tip,
      child: InkWell(
        onTap: _busy ? null : f,
        customBorder: const CircleBorder(),
        child: Container(
          width: 38,
          height: 38,
          margin: const EdgeInsets.only(left: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 4, offset: const Offset(0, 1))],
          ),
          child: Icon(i, size: 20, color: c),
        ),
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
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                dateBox('From', _from, true),
                const SizedBox(width: 14),
                dateBox('To', _to, false),
              ]),
            ),
            const SizedBox(width: 12),
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _branch ?? '',
                dropdownColor: Colors.white,
                style: const TextStyle(color: kText, fontSize: 13),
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
            const Spacer(),
            if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            roundBtn(Icons.grid_on_rounded, 'Excel', const Color(0xFF1E9E48), _excel),
            roundBtn(Icons.print_rounded, 'Print', kRed, _print),
          ]),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(18, 12, 18, 4),
          child: Text('PROFIT AND LOSS REPORT', style: TextStyle(color: kText, fontSize: 14, fontWeight: FontWeight.w700)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
          child: Row(children: [
            const Text('View :  ', style: TextStyle(color: kText, fontSize: 13.5)),
            radio(false, 'Vyapar'),
            radio(true, 'Accounting'),
          ]),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: _accounting ? _accountingView(p) : _vyaparView(p),
          ),
        ),
        if (p.stockEstimated)
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 6, 18, 12),
            child: Text(_stockNote, style: TextStyle(color: kSub, fontSize: 11.5)),
          ),
      ]),
    );
  }

  Widget _vyaparView(PnlData p) {
    final lines = _lines(p);
    return Column(children: [
      Container(
        color: kHead,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: const Row(children: [
          Expanded(child: Text('Particulars', style: TextStyle(color: kSub, fontSize: 12.5, fontWeight: FontWeight.w600))),
          Text('Amount', style: TextStyle(color: kSub, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
      ),
      Expanded(
        child: ListView.builder(
          itemCount: lines.length,
          itemBuilder: (_, i) {
            final (label, v, kind) = lines[i];
            final total = kind == _Kind.total;
            final color = kind == _Kind.minus
                ? kRed
                : (kind == _Kind.plus ? kGreen : (v < 0 ? kRed : kGreen));
            return Container(
              color: total ? const Color(0xFFEFF5FF) : (i.isOdd ? const Color(0xFFFAFBFD) : Colors.white),
              padding: EdgeInsets.fromLTRB(_isSub(label) ? 26 : 10, total ? 12 : 9, 10, total ? 12 : 9),
              child: Row(children: [
                Expanded(
                  child: Text(label,
                      style: TextStyle(
                          color: kText,
                          fontSize: total ? 14 : 13,
                          fontWeight: total ? FontWeight.w800 : (kind == _Kind.head ? FontWeight.w600 : FontWeight.w400))),
                ),
                if (kind != _Kind.head)
                  Text(_money.format(v),
                      style: TextStyle(color: color, fontSize: total ? 14 : 13, fontWeight: total ? FontWeight.w800 : FontWeight.w500)),
              ]),
            );
          },
        ),
      ),
    ]);
  }

  Widget _accountingView(PnlData p) {
    final ((tDr, tCr), (pDr, pCr)) = _accounts(p);
    Widget side(String title, List<(String, double)> rows, double total) => Expanded(
      child: Container(
        decoration: BoxDecoration(border: Border.all(color: kBorder)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            color: kHead,
            padding: const EdgeInsets.all(9),
            child: Text(title, style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 13)),
          ),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(children: [
                Expanded(child: Text(r.$1, style: const TextStyle(color: kText, fontSize: 13))),
                Text(_money.format(r.$2), style: const TextStyle(color: kText, fontSize: 13)),
              ]),
            ),
          const Divider(height: 1, color: kBorder),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(children: [
              const Expanded(child: Text('Total', style: TextStyle(color: kText, fontWeight: FontWeight.w800))),
              Text(_money.format(total), style: const TextStyle(color: kText, fontWeight: FontWeight.w800)),
            ]),
          ),
        ]),
      ),
    );
    double sum(List<(String, double)> l) => l.fold(0.0, (s, r) => s + r.$2);
    final tTotal = sum(tDr) > sum(tCr) ? sum(tDr) : sum(tCr);
    final pTotal = sum(pDr) > sum(pCr) ? sum(pDr) : sum(pCr);
    return ListView(children: [
      const Text('Trading Account', style: TextStyle(color: kText, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        side('Dr. (Particulars)', tDr, tTotal),
        side('Cr. (Particulars)', tCr, tTotal),
      ]),
      const SizedBox(height: 18),
      const Text('Profit & Loss Account', style: TextStyle(color: kText, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        side('Dr. (Particulars)', pDr, pTotal),
        side('Cr. (Particulars)', pCr, pTotal),
      ]),
      const SizedBox(height: 14),
      Text('Net ${p.netProfit >= 0 ? 'Profit' : 'Loss'}: ${_money.format(p.netProfit.abs())}',
          style: TextStyle(color: p.netProfit >= 0 ? kGreen : kRed, fontSize: 15, fontWeight: FontWeight.w800)),
    ]);
  }
}
