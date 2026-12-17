// lib/services/vyapar_stock_import_service.dart
//
// "Clear & Import" stock from Vyapar's Stock Summary Excel
// (Reports → Item/ Stock report → Stock Summary → Excel).
//
//   Item Name | Sale Price | Purchase Price | Stock Quantity | Stock Value
//
// What it does to New Products (`new_products`):
//   • Item in the file and in the app  → the CDA Admin copy (else the first
//     copy) gets Vyapar's qty, sale price, purchase price and stock value.
//     Other copies of the same item (other firm) get qty 0.
//   • Item in the file, not in the app → a new product is added (CDA Admin).
//   • Item in the app, not in the file → qty 0 (cleared).
// Matching is by item name (case / extra spaces ignored).
//
// Before writing, a JSON backup of every product's old stock fields is
// downloaded, so the old numbers can be restored by hand if needed.

import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/vyapar_item_cost_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

class VyStockPlan {
  /// Vyapar rows (one per item).
  final List<VyItemCost> rows;

  /// Vyapar items found in the app.
  final int matched;

  /// Vyapar items NOT in the app (will be added).
  final List<VyItemCost> newItems;

  /// App products not in the Vyapar file that have stock now (will become 0).
  final List<NewProduct> clearedWithStock;

  /// Quantities with decimals (app stores whole numbers → rounded).
  final List<VyItemCost> fractional;

  final double appQty, appValue, vyQty, vyValue;

  const VyStockPlan({
    required this.rows,
    required this.matched,
    required this.newItems,
    required this.clearedWithStock,
    required this.fractional,
    required this.appQty,
    required this.appValue,
    required this.vyQty,
    required this.vyValue,
  });
}

class VyaparStockImportService {
  static CollectionReference<Map<String, dynamic>> get _col =>
      FirebaseFirestore.instance.collection('new_products');

  static String _k(String s) => VyaparItemCostService.key(s);

  /// Read the Excel. Throws [FormatException] when it is not a Stock Summary.
  static List<VyItemCost> parse(Uint8List bytes) {
    final rows = VyaparItemCostService.parse(bytes);
    if (rows.isEmpty) throw const FormatException('No items found in this Stock Summary Excel.');
    // one row per name (Vyapar never repeats, but be safe: add them up)
    final m = <String, VyItemCost>{};
    for (final r in rows) {
      final k = _k(r.name);
      final o = m[k];
      m[k] = o == null
          ? r
          : VyItemCost(o.name, o.salePrice == 0 ? r.salePrice : o.salePrice,
          o.purchasePrice == 0 ? r.purchasePrice : o.purchasePrice, o.stockQty + r.stockQty, o.stockValue + r.stockValue);
    }
    return m.values.toList();
  }

  static VyStockPlan plan(List<VyItemCost> rows, List<NewProduct> products) {
    final app = <String, List<NewProduct>>{};
    for (final p in products) {
      app.putIfAbsent(_k(p.productName), () => []).add(p);
    }
    final keys = {for (final r in rows) _k(r.name)};
    return VyStockPlan(
      rows: rows,
      matched: rows.where((r) => app.containsKey(_k(r.name))).length,
      newItems: rows.where((r) => !app.containsKey(_k(r.name))).toList(),
      clearedWithStock: products.where((p) => !keys.contains(_k(p.productName)) && p.quantity != 0).toList(),
      fractional: rows.where((r) => r.stockQty != r.stockQty.roundToDouble()).toList(),
      appQty: products.fold(0.0, (a, p) => a + p.quantity),
      appValue: products.fold(0.0, (a, p) => a + (p.quantity > 0 ? NewProductService.stockValueOf(p) : 0)),
      vyQty: rows.fold(0.0, (a, r) => a + r.stockQty),
      vyValue: rows.fold(0.0, (a, r) => a + r.stockValue),
    );
  }

  static Map<String, dynamic> _stockFields(NewProduct p) => {
    'id': p.id,
    'productName': p.productName,
    'branch': p.branch,
    'quantity': p.quantity,
    'availableQuantityForSale': p.availableQuantityForSale,
    'reservedQuantity': p.reservedQuantity,
    'salePrice': p.salePrice,
    'purchaseCost': p.purchaseCost,
    'stockValue': p.stockValue,
    'serialNumbers': p.serialNumbers,
  };

  /// Download a JSON backup of every product's current stock fields.
  static Future<void> backup(List<NewProduct> products) async {
    final json = const JsonEncoder.withIndent(' ').convert({
      'type': 'new_products_stock_backup',
      'taken_at': DateTime.now().toIso8601String(),
      'products': [for (final p in products) _stockFields(p)],
    });
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    await ExcelExportService.download(
        utf8.encode(json), 'stock_backup_${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}.json');
  }

  /// Clear the app stock and write Vyapar's. Returns (updated, added, cleared).
  static Future<(int, int, int)> apply(List<VyItemCost> rows, List<NewProduct> products,
      {void Function(int done, int total)? onProgress}) async {
    final app = <String, List<NewProduct>>{};
    for (final p in products) {
      app.putIfAbsent(_k(p.productName), () => []).add(p);
    }
    final ops = <void Function(WriteBatch)>[];
    var updated = 0, added = 0, cleared = 0;

    Map<String, dynamic> fields(NewProduct? p, int qty, double sale, double pur, double value) => {
      'quantity': qty,
      'availableQuantityForSale': qty < 0 ? 0 : qty,
      'reservedQuantity': 0,
      'salePrice': sale,
      'purchaseCost': pur,
      'stockValue': qty > 0 ? value : 0,
      if (p != null && p.serialNumbers.length > (qty < 0 ? 0 : qty))
        'serialNumbers': p.serialNumbers.take(qty < 0 ? 0 : qty).toList(),
      'updatedAt': FieldValue.serverTimestamp(),
    };

    final done = <String>{};
    for (final r in rows) {
      final k = _k(r.name);
      final qty = r.stockQty.round();
      final list = app[k];
      if (list == null || list.isEmpty) {
        final np = NewProduct(
          productId: '',
          productName: r.name.trim(),
          vendorName: '',
          purchaseDate: DateTime.now(),
          purchaseCost: r.purchasePrice,
          quantity: qty,
          salePrice: r.salePrice,
          availableQuantityForSale: qty < 0 ? 0 : qty,
          stockValue: qty > 0 ? r.stockValue : 0,
          branch: kBranch1,
          addedBy: 'Vyapar import',
          remarks: 'Added from Vyapar Stock Summary',
        );
        final ref = _col.doc();
        ops.add((b) => b.set(ref, {
          ...np.toMap(),
          'productId': ref.id,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }));
        added++;
        continue;
      }
      done.add(k);
      final primary = list.firstWhere((p) => normalizeBranch(p.branch) == kBranch1, orElse: () => list.first);
      ops.add((b) => b.update(_col.doc(primary.id), fields(primary, qty, r.salePrice, r.purchasePrice, r.stockValue)));
      updated++;
      for (final p in list) {
        if (identical(p, primary)) continue;
        ops.add((b) => b.update(_col.doc(p.id), fields(p, 0, p.salePrice, p.purchaseCost, 0)));
      }
    }
    for (final e in app.entries) {
      if (done.contains(e.key)) continue;
      for (final p in e.value) {
        ops.add((b) => b.update(_col.doc(p.id), fields(p, 0, p.salePrice, p.purchaseCost, 0)));
        if (p.quantity != 0) cleared++;
      }
    }

    const chunk = 300;
    for (var i = 0; i < ops.length; i += chunk) {
      final b = FirebaseFirestore.instance.batch();
      for (final op in ops.skip(i).take(chunk)) {
        op(b);
      }
      await b.commit();
      onProgress?.call((i + chunk).clamp(0, ops.length), ops.length);
    }
    NewProductService.clearCache();
    return (updated, added, cleared);
  }
}
