// lib/widgets/reports/vyapar_item_cost_dialog.dart
//
// "Import Item Costs from Vyapar" — choose Vyapar's Stock Summary Excel,
// preview, save. Returns true when saved (the caller reloads profit).

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/services/vyapar_item_cost_service.dart';

class VyaparItemCostDialog extends StatefulWidget {
  const VyaparItemCostDialog({super.key});

  static Future<bool> show(BuildContext context) async =>
      (await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        routeSettings: const RouteSettings(name: 'Import Item Costs from Vyapar'),
        builder: (_) => const VyaparItemCostDialog(),
      )) ??
          false;

  @override
  State<VyaparItemCostDialog> createState() => _State();
}

class _State extends State<VyaparItemCostDialog> {
  static const Color kNavy = Color(0xFF0A1628);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kGreen = Color(0xFF00B894);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  List<VyItemCost>? _items;
  String _file = '';
  String? _error;
  bool _busy = false;
  bool _done = false;
  int _saved = 0, _progress = 0;

  Future<void> _pick() async {
    setState(() => _error = null);
    final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    if (r == null || r.files.isEmpty || r.files.single.bytes == null) return;
    try {
      final items = VyaparItemCostService.parse(r.files.single.bytes!);
      if (items.isEmpty) throw const FormatException('No items found in this file.');
      setState(() {
        _file = r.files.single.name;
        _items = items;
      });
    } catch (e) {
      setState(() => _error = e is FormatException ? e.message : 'Could not read the file: $e');
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _progress = 0;
    });
    try {
      _saved = await VyaparItemCostService.save(_items!, onProgress: (d, _) {
        if (mounted) setState(() => _progress = d);
      });
      if (mounted) setState(() => _done = true);
    } catch (e) {
      if (mounted) setState(() => _error = 'Save failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final withCost = items?.where((i) => i.cost > 0).length ?? 0;
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 8, 14),
            decoration: const BoxDecoration(color: kNavy, borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
            child: Row(children: [
              const Icon(Icons.price_change_outlined, color: Colors.white),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Import Item Costs from Vyapar',
                    style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              if (!_busy)
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.pop(context, _done),
                ),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    color: kRed.withValues(alpha: 0.08),
                    child: Text(_error!, style: const TextStyle(color: kRed)),
                  ),
                if (_done) ...[
                  const Icon(Icons.check_circle_rounded, color: kGreen, size: 52),
                  const SizedBox(height: 8),
                  Text('$_saved item costs saved', textAlign: TextAlign.center,
                      style: const TextStyle(color: kText, fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  const Text('Bill Wise Profit and Profit & Loss now use the Vyapar cost.',
                      textAlign: TextAlign.center, style: TextStyle(color: kSub)),
                ] else if (items == null) ...[
                  const Text(
                    'In Vyapar: Reports → Item/ Stock report → Stock Summary → Excel.\n'
                        'Then choose that file here.\n\n'
                        '• Cost per item = Stock Value ÷ Stock Qty (Purchase Price when stock is 0) — the same cost '
                        'Vyapar uses for profit\n'
                        '• Used only for Bill Wise Profit / Profit & Loss\n'
                        '• New Products prices and stock are NOT changed',
                    style: TextStyle(color: kText, fontSize: 13.5, height: 1.5),
                  ),
                  const SizedBox(height: 20),
                  Center(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: kBlue, padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15)),
                      onPressed: _pick,
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Text('Choose Vyapar Stock Summary (.xlsx)'),
                    ),
                  ),
                ] else ...[
                  Text(_file, style: const TextStyle(color: kText, fontWeight: FontWeight.w700)),
                  Text('${items.length} items  ·  $withCost with a cost  ·  ${items.length - withCost} with cost 0',
                      style: const TextStyle(color: kSub, fontSize: 12.5)),
                  const SizedBox(height: 12),
                  Container(
                    decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(6)),
                    child: Column(children: [
                      Container(
                        color: const Color(0xFFF5F7FA),
                        padding: const EdgeInsets.all(8),
                        child: const Row(children: [
                          Expanded(flex: 4, child: Text('Item', style: TextStyle(color: kSub, fontWeight: FontWeight.w700, fontSize: 12))),
                          Expanded(child: Text('Qty', textAlign: TextAlign.right, style: TextStyle(color: kSub, fontWeight: FontWeight.w700, fontSize: 12))),
                          Expanded(flex: 2, child: Text('Stock Value', textAlign: TextAlign.right, style: TextStyle(color: kSub, fontWeight: FontWeight.w700, fontSize: 12))),
                          Expanded(flex: 2, child: Text('Cost / unit', textAlign: TextAlign.right, style: TextStyle(color: kSub, fontWeight: FontWeight.w700, fontSize: 12))),
                        ]),
                      ),
                      for (final it in items.where((i) => i.cost > 0).take(12))
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          child: Row(children: [
                            Expanded(flex: 4, child: Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kText, fontSize: 12.5))),
                            Expanded(child: Text(it.stockQty.toStringAsFixed(0), textAlign: TextAlign.right, style: const TextStyle(color: kText, fontSize: 12.5))),
                            Expanded(flex: 2, child: Text(_money.format(it.stockValue), textAlign: TextAlign.right, style: const TextStyle(color: kText, fontSize: 12.5))),
                            Expanded(flex: 2, child: Text(_money.format(it.cost), textAlign: TextAlign.right, style: const TextStyle(color: kText, fontSize: 12.5, fontWeight: FontWeight.w600))),
                          ]),
                        ),
                      if (withCost > 12)
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: Text('… and ${withCost - 12} more', style: const TextStyle(color: kSub, fontSize: 12)),
                        ),
                    ]),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(value: items.isEmpty ? null : _progress / items.length, color: kBlue),
                  ],
                ],
              ]),
            ),
          ),
          if (items != null && !_done) ...[
            const Divider(height: 1, color: kBorder),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(
                    onPressed: _busy ? null : () => setState(() => _items = null),
                    child: const Text('Choose another file', style: TextStyle(color: kSub))),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: kBlue, foregroundColor: Colors.white),
                  onPressed: _busy ? null : _save,
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: Text('Save ${items.length} item costs'),
                ),
              ]),
            ),
          ],
          if (_done)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: kGreen),
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Done'),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
