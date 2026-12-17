// lib/screens/reports/bill_wise_profit_view.dart
//
// Reports → Details → "Bill Wise Profit" — Vyapar-style.
//
//   From [01/12/2026] To [16/12/2026]                           [xls] [print]
//   PROFIT ON SALE INVOICES     FILTERS [Party filter]  [All Firms ⌄]
//   DATE ≡ | INVOICE NO ≡ | PARTY | TOTAL SALE AMOUNT | PROFIT (+) / LOSS (-) ≡ | DETAILS (Show >)
//   Summary: Total Sale Amount ₹ …   Total Profit(+)/Loss(-) ₹ …
//
// Profit (same as Vyapar) = bill total − items' GST − purchase cost of the
// items (GST on shipping is not taken out, like Vyapar).
// Shipping / other charges stay in the profit. Cost = New Product purchase
// price (else last purchase price of that item name); 0 when unknown.
// Cancelled sales are not listed.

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

class BillProfitLine {
  final String name;
  final int qty;
  final double saleAmount; // without tax, after discount
  final double tax;
  final double unitCost;
  final bool costKnown;
  const BillProfitLine({
    required this.name,
    required this.qty,
    required this.saleAmount,
    required this.tax,
    required this.unitCost,
    required this.costKnown,
  });
  double get cost => unitCost * qty;
  double get profit => saleAmount - cost;
}

class BillProfitRow {
  final DateTime date;
  final String invoiceNo;
  final String party;
  final double total; // bill total incl. tax
  final double tax; // GST on the items (not on shipping — like Vyapar)
  final double otherCharges; // shipping / round off kept as profit
  final List<BillProfitLine> lines;
  final String? branch;
  const BillProfitRow({
    required this.date,
    required this.invoiceNo,
    required this.party,
    required this.total,
    required this.tax,
    required this.otherCharges,
    required this.lines,
    this.branch,
  });
  double get cost => lines.fold(0.0, (s, l) => s + l.cost);
  double get profit => total - tax - cost;
}

class BillWiseProfitView extends StatefulWidget {
  final List<BillProfitRow> rows;
  final DateTime initialFrom;
  final DateTime initialTo;
  final String? initialBranch;

  /// When the Vyapar item costs were imported (null = never).
  final DateTime? vyaparCostsDate;

  /// Opens "Import Item Costs from Vyapar" and reloads.
  final Future<void> Function()? onImportCosts;

  const BillWiseProfitView({
    super.key,
    required this.rows,
    this.vyaparCostsDate,
    this.onImportCosts,
    required this.initialFrom,
    required this.initialTo,
    this.initialBranch,
  });

  @override
  State<BillWiseProfitView> createState() => _BillWiseProfitViewState();
}

class _BillWiseProfitViewState extends State<BillWiseProfitView> {
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF5F7FA);
  static const Color kBlue = Color(0xFF1F6FD8);
  static const Color kGreen = Color(0xFF0E9F6E);
  static const Color kRed = Color(0xFFE5484D);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  final _d = DateFormat('dd/MM/yyyy');

  late DateTime _from = widget.initialFrom;
  late DateTime _to = widget.initialTo;
  late String? _branch = normalizeBranch(widget.initialBranch);
  final _party = TextEditingController();
  String _sort = 'date';
  bool _asc = true;
  bool _busy = false;

  @override
  void dispose() {
    _party.dispose();
    super.dispose();
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  List<BillProfitRow> get _rows {
    final q = _party.text.trim().toLowerCase();
    final l = widget.rows.where((r) {
      final x = _day(r.date);
      if (x.isBefore(_day(_from)) || x.isAfter(_day(_to))) return false;
      if (_branch != null && normalizeBranch(r.branch) != _branch) return false;
      return q.isEmpty || r.party.toLowerCase().contains(q);
    }).toList();
    int cmp(BillProfitRow a, BillProfitRow b) => switch (_sort) {
      'no' => (int.tryParse(a.invoiceNo) ?? 0) != (int.tryParse(b.invoiceNo) ?? 0)
          ? (int.tryParse(a.invoiceNo) ?? 0).compareTo(int.tryParse(b.invoiceNo) ?? 0)
          : a.invoiceNo.compareTo(b.invoiceNo),
      'profit' => a.profit.compareTo(b.profit),
      _ => a.date.compareTo(b.date) != 0
          ? a.date.compareTo(b.date)
          : (int.tryParse(a.invoiceNo) ?? 0).compareTo(int.tryParse(b.invoiceNo) ?? 0),
    };
    l.sort((a, b) => _asc ? cmp(a, b) : cmp(b, a));
    return l;
  }

  void _toggleSort(String k) => setState(() {
    if (_sort == k) {
      _asc = !_asc;
    } else {
      _sort = k;
      _asc = k == 'date' || k == 'no';
    }
  });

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

  String get _stem {
    final f = DateFormat('dd_MM_yy');
    return 'BillWiseProfit_${f.format(_from)}_to_${f.format(_to)}';
  }

  // ── Excel ───────────────────────────────────────────────────────────────
  Future<void> _excel() async {
    final rows = _rows;
    if (rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    await _run(() async {
      final book = xl.Excel.createExcel();
      final bold = xl.CellStyle(bold: true);
      xl.CellValue t(String s) => xl.TextCellValue(s);
      xl.CellValue n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
      final sh = book['Bill Wise Profit'];
      sh.appendRow([t('Profit on Sale Invoices — ${_d.format(_from)} to ${_d.format(_to)}'
          '${_branch == null ? '' : ' — ${branchDisplayName(_branch)}'}')]);
      sh.appendRow([t('')]);
      const h = ['Date', 'Invoice No', 'Party', 'Total Sale Amount', 'Tax', 'Purchase Cost', 'Profit (+) / Loss (-)'];
      sh.appendRow([for (final c in h) t(c)]);
      for (var c = 0; c < h.length; c++) {
        sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 2)).cellStyle = bold;
      }
      double ts = 0, tp = 0;
      for (final r in rows) {
        ts += r.total;
        tp += r.profit;
        sh.appendRow([t(_d.format(r.date)), t(r.invoiceNo), t(r.party), n(r.total), n(r.tax), n(r.cost), n(r.profit)]);
      }
      sh.appendRow([t('')]);
      sh.appendRow([t('Total Sale Amount'), n(ts)]);
      sh.appendRow([t('Total Profit(+)/Loss(-)'), n(tp)]);
      for (var c = 0; c < h.length; c++) {
        sh.setColumnWidth(c, c == 2 ? 28 : 18);
      }

      final it = book['Item Profit'];
      const ih = ['Date', 'Invoice No', 'Party', 'Item', 'Qty', 'Sale Amount (w/o tax)', 'Purchase Price', 'Cost', 'Profit'];
      it.appendRow([for (final c in ih) t(c)]);
      for (var c = 0; c < ih.length; c++) {
        it.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = bold;
      }
      for (final r in rows) {
        for (final l in r.lines) {
          it.appendRow([
            t(_d.format(r.date)), t(r.invoiceNo), t(r.party), t(l.name), xl.IntCellValue(l.qty),
            n(l.saleAmount), n(l.unitCost), n(l.cost), n(l.profit),
          ]);
        }
        if (r.otherCharges.abs() > 0.005) {
          it.appendRow([t(_d.format(r.date)), t(r.invoiceNo), t(r.party), t('Shipping / other charges'), null,
            n(r.otherCharges), null, null, n(r.otherCharges)]);
        }
      }
      for (var c = 0; c < ih.length; c++) {
        it.setColumnWidth(c, c == 3 ? 36 : 15);
      }
      if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
      await ExcelExportService.download(book.encode() ?? <int>[], '$_stem.xlsx');
      _snack('Excel exported (${rows.length} bills)');
    }, 'Excel export failed');
  }

  // ── Print ───────────────────────────────────────────────────────────────
  Future<void> _print() async {
    final rows = _rows;
    if (rows.isEmpty) {
      _snack('Nothing to print', error: true);
      return;
    }
    await _run(() async {
      final nf = NumberFormat('#,##,##0.00', 'en_IN');
      String rs(double v) => '${v < 0 ? '-' : ''}Rs. ${nf.format(v.abs())}';
      double ts = 0, tp = 0;
      for (final r in rows) {
        ts += r.total;
        tp += r.profit;
      }
      const navy = PdfColor.fromInt(0xFF0A1628);
      final doc = pw.Document();
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(26),
        build: (_) => [
          pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
          pw.Text('Profit on Sale Invoices', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
          pw.Text('${_d.format(_from)} to ${_d.format(_to)}  ·  ${_branch == null ? 'All Firms' : branchDisplayName(_branch)}'
              '${_party.text.trim().isEmpty ? '' : '  ·  Party: ${_party.text.trim()}'}',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: ['Date', 'Invoice No', 'Party', 'Total Sale Amount', 'Profit (+) / Loss (-)'],
            data: [
              for (final r in rows) [_d.format(r.date), r.invoiceNo, r.party, rs(r.total), rs(r.profit)],
            ],
            headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: navy),
            cellStyle: const pw.TextStyle(fontSize: 9),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
            cellAlignments: {3: pw.Alignment.centerRight, 4: pw.Alignment.centerRight},
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          ),
          pw.SizedBox(height: 12),
          pw.Text('Summary', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Text('Total Sale Amount: ${rs(ts)}'),
          pw.Text('Total Profit(+)/Loss(-): ${rs(tp)}',
              style: pw.TextStyle(color: tp < 0 ? PdfColors.red700 : PdfColors.green700, fontWeight: pw.FontWeight.bold)),
        ],
      ));
      final Uint8List bytes = await doc.save();
      await Printing.layoutPdf(name: '$_stem.pdf', onLayout: (_) async => bytes);
    }, 'Print failed');
  }

  // ── Details popup ───────────────────────────────────────────────────────
  void _show(BillProfitRow r) {
    Widget cell(String s, {int flex = 1, bool right = false, bool bold = false, Color color = kText}) => Expanded(
      flex: flex,
      child: Text(s,
          textAlign: right ? TextAlign.right : TextAlign.left,
          style: TextStyle(color: color, fontSize: 12.5, fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
    );
    Widget line(List<Widget> c, {Color? bg}) => Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(children: c),
    );
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 560),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(
                  child: Text('Invoice ${r.invoiceNo}  ·  ${r.party}  ·  ${_d.format(r.date)}',
                      style: const TextStyle(color: kText, fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                IconButton(
                    icon: const Icon(Icons.close_rounded, color: kSub), onPressed: () => Navigator.pop(ctx)),
              ]),
              const SizedBox(height: 8),
              line([
                cell('ITEM', flex: 4, bold: true, color: kSub),
                cell('QTY', right: true, bold: true, color: kSub),
                cell('SALE (W/O TAX)', flex: 2, right: true, bold: true, color: kSub),
                cell('PURCHASE PRICE', flex: 2, right: true, bold: true, color: kSub),
                cell('PROFIT', flex: 2, right: true, bold: true, color: kSub),
              ], bg: kHead),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final l in r.lines)
                    line([
                      cell(l.name, flex: 4),
                      cell('${l.qty}', right: true),
                      cell(_money.format(l.saleAmount), flex: 2, right: true),
                      cell(l.costKnown ? _money.format(l.unitCost) : 'not set', flex: 2, right: true,
                          color: l.costKnown ? kText : kRed),
                      cell(_money.format(l.profit), flex: 2, right: true, color: l.profit < 0 ? kRed : kGreen),
                    ]),
                  if (r.otherCharges.abs() > 0.005)
                    line([
                      cell('Shipping / other charges', flex: 4, color: kSub),
                      cell('', right: true),
                      cell(_money.format(r.otherCharges), flex: 2, right: true),
                      cell('', flex: 2),
                      cell(_money.format(r.otherCharges), flex: 2, right: true, color: kGreen),
                    ]),
                ]),
              ),
              const Divider(color: kBorder),
              Wrap(spacing: 22, runSpacing: 6, children: [
                Text('Total: ${_money.format(r.total)}', style: const TextStyle(color: kText)),
                Text('Tax: ${_money.format(r.tax)}', style: const TextStyle(color: kText)),
                Text('Purchase Cost: ${_money.format(r.cost)}', style: const TextStyle(color: kText)),
                Text('Profit: ${_money.format(r.profit)}',
                    style: TextStyle(color: r.profit < 0 ? kRed : kGreen, fontWeight: FontWeight.w700)),
              ]),
              if (r.lines.any((l) => !l.costKnown))
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('"not set" = item not in the Vyapar cost list / New Products / Purchases — counted as 0 cost.',
                      style: TextStyle(color: kSub, fontSize: 11.5)),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    double ts = 0, tp = 0;
    for (final r in rows) {
      ts += r.total;
      tp += r.profit;
    }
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
            if (widget.onImportCosts != null)
              Tooltip(
                message: widget.vyaparCostsDate == null
                    ? 'Use the same item cost as Vyapar (from its Stock Summary Excel)'
                    : 'Vyapar item costs imported ${DateFormat('dd/MM/yyyy hh:mm a').format(widget.vyaparCostsDate!)} — import again',
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: kBlue,
                    backgroundColor: const Color(0xFFE6F0FB),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                  onPressed: _busy ? null : widget.onImportCosts,
                  icon: Icon(widget.vyaparCostsDate == null ? Icons.price_change_outlined : Icons.check_circle_outline_rounded,
                      size: 18),
                  label: Text(widget.vyaparCostsDate == null ? 'Import Item Costs from Vyapar' : 'Vyapar costs ✓',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
            if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            roundBtn(Icons.grid_on_rounded, 'Excel', const Color(0xFF1E9E48), _excel),
            roundBtn(Icons.print_rounded, 'Print', kRed, _print),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('PROFIT ON SALE INVOICES',
                style: TextStyle(color: kText, fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Row(children: [
              const Text('FILTERS', style: TextStyle(color: kSub, fontSize: 10.5, fontWeight: FontWeight.w600)),
              const SizedBox(width: 14),
              SizedBox(
                width: 200,
                height: 32,
                child: TextField(
                  controller: _party,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(color: kText, fontSize: 12.5),
                  cursorColor: kBlue,
                  decoration: InputDecoration(
                    hintText: 'Party filter',
                    hintStyle: const TextStyle(color: kSub, fontSize: 12),
                    filled: true,
                    fillColor: Colors.white,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(2), borderSide: const BorderSide(color: kBorder)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(2), borderSide: const BorderSide(color: kBlue)),
                  ),
                ),
              ),
            ]),
          ]),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Column(children: [
              _header(),
              Expanded(
                child: rows.isEmpty
                    ? const Center(child: Text('No sale invoices in these dates', style: TextStyle(color: kSub)))
                    : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => _row(rows[i], i)),
              ),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Summary', style: TextStyle(color: kText, fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Total Sale Amount: ${_money.format(ts)}', style: const TextStyle(color: kText, fontSize: 13.5)),
            Text.rich(TextSpan(children: [
              const TextSpan(text: 'Total Profit(+)/Loss(-): ', style: TextStyle(color: kText, fontSize: 13.5)),
              TextSpan(
                  text: _money.format(tp),
                  style: TextStyle(color: tp < 0 ? kRed : kGreen, fontSize: 13.5, fontWeight: FontWeight.w700)),
            ])),
          ]),
        ),
      ]),
    );
  }

  static const _flex = [12, 10, 20, 14, 15, 10];

  Widget _header() {
    Widget h(int i, String t, {String? sortKey, bool right = false}) => Expanded(
      flex: _flex[i],
      child: InkWell(
        onTap: sortKey == null ? null : () => _toggleSort(sortKey),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: const BoxDecoration(border: Border(right: BorderSide(color: kBorder))),
          child: Row(
            mainAxisAlignment: right ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(t,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: kText, fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
              if (sortKey != null) ...[
                const SizedBox(width: 6),
                Icon(
                  _sort == sortKey ? (_asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded) : Icons.sort_rounded,
                  size: 15,
                  color: _sort == sortKey ? kBlue : kSub,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return Container(
      color: kHead,
      child: Row(children: [
        h(0, 'DATE', sortKey: 'date'),
        h(1, 'INVOICE NO', sortKey: 'no'),
        h(2, 'PARTY'),
        h(3, 'TOTAL SALE AMOUNT'),
        h(4, 'PROFIT (+) / LOSS (-)', sortKey: 'profit'),
        h(5, 'DETAILS'),
      ]),
    );
  }

  Widget _row(BillProfitRow r, int i) {
    Widget c(int k, String s, {Color color = kText}) => Expanded(
      flex: _flex[k],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 13)),
      ),
    );
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: i.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
        border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
      ),
      child: Row(children: [
        c(0, _d.format(r.date)),
        c(1, r.invoiceNo),
        c(2, r.party),
        c(3, _money.format(r.total)),
        c(4, _money.format(r.profit), color: r.profit < -0.005 ? kRed : kGreen),
        Expanded(
          flex: _flex[5],
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _show(r),
              child: const Text('Show >', style: TextStyle(color: kBlue, fontSize: 13)),
            ),
          ),
        ),
      ]),
    );
  }
}
