// lib/screens/reports/overall_stock_report_screen.dart
//
// OVERALL STOCK SUMMARY — live from the New Products module.
//
//   • Totals: products, quantity, stock value (purchase), stock value
//     (sale), low stock, out of stock.
//   • Filters: stock level (High / In / Low / Out of stock), quantity
//     (0, 1, 2 … ≤5, ≤10, >10, custom range), category, branch, search
//     (name, code, brand, serial number), sort.
//   • Table: name, category, serial nos, qty, purchase price, sale price,
//     GST, stock value, sale value, status, branch. Tap a row to open it.
//   • Export: PDF / Excel of exactly what is on screen.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/new_product_category_service.dart';
import 'package:cda_inventory/services/stock_summary_report_service.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/pdf_export_service.dart';
import 'package:cda_inventory/screens/new_products/new_product_detail_screen.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

enum _Level { all, high, inStock, low, out }

enum _Sort { name, qtyLow, qtyHigh, valueHigh, category }

/// Quantity filter: one exact value, or a range (null = open end).
class _QtyFilter {
  final String label;
  final int? min;
  final int? max;
  const _QtyFilter(this.label, {this.min, this.max});

  bool get isAny => min == null && max == null;
  bool test(int q) => (min == null || q >= min!) && (max == null || q <= max!);
}

class OverallStockReportScreen extends StatefulWidget {
  const OverallStockReportScreen({super.key, this.initialBranch});

  /// null = all branches.
  final String? initialBranch;

  @override
  State<OverallStockReportScreen> createState() =>
      _OverallStockReportScreenState();
}

class _OverallStockReportScreenState extends State<OverallStockReportScreen> {
  static const Color _navy = Color(0xFF0A1628);
  static const Color _bg = Color(0xFFF0F4F8);
  static const Color _blue = Color(0xFF1E5FC8);
  static const Color _green = Color(0xFF00A96E);
  static const Color _amber = Color(0xFFE08E00);
  static const Color _red = Color(0xFFD62839);
  static const Color _purple = Color(0xFF6A4BC8);
  static const Color _teal = Color(0xFF00A884);

  /// "High stock" = at least this many units.
  static const int _highStockAt = 10;

  static const List<_QtyFilter> _qtyPresets = [
    _QtyFilter('Any qty'),
    _QtyFilter('Qty 0', min: 0, max: 0),
    _QtyFilter('Qty 1', min: 1, max: 1),
    _QtyFilter('Qty 2', min: 2, max: 2),
    _QtyFilter('Qty 3', min: 3, max: 3),
    _QtyFilter('Qty 4', min: 4, max: 4),
    _QtyFilter('Qty 5', min: 5, max: 5),
    _QtyFilter('Qty ≤ 2', max: 2),
    _QtyFilter('Qty ≤ 5', max: 5),
    _QtyFilter('Qty ≤ 10', max: 10),
    _QtyFilter('Qty > 10', min: 11),
    _QtyFilter('Qty > 50', min: 51),
  ];

  final NumberFormat _money = NumberFormat('#,##0.00', 'en_IN');
  final TextEditingController _searchCtrl = TextEditingController();

  List<NewProduct>? _products;
  List<String> _categories = const [];
  String? _error;
  bool _exporting = false;

  _Level _level = _Level.all;
  _QtyFilter _qty = _qtyPresets.first;
  String _category = 'All';
  String _branch = 'All';
  _Sort _sort = _Sort.name;
  String _query = '';

  @override
  void initState() {
    super.initState();
    if (widget.initialBranch != null && widget.initialBranch!.isNotEmpty) {
      _branch = widget.initialBranch!;
    }
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await NewProductService.getNewProducts(forceRefresh: true);
      List<String> cats = const [];
      try {
        cats = await NewProductCategoryService.getCategoryNames(forceRefresh: true);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _products = list;
        _categories = cats;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  // ── Filtering ─────────────────────────────────────────────────────────
  bool _levelOk(NewProduct p) {
    final st = StockSummaryReportService.statusOf(p);
    switch (_level) {
      case _Level.all:
        return true;
      case _Level.high:
        return p.quantity >= _highStockAt;
      case _Level.inStock:
        return st == NewProductService.stockIn;
      case _Level.low:
        return st == NewProductService.stockLow;
      case _Level.out:
        return st == NewProductService.stockOutOfStock;
    }
  }

  bool _categoryOk(NewProduct p) {
    if (_category == 'All') return true;
    if (_category == 'No Category') {
      return NewProductCategoryService.isUncategorized(p.category, _categories);
    }
    return NewProductCategoryService.matches(p.category, _category);
  }

  List<NewProduct> get _filtered {
    final q = _query.trim().toLowerCase();
    final list = (_products ?? const <NewProduct>[]).where((p) {
      if (!_levelOk(p)) return false;
      if (!_qty.test(p.quantity)) return false;
      if (!_categoryOk(p)) return false;
      if (_branch != 'All' && p.branch != _branch) return false;
      if (q.isNotEmpty) {
        final hay = [
          p.productName,
          p.productCode,
          p.brand,
          p.modelNumber,
          p.category,
          ...p.serialNumbers,
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    int byName(NewProduct a, NewProduct b) =>
        a.productName.toLowerCase().compareTo(b.productName.toLowerCase());
    switch (_sort) {
      case _Sort.name:
        list.sort(byName);
        break;
      case _Sort.qtyLow:
        list.sort((a, b) {
          final c = a.quantity.compareTo(b.quantity);
          return c != 0 ? c : byName(a, b);
        });
        break;
      case _Sort.qtyHigh:
        list.sort((a, b) {
          final c = b.quantity.compareTo(a.quantity);
          return c != 0 ? c : byName(a, b);
        });
        break;
      case _Sort.valueHigh:
        list.sort((a, b) => NewProductService.stockValueOf(b)
            .compareTo(NewProductService.stockValueOf(a)));
        break;
      case _Sort.category:
        list.sort((a, b) {
          final c = StockSummaryReportService.categoryOf(a)
              .toLowerCase()
              .compareTo(StockSummaryReportService.categoryOf(b).toLowerCase());
          return c != 0 ? c : byName(a, b);
        });
        break;
    }
    return list;
  }

  String _levelLabel(_Level l) {
    switch (l) {
      case _Level.all:
        return 'All';
      case _Level.high:
        return 'High Stock (≥$_highStockAt)';
      case _Level.inStock:
        return 'In Stock';
      case _Level.low:
        return 'Low Stock (1-${StockSummaryReportService.lowStockAt})';
      case _Level.out:
        return 'Out of Stock';
    }
  }

  String _sortLabel(_Sort s) {
    switch (s) {
      case _Sort.name:
        return 'Name A-Z';
      case _Sort.qtyLow:
        return 'Qty: Low to High';
      case _Sort.qtyHigh:
        return 'Qty: High to Low';
      case _Sort.valueHigh:
        return 'Stock Value: High to Low';
      case _Sort.category:
        return 'Category';
    }
  }

  /// One line that describes the active filters (goes into the files).
  String get _filterText {
    final parts = <String>[
      'Stock: ${_levelLabel(_level)}',
      if (!_qty.isAny) _qty.label,
      'Category: $_category',
      'Branch: $_branch',
      if (_query.trim().isNotEmpty) 'Search: "${_query.trim()}"',
      'Sort: ${_sortLabel(_sort)}',
    ];
    return parts.join('  |  ');
  }

  Future<void> _customQty() async {
    final minCtrl = TextEditingController(text: _qty.min?.toString() ?? '');
    final maxCtrl = TextEditingController(text: _qty.max?.toString() ?? '');
    final res = await showDialog<_QtyFilter>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text('Custom quantity',
            style: TextStyle(color: _navy, fontWeight: FontWeight.w700, fontSize: 17)),
        content: SizedBox(
          width: 320,
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: minCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.black87),
                  decoration: const InputDecoration(
                      labelText: 'From qty', border: OutlineInputBorder(), isDense: true),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: maxCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.black87),
                  decoration: const InputDecoration(
                      labelText: 'To qty', border: OutlineInputBorder(), isDense: true),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: _teal, foregroundColor: Colors.white),
            onPressed: () {
              final mn = int.tryParse(minCtrl.text.trim());
              final mx = int.tryParse(maxCtrl.text.trim());
              if (mn == null && mx == null) {
                Navigator.pop(ctx, _qtyPresets.first);
                return;
              }
              final label = mn != null && mx != null
                  ? (mn == mx ? 'Qty $mn' : 'Qty $mn - $mx')
                  : (mn != null ? 'Qty ≥ $mn' : 'Qty ≤ $mx');
              Navigator.pop(ctx, _QtyFilter(label, min: mn, max: mx));
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    minCtrl.dispose();
    maxCtrl.dispose();
    if (res != null) setState(() => _qty = res);
  }

  void _resetFilters() {
    setState(() {
      _level = _Level.all;
      _qty = _qtyPresets.first;
      _category = 'All';
      _branch = 'All';
      _sort = _Sort.name;
      _query = '';
      _searchCtrl.clear();
    });
  }

  // ── Export ────────────────────────────────────────────────────────────
  Future<void> _export(bool pdf) async {
    final list = _filtered;
    if (list.isEmpty) {
      _snack('No products to export for these filters', _amber);
      return;
    }
    setState(() => _exporting = true);
    try {
      if (pdf) {
        final bytes =
        await StockSummaryReportService.toPdf(list, filters: _filterText);
        await PdfExportService.download(
            bytes, StockSummaryReportService.fileName('pdf'));
      } else {
        final bytes =
        StockSummaryReportService.toExcel(list, filters: _filterText);
        await ExcelExportService.download(
            bytes, StockSummaryReportService.fileName('xlsx'));
      }
      _snack('Stock summary (${list.length} products) exported as ${pdf ? 'PDF' : 'Excel'}',
          _green);
    } catch (e) {
      _snack('Export failed: $e', _red);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _snack(String msg, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: color,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _openProduct(NewProduct p) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'New Product Detail'),
        builder: (_) => NewProductDetailScreen(product: p),
      ),
    );
    _load();
  }

  // ── BUILD ─────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('Overall Stock Summary',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 19)),
        actions: [
          PopupMenuButton<bool>(
            tooltip: 'Export',
            enabled: !_exporting && _products != null,
            color: Colors.white,
            onSelected: _export,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: true,
                child: Row(children: [
                  Icon(Icons.picture_as_pdf_rounded, color: _red, size: 20),
                  SizedBox(width: 10),
                  Text('Export PDF',
                      style: TextStyle(color: Colors.black87, fontSize: 14, fontWeight: FontWeight.w600)),
                ]),
              ),
              PopupMenuItem(
                value: false,
                child: Row(children: [
                  Icon(Icons.table_chart_rounded, color: Color(0xFF1D7044), size: 20),
                  SizedBox(width: 10),
                  Text('Export Excel',
                      style: TextStyle(color: Colors.black87, fontSize: 14, fontWeight: FontWeight.w600)),
                ]),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  _exporting
                      ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.file_download_outlined, size: 20),
                  const SizedBox(width: 6),
                  const Text('Export',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline_rounded, size: 44, color: _red),
            const SizedBox(height: 10),
            Text(_error!, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.black87)),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _load, child: const Text('Retry')),
          ]),
        ),
      );
    }
    if (_products == null) {
      return const Center(child: CircularProgressIndicator(color: _teal));
    }

    final rows = _filtered;
    final sums = StockSummaryReportService.summary(rows);

    return RefreshIndicator(
      onRefresh: _load,
      color: _teal,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          _summaryTiles(sums),
          const SizedBox(height: 14),
          _filters(),
          const SizedBox(height: 10),
          Row(
            children: [
              Text('${rows.length} of ${_products!.length} products',
                  style: TextStyle(
                      color: Colors.grey.shade700,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5)),
              const Spacer(),
              TextButton.icon(
                onPressed: _resetFilters,
                icon: const Icon(Icons.filter_alt_off_rounded, size: 17),
                label: const Text('Reset filters'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _table(rows),
        ],
      ),
    );
  }

  // ── Summary tiles ─────────────────────────────────────────────────────
  Widget _summaryTiles(Map<String, String> s) {
    final tiles = <(String, String, Color, IconData)>[
      ('Products', s['Products']!, _blue, Icons.inventory_2_rounded),
      ('Total Quantity', s['Total Quantity']!, _purple, Icons.layers_rounded),
      ('Stock Value (Purchase)', s['Stock Value (Purchase)']!, _teal,
      Icons.account_balance_wallet_rounded),
      ('Stock Value (Sale)', s['Stock Value (Sale)']!, _green,
      Icons.sell_rounded),
      ('Low Stock', s['Low Stock']!, _amber, Icons.warning_amber_rounded),
      ('Out of Stock', s['Out of Stock']!, _red, Icons.remove_shopping_cart_rounded),
    ];
    return LayoutBuilder(builder: (context, c) {
      final perRow = c.maxWidth >= 1000 ? 6 : (c.maxWidth >= 640 ? 3 : 2);
      const gap = 10.0;
      final w = (c.maxWidth - gap * (perRow - 1)) / perRow;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final t in tiles)
            SizedBox(
              width: w,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border(left: BorderSide(color: t.$3, width: 4)),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withValues(alpha: 0.05),
                        blurRadius: 6,
                        offset: const Offset(0, 2)),
                  ],
                ),
                child: Row(
                  children: [
                    Icon(t.$4, color: t.$3, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t.$1,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.grey.shade600,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(t.$2,
                                style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: t.$3)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    });
  }

  // ── Filters ───────────────────────────────────────────────────────────
  Widget _dropdown<T>({
    required T value,
    required List<T> items,
    required String Function(T) label,
    required ValueChanged<T> onChanged,
    IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          dropdownColor: Colors.white,
          menuMaxHeight: 420,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.black87),
          style: const TextStyle(
              fontSize: 13, color: Colors.black87, fontWeight: FontWeight.w600),
          selectedItemBuilder: icon == null
              ? null
              : (_) => [
            for (final it in items)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 15, color: Colors.grey.shade700),
                const SizedBox(width: 6),
                Text(label(it)),
              ]),
          ],
          items: [
            for (final it in items)
              DropdownMenuItem<T>(value: it, child: Text(label(it))),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }

  Widget _filters() {
    final levelColor = <_Level, Color>{
      _Level.all: _navy,
      _Level.high: _blue,
      _Level.inStock: _green,
      _Level.low: _amber,
      _Level.out: _red,
    };
    final qtyItems = [
      ..._qtyPresets,
      if (!_qtyPresets.contains(_qty)) _qty,
      const _QtyFilter('Custom…', min: -999, max: -999),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchCtrl,
          onChanged: (v) => setState(() => _query = v),
          style: const TextStyle(color: Colors.black87),
          decoration: InputDecoration(
            hintText: 'Search name, code, brand or serial number',
            hintStyle: TextStyle(color: Colors.grey.shade600),
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () {
                _searchCtrl.clear();
                setState(() => _query = '');
              },
            ),
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade300)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade300)),
          ),
        ),
        const SizedBox(height: 10),
        // Stock level chips
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final l in _Level.values)
              ChoiceChip(
                label: Text(_levelLabel(l),
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: _level == l ? Colors.white : levelColor[l])),
                selected: _level == l,
                selectedColor: levelColor[l],
                backgroundColor: Colors.white,
                side: BorderSide(color: levelColor[l]!.withValues(alpha: 0.4)),
                showCheckmark: false,
                onSelected: (_) => setState(() => _level = l),
              ),
          ],
        ),
        const SizedBox(height: 10),
        // Qty / category / branch / sort
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _dropdown<_QtyFilter>(
              value: _qty,
              items: qtyItems,
              icon: Icons.numbers_rounded,
              label: (q) => q.label,
              onChanged: (q) {
                if (q.min == -999) {
                  _customQty();
                } else {
                  setState(() => _qty = q);
                }
              },
            ),
            _dropdown<String>(
              value: _category,
              items: ['All', ..._categories, 'No Category'],
              icon: Icons.category_rounded,
              label: (c) => c == 'All' ? 'All Categories' : c,
              onChanged: (c) => setState(() => _category = c),
            ),
            _dropdown<String>(
              value: _branch,
              items: [
                'All',
                ...NewProductOptions.branches,
                if (_branch != 'All' && !NewProductOptions.branches.contains(_branch))
                  _branch,
              ],
              icon: Icons.store_rounded,
              label: (b) => b == 'All' ? 'All Branches' : b,
              onChanged: (b) => setState(() => _branch = b),
            ),
            _dropdown<_Sort>(
              value: _sort,
              items: _Sort.values,
              icon: Icons.sort_rounded,
              label: _sortLabel,
              onChanged: (s) => setState(() => _sort = s),
            ),
          ],
        ),
      ],
    );
  }

  // ── Table ─────────────────────────────────────────────────────────────
  static const List<(String, double, bool)> _cols = [
    // title, width, right-aligned
    ('#', 44, true),
    ('Product', 260, false),
    ('Category', 140, false),
    ('Serial Nos', 220, false),
    ('Qty', 60, true),
    ('Unit', 60, false),
    ('Purchase Price', 120, true),
    ('Sale Price', 115, true),
    ('GST %', 64, true),
    ('Stock Value', 125, true),
    ('Sale Value', 125, true),
    ('Status', 115, false),
    ('Branch', 110, false),
  ];

  double get _tableWidth => _cols.fold(0.0, (s, c) => s + c.$2) + 24;

  Widget _table(List<NewProduct> rows) {
    if (rows.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 48),
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(12)),
        child: Column(children: [
          Icon(Icons.inventory_2_outlined, size: 46, color: Colors.grey.shade400),
          const SizedBox(height: 10),
          Text('No products for these filters',
              style: TextStyle(
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.w700,
                  fontSize: 14.5)),
        ]),
      );
    }

    var qty = 0;
    double value = 0, saleValue = 0;
    for (final p in rows) {
      qty += p.quantity;
      value += NewProductService.stockValueOf(p);
      saleValue += StockSummaryReportService.saleValueOf(p);
    }

    Widget cell(int i, String text,
        {Color? color, bool bold = false, Widget? child}) {
      final col = _cols[i];
      return SizedBox(
        width: col.$2,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: child ??
              Text(text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: col.$3 ? TextAlign.right : TextAlign.left,
                  style: TextStyle(
                      fontSize: 12.5,
                      color: color ?? Colors.black87,
                      fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
        ),
      );
    }

    Widget statusPill(NewProduct p) {
      final st = StockSummaryReportService.statusOf(p);
      final c = st == NewProductService.stockOutOfStock
          ? _red
          : (st == NewProductService.stockLow ? _amber : _green);
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
              color: c.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6)),
          child: Text(st,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: c)),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 6,
              offset: const Offset(0, 2)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: _tableWidth,
          child: Column(
            children: [
              // Header
              Container(
                color: _navy,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  for (var i = 0; i < _cols.length; i++)
                    cell(i, _cols[i].$1, color: Colors.white, bold: true),
                ]),
              ),
              // Rows
              for (var r = 0; r < rows.length; r++)
                InkWell(
                  onTap: () => _openProduct(rows[r]),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: r.isOdd ? const Color(0xFFF7F9FC) : Colors.white,
                      border: Border(
                          bottom: BorderSide(color: Colors.grey.shade200)),
                    ),
                    child: Builder(builder: (_) {
                      final p = rows[r];
                      final st = StockSummaryReportService.statusOf(p);
                      final qtyColor = st == NewProductService.stockOutOfStock
                          ? _red
                          : (st == NewProductService.stockLow ? _amber : _green);
                      return Row(children: [
                        cell(0, '${r + 1}', color: Colors.grey.shade600),
                        cell(1, p.productName, bold: true),
                        cell(2, StockSummaryReportService.categoryOf(p)),
                        cell(3,
                            p.serialNumbers.isEmpty
                                ? '-'
                                : p.serialNumbers.join(', '),
                            color: p.serialNumbers.isEmpty
                                ? Colors.grey.shade500
                                : Colors.black87),
                        cell(4, '${p.quantity}', color: qtyColor, bold: true),
                        cell(5, p.unit.trim().isEmpty ? '-' : p.unit.trim()),
                        cell(6, '₹ ${_money.format(p.purchaseCost)}'),
                        cell(7, '₹ ${_money.format(p.salePrice)}'),
                        cell(8, p.gstRate <= 0
                            ? '-'
                            : '${p.gstRate % 1 == 0 ? p.gstRate.toStringAsFixed(0) : p.gstRate}%'),
                        cell(9,
                            '₹ ${_money.format(NewProductService.stockValueOf(p))}',
                            bold: true),
                        cell(10,
                            '₹ ${_money.format(StockSummaryReportService.saleValueOf(p))}'),
                        cell(11, '', child: statusPill(p)),
                        cell(12, p.branch.isEmpty ? '-' : branchDisplayName(p.branch)),
                      ]);
                    }),
                  ),
                ),
              // Totals
              Container(
                color: const Color(0xFFE8EEF8),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  for (var i = 0; i < _cols.length; i++)
                    cell(
                        i,
                        i == 1
                            ? 'TOTAL'
                            : i == 4
                            ? '$qty'
                            : i == 9
                            ? '₹ ${_money.format(value)}'
                            : i == 10
                            ? '₹ ${_money.format(saleValue)}'
                            : '',
                        bold: true,
                        color: _navy),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}