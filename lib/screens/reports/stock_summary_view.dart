// lib/screens/reports/stock_summary_view.dart
//
// Reports → Details → "Stock summary" — Vyapar-style.
//
//   FILTERS [All Categories ⌄] [All Firms ⌄] [ ] Show items in stock  [search]   [xls] [print]
//   STOCK SUMMARY
//   # | Item Name | Sale Price | Purchase Price | Stock Qty | Available Qty For Sale | Reserved Qty | Stock Value
//   Total ..................................... qty ........ qty ........ 0 ........ value
//
// Source: New Products. With "All Firms" the same item in CDA Admin and
// CDA Ops is shown as ONE row (quantities and values added), like Vyapar.
// Stock Value = stored stock value (set by the Vyapar import), else
// qty × purchase price.
//
// "Import from Vyapar" → clears the New Products stock and writes the
// Vyapar Stock Summary Excel (VyaparStockImportService). A JSON backup of
// the old stock is downloaded first.

import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/vyapar_item_cost_service.dart';
import 'package:cda_inventory/services/vyapar_stock_import_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

class _Item {
  final String name;
  final String category;
  double sale = 0, purchase = 0, qty = 0, value = 0;
  _Item(this.name, this.category);
}

class StockSummaryView extends StatefulWidget {
  final List<NewProduct> products;
  final String? initialBranch;

  /// Switch this report to the Inventory stock (the old table).
  final VoidCallback? onShowInventory;

  /// Reload New Products after a Vyapar import.
  final Future<void> Function()? onReload;

  const StockSummaryView({super.key, required this.products, this.initialBranch, this.onShowInventory, this.onReload});

  @override
  State<StockSummaryView> createState() => _StockSummaryViewState();
}

class _StockSummaryViewState extends State<StockSummaryView> {
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF2F4F7);
  static const Color kGreen = Color(0xFF0E9F6E);
  static const Color kRed = Color(0xFFE5484D);
  static const Color kBlue = Color(0xFF2F6FE4);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  late String? _branch = normalizeBranch(widget.initialBranch);
  String? _category;
  bool _inStockOnly = false;
  final _search = TextEditingController();
  String _sort = 'name';
  bool _asc = true;
  bool _busy = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _cat(NewProduct p) => p.category.trim().isEmpty ? 'Uncategorised' : p.category.trim();

  List<_Item> get _items {
    final m = <String, _Item>{};
    for (final p in widget.products) {
      if (_branch != null && normalizeBranch(p.branch) != _branch) continue;
      if (_category != null && _cat(p) != _category) continue;
      final k = p.productName.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      final it = m.putIfAbsent(k, () => _Item(p.productName.trim(), _cat(p)));
      if (it.sale == 0) it.sale = p.salePrice;
      if (it.purchase == 0) it.purchase = p.purchaseCost;
      it.qty += p.quantity;
      if (p.quantity > 0) it.value += NewProductService.stockValueOf(p);
    }
    final q = _search.text.trim().toLowerCase();
    final l = m.values.where((i) {
      if (_inStockOnly && i.qty <= 0) return false;
      return q.isEmpty || i.name.toLowerCase().contains(q) || i.category.toLowerCase().contains(q);
    }).toList();
    int cmp(_Item a, _Item b) => switch (_sort) {
      'sale' => a.sale.compareTo(b.sale),
      'purchase' => a.purchase.compareTo(b.purchase),
      'qty' => a.qty.compareTo(b.qty),
      'value' => a.value.compareTo(b.value),
      _ => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    };
    l.sort((a, b) => _asc ? cmp(a, b) : cmp(b, a));
    return l;
  }

  String _q(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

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

  // ── Import from Vyapar (Clear & Import) ────────────────────────────────
  Future<void> _import() async {
    final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    if (res == null || res.files.isEmpty || res.files.single.bytes == null) return;
    List<VyItemCost> rows;
    try {
      rows = VyaparStockImportService.parse(res.files.single.bytes!);
    } catch (e) {
      _snack(e is FormatException ? e.message : 'Could not read the file: $e', error: true);
      return;
    }
    final plan = VyaparStockImportService.plan(rows, widget.products);
    if (!mounted) return;
    var agreed = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        Widget line(String l, String v, {Color c = kText, bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(l, style: const TextStyle(color: kSub, fontSize: 13))),
            Text(v, style: TextStyle(color: c, fontSize: 13, fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
          ]),
        );
        Widget names(String title, List<String> list) => list.isEmpty
            ? const SizedBox.shrink()
            : Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$title (${list.length})', style: const TextStyle(color: kText, fontSize: 12.5, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Container(
              constraints: const BoxConstraints(maxHeight: 110),
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: kHead, borderRadius: BorderRadius.circular(6)),
              child: SingleChildScrollView(
                child: Text(list.join('\n'), style: const TextStyle(color: kText, fontSize: 12, height: 1.4)),
              ),
            ),
          ]),
        );
        return AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Clear stock & import from Vyapar', style: TextStyle(color: kText, fontSize: 17)),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                line('Items in Vyapar file', '${plan.rows.length}'),
                line('Found in app (stock replaced)', '${plan.matched}'),
                line('New items (will be added)', '${plan.newItems.length}', c: kBlue),
                line('App items not in file with stock (set to 0)', '${plan.clearedWithStock.length}', c: kRed),
                const Divider(color: kBorder),
                line('App now', '${_q(plan.appQty)} qty  ·  ${_money.format(plan.appValue)}'),
                line('After import (Vyapar)', '${_q(plan.vyQty)} qty  ·  ${_money.format(plan.vyValue)}', c: kGreen, bold: true),
                names('New items', [for (final r in plan.newItems) '${r.name}  (${_q(r.stockQty)})']),
                names('Will become 0', [for (final p in plan.clearedWithStock) '${p.productName}  (${p.quantity})']),
                names('Decimal qty (rounded)', [for (final r in plan.fractional) '${r.name}  ${_q(r.stockQty)} → ${r.stockQty.round()}']),
                const SizedBox(height: 12),
                const Text(
                  'A backup of the old stock (JSON) downloads first. Sales, purchases and bills are not changed — only New Products stock, sale price, purchase price and stock value.',
                  style: TextStyle(color: kSub, fontSize: 12, height: 1.4),
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: () => setD(() => agreed = !agreed),
                  child: Row(children: [
                    Checkbox(
                      value: agreed,
                      onChanged: (v) => setD(() => agreed = v ?? false),
                      activeColor: kRed,
                      side: const BorderSide(color: kRed, width: 1.5),
                    ),
                    const Expanded(
                      child: Text('Yes, clear the app stock and use the Vyapar stock',
                          style: TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w600)),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: kRed, disabledBackgroundColor: const Color(0xFFF3B4B6)),
              onPressed: agreed ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Clear & Import', style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      }),
    );
    if (ok != true) return;
    await _run(() async {
      await VyaparStockImportService.backup(widget.products);
      final (u, a, c) = await VyaparStockImportService.apply(rows, widget.products);
      await widget.onReload?.call();
      _snack('Stock imported: $u updated, $a added, $c cleared');
    }, 'Stock import failed');
  }

  String get _stem => 'StockSummaryReport_${DateFormat('dd_MM_yy').format(DateTime.now())}';
  String get _filters => [
    _branch == null ? 'All Firms' : branchDisplayName(_branch),
    _category ?? 'All Categories',
    if (_inStockOnly) 'Items in stock',
  ].join('  ·  ');

  Future<void> _excel() => _run(() async {
    final items = _items;
    final book = xl.Excel.createExcel();
    final sh = book['Stock Summary Report'];
    final bold = xl.CellStyle(bold: true);
    xl.CellValue t(String s) => xl.TextCellValue(s);
    xl.CellValue n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
    sh.appendRow([t('Stock Summary — ${DateFormat('dd/MM/yyyy').format(DateTime.now())} — $_filters')]);
    sh.appendRow([t('')]);
    const h = ['Item Name', 'Sale Price', 'Purchase Price', 'Stock Quantity', 'Available Quantity for Sale',
      'Reserved Quantity', 'Stock Value'];
    sh.appendRow([for (final c in h) t(c)]);
    for (var c = 0; c < h.length; c++) {
      sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 2)).cellStyle = bold;
    }
    double tq = 0, tv = 0;
    for (final i in items) {
      tq += i.qty;
      tv += i.value;
      sh.appendRow([t(i.name), n(i.sale), n(i.purchase), n(i.qty), n(i.qty), n(0), n(i.value)]);
    }
    sh.appendRow([t('')]);
    sh.appendRow([null, null, t('Total'), n(tq), n(tq), n(0), n(tv)]);
    sh.setColumnWidth(0, 44);
    for (var c = 1; c < h.length; c++) {
      sh.setColumnWidth(c, 16);
    }
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    await ExcelExportService.download(book.encode() ?? <int>[], '$_stem.xlsx');
    _snack('Excel exported (${items.length} items)');
  }, 'Excel export failed');

  Future<void> _print() => _run(() async {
    final items = _items;
    final nf = NumberFormat('#,##,##0.00', 'en_IN');
    double tq = 0, tv = 0;
    for (final i in items) {
      tq += i.qty;
      tv += i.value;
    }
    const navy = PdfColor.fromInt(0xFF0A1628);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      build: (_) => [
        pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
        pw.Text('Stock Summary', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
        pw.Text('${DateFormat('dd/MM/yyyy').format(DateTime.now())}  ·  $_filters  ·  ${items.length} items',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: ['#', 'Item Name', 'Sale Price', 'Purchase Price', 'Stock Qty', 'Stock Value'],
          data: [
            for (var k = 0; k < items.length; k++)
              [
                '${k + 1}',
                items[k].name,
                nf.format(items[k].sale),
                nf.format(items[k].purchase),
                _q(items[k].qty),
                nf.format(items[k].value),
              ],
            ['', 'Total', '', '', _q(tq), nf.format(tv)],
          ],
          headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: navy),
          cellStyle: const pw.TextStyle(fontSize: 7.8),
          oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
          cellAlignments: {for (final c in [2, 3, 4, 5]) c: pw.Alignment.centerRight},
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        ),
      ],
    ));
    final Uint8List bytes = await doc.save();
    await Printing.layoutPdf(name: '$_stem.pdf', onLayout: (_) async => bytes);
  }, 'Print failed');

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final items = _items;
    double tq = 0, tv = 0;
    for (final i in items) {
      tq += i.qty;
      tv += i.value;
    }
    final cats = <String>{for (final p in widget.products) _cat(p)}.toList()..sort();

    Widget box(Widget child) => Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
      child: DropdownButtonHideUnderline(child: child),
    );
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
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
          child: Row(children: [
            Expanded(
              child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                const Text('FILTERS', style: TextStyle(color: kSub, fontSize: 11, fontWeight: FontWeight.w600)),
                box(DropdownButton<String>(
                  value: _category ?? '',
                  dropdownColor: Colors.white,
                  menuMaxHeight: 420,
                  style: const TextStyle(color: kText, fontSize: 13),
                  iconEnabledColor: kText,
                  items: [
                    const DropdownMenuItem(value: '', child: Text('All Categories', style: TextStyle(color: kText))),
                    for (final c in cats) DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(color: kText))),
                  ],
                  onChanged: (v) => setState(() => _category = (v == null || v.isEmpty) ? null : v),
                )),
                box(DropdownButton<String>(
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
                )),
                InkWell(
                  onTap: () => setState(() => _inStockOnly = !_inStockOnly),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_inStockOnly ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                        size: 20, color: _inStockOnly ? kBlue : kSub),
                    const SizedBox(width: 6),
                    const Text('Show items in stock', style: TextStyle(color: kText, fontSize: 12.5)),
                  ]),
                ),
                SizedBox(
                  width: 220,
                  height: 34,
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(color: kText, fontSize: 13),
                    cursorColor: kBlue,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kSub),
                      hintText: 'Search item',
                      hintStyle: const TextStyle(color: kSub, fontSize: 12.5),
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBorder)),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBlue)),
                    ),
                  ),
                ),
              ]),
            ),
            if (widget.onShowInventory != null)
              TextButton(
                onPressed: widget.onShowInventory,
                child: const Text('Inventory stock ›', style: TextStyle(color: kBlue, fontSize: 12.5)),
              ),
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: kBlue,
                backgroundColor: const Color(0xFFE6F0FB),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              onPressed: _busy ? null : _import,
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: const Text('Import from Vyapar', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 6),
            if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            roundBtn(Icons.grid_on_rounded, 'Excel', const Color(0xFF1E9E48), _excel),
            roundBtn(Icons.print_rounded, 'Print', kRed, _print),
          ]),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(18, 12, 18, 8),
          child: Text('STOCK SUMMARY', style: TextStyle(color: kText, fontSize: 14, fontWeight: FontWeight.w700)),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: LayoutBuilder(builder: (context, c) {
              final w = c.maxWidth < 900 ? 900.0 : c.maxWidth;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: w,
                  child: Column(children: [
                    _header(),
                    Expanded(
                      child: items.isEmpty
                          ? const Center(child: Text('No items', style: TextStyle(color: kSub)))
                          : ListView.builder(itemCount: items.length, itemBuilder: (_, i) => _row(items[i], i)),
                    ),
                    Container(
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(children: [
                        _cell(0, ''),
                        _cell(1, 'Total', bold: true),
                        _cell(2, ''),
                        _cell(3, ''),
                        _cell(4, _q(tq), color: kGreen, bold: true),
                        _cell(5, _q(tq), color: kGreen, bold: true),
                        _cell(6, '0', color: kRed, bold: true),
                        _cell(7, _money.format(tv), bold: true),
                      ]),
                    ),
                  ]),
                ),
              );
            }),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(18, 4, 18, 10),
          child: Text('From New Products. Stock Value = imported Vyapar value, else qty × purchase price. All Firms adds the same item of both firms.',
              style: TextStyle(color: kSub, fontSize: 11.5)),
        ),
      ]),
    );
  }

  static const _cols = [
    ('#', 4, false, ''),
    ('Item Name', 30, false, 'name'),
    ('Sale Price', 12, true, 'sale'),
    ('Purchase Price', 12, true, 'purchase'),
    ('Stock Qty', 10, true, 'qty'),
    ('Available Qty For Sale', 12, true, ''),
    ('Reserved Qty', 10, true, ''),
    ('Stock Value', 13, true, 'value'),
  ];

  Widget _cell(int c, String s, {Color color = kText, bool bold = false}) => Expanded(
    flex: _cols[c].$2,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(s,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: _cols[c].$3 ? TextAlign.right : TextAlign.left,
          style: TextStyle(color: color, fontSize: 12.8, fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
    ),
  );

  Widget _header() => Container(
    color: kHead,
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(children: [
      for (var i = 0; i < _cols.length; i++)
        Expanded(
          flex: _cols[i].$2,
          child: InkWell(
            onTap: _cols[i].$4.isEmpty
                ? null
                : () => setState(() {
              if (_sort == _cols[i].$4) {
                _asc = !_asc;
              } else {
                _sort = _cols[i].$4;
                _asc = _sort == 'name';
              }
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisAlignment: _cols[i].$3 ? MainAxisAlignment.end : MainAxisAlignment.start,
                children: [
                  Flexible(
                    child: Text(_cols[i].$1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: _cols[i].$3 ? TextAlign.right : TextAlign.left,
                        style: const TextStyle(color: kSub, fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                  if (_sort == _cols[i].$4 && _cols[i].$4.isNotEmpty)
                    Icon(_asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 13, color: kBlue),
                ],
              ),
            ),
          ),
        ),
    ]),
  );

  Widget _row(_Item it, int i) {
    final qc = it.qty > 0 ? kGreen : kRed;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        color: i.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
        border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
      ),
      child: Row(children: [
        _cell(0, '${i + 1}', color: kSub),
        _cell(1, it.name),
        _cell(2, _money.format(it.sale)),
        _cell(3, _money.format(it.purchase)),
        _cell(4, _q(it.qty), color: qc),
        _cell(5, _q(it.qty), color: qc),
        _cell(6, '0', color: kRed),
        _cell(7, _money.format(it.value)),
      ]),
    );
  }
}