// lib/widgets/reports/vyapar_stock_import_dialog.dart
//
// "Clear stock & import from Vyapar" — pick a Stock Summary Excel, show
// what will change, confirm, back up the old stock (JSON), then write.
// Used by Reports → Stock summary and the New Products screen.
//
// Works with Vyapar's Stock Summary Excel and with this app's own
// Stock Summary Excel (Item Name | Sale Price | Purchase Price |
// Stock Quantity | ... | Stock Value).

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/vyapar_item_cost_service.dart';
import 'package:cda_inventory/services/vyapar_stock_import_service.dart';

class VyaparStockImportDialog {
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF2F4F7);
  static const Color kGreen = Color(0xFF0E9F6E);
  static const Color kRed = Color(0xFFE5484D);
  static const Color kBlue = Color(0xFF2F6FE4);

  static final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  static String _q(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  /// Returns true when the stock was imported.
  static Future<bool> run(BuildContext context, List<NewProduct> products) async {
    void snack(String m, {bool error = false}) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));
    }

    final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    if (res == null || res.files.isEmpty || res.files.single.bytes == null) return false;
    List<VyItemCost> rows;
    try {
      rows = VyaparStockImportService.parse(res.files.single.bytes!);
    } catch (e) {
      snack(e is FormatException ? e.message : 'Could not read the file: $e', error: true);
      return false;
    }
    final plan = VyaparStockImportService.plan(rows, products);
    if (!context.mounted) return false;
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
    if (ok != true) return false;
    try {
      await VyaparStockImportService.backup(products);
      final (u, a, c) = await VyaparStockImportService.apply(rows, products);
      snack('Stock imported: $u updated, $a added, $c cleared');
      return true;
    } catch (e) {
      snack('Stock import failed: $e', error: true);
      return false;
    }
  }
}
