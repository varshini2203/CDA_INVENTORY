// lib/services/vyapar_item_cost_service.dart
//
// Item purchase cost exactly as Vyapar uses it for profit (Bill Wise
// Profit / Profit & Loss), imported from Vyapar's "Stock Summary" Excel
// (Reports → Item/ Stock report → Stock Summary → Excel).
//
//   cost per unit = Stock Value ÷ Stock Quantity   (when stock > 0)
//                 = Purchase Price                 (when stock is 0)
//
// Saved in its own Firestore collection `vyapar_item_costs` (one doc per
// item), so New Products prices / stock are NOT touched. A new import
// replaces the old list.

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/services/vyapar_sale_import_service.dart';

class VyItemCost {
  final String name;
  final double salePrice, purchasePrice, stockQty, stockValue;
  const VyItemCost(this.name, this.salePrice, this.purchasePrice, this.stockQty, this.stockValue);
  double get cost => stockQty > 0 && stockValue > 0 ? stockValue / stockQty : purchasePrice;
}

class VyaparItemCostService {
  static CollectionReference<Map<String, dynamic>> get _col =>
      FirebaseFirestore.instance.collection('vyapar_item_costs');

  static Map<String, double>? _cache;
  static DateTime? lastImport;

  /// Item-name key used everywhere for matching.
  static String key(String name) => name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Firestore doc id from an item name.
  static String _docId(String name) {
    final k = key(name).replaceAll('/', '_');
    return k.length > 140 ? k.substring(0, 140) : (k.isEmpty ? '_' : k);
  }

  // ── Parse Vyapar Stock Summary ──────────────────────────────────────────
  static List<VyItemCost> parse(Uint8List bytes) {
    final book = VyaparSaleImportService.readSheets(bytes);
    if (book.isEmpty) throw const FormatException('Empty file.');
    for (final rows in book.values) {
      for (var r = 0; r < rows.length && r < 15; r++) {
        final h = rows[r].map(VyaparSaleImportService.normName).toList();
        if (h.isEmpty || h.first != 'item name') continue;
        int col(String n) => h.indexOf(n);
        final cSale = col('sale price'), cPur = col('purchase price'), cQty = col('stock quantity'), cVal = col('stock value');
        if (cPur < 0 && cVal < 0) throw const FormatException('No "Purchase Price" / "Stock Value" column found.');
        String cell(List<String> row, int c) => (c >= 0 && c < row.length) ? row[c].trim() : '';
        final out = <VyItemCost>[];
        for (final row in rows.skip(r + 1)) {
          final name = cell(row, 0);
          if (name.isEmpty || cell(row, 2).toLowerCase() == 'total') continue;
          final n = VyaparSaleImportService.parseNum;
          out.add(VyItemCost(name, n(cell(row, cSale)), n(cell(row, cPur)), n(cell(row, cQty)), n(cell(row, cVal))));
        }
        return out;
      }
    }
    throw const FormatException('"Item Name" header not found — choose the Vyapar Stock Summary Excel.');
  }

  // ── Save (replaces the old list) ────────────────────────────────────────
  static Future<int> save(List<VyItemCost> items, {void Function(int done, int total)? onProgress}) async {
    final db = FirebaseFirestore.instance;
    final old = await _col.get();
    var batch = db.batch();
    var n = 0;
    Future<void> tick() async {
      if (++n % 400 == 0) {
        await batch.commit();
        batch = db.batch();
      }
    }

    for (final d in old.docs) {
      batch.delete(d.reference);
      await tick();
    }
    final now = Timestamp.now();
    var done = 0;
    for (final it in items) {
      batch.set(_col.doc(_docId(it.name)), {
        'name': it.name,
        'key': key(it.name),
        'cost': double.parse(it.cost.toStringAsFixed(4)),
        'purchase_price': it.purchasePrice,
        'sale_price': it.salePrice,
        'stock_qty': it.stockQty,
        'stock_value': it.stockValue,
        'imported_at': now,
      });
      await tick();
      onProgress?.call(++done, items.length);
    }
    await batch.commit();
    _cache = null;
    return items.length;
  }

  /// key(item name) → Vyapar cost per unit. Empty map when never imported.
  static Future<Map<String, double>> getCosts({bool forceRefresh = false}) async {
    if (!forceRefresh && _cache != null) return _cache!;
    final snap = await _col.get();
    final m = <String, double>{};
    DateTime? at;
    for (final d in snap.docs) {
      final x = d.data();
      final k = x['key']?.toString() ?? key(x['name']?.toString() ?? '');
      m[k] = (x['cost'] as num?)?.toDouble() ?? 0;
      final t = x['imported_at'];
      if (t is Timestamp && (at == null || t.toDate().isAfter(at))) at = t.toDate();
    }
    lastImport = at;
    _cache = m;
    return m;
  }
}
