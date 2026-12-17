// lib/screens/estimates/estimate_new_items_screen.dart
//
// "New Items" — items typed by hand in Estimates (not in Inventory /
// New Products). They are ONLY listed here; nothing is added to stock.
//
// An estimate line counts as a new item when it has no newProductId and its
// name does not match any New Product name.
// Grouped by item name: times quoted, total qty, last price, last date;
// tap a row to see every estimate it was quoted in. Search + Excel/PDF.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/models/estimate.dart';
import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/estimate_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/sales_export_service.dart';

class _Quote {
  final String estimateRef;
  final String party;
  final String date; // dd-MM-yyyy
  final DateTime? sortDate;
  final int qty;
  final String unit;
  final double price;
  final double amount;
  final String status;
  const _Quote({
    required this.estimateRef,
    required this.party,
    required this.date,
    required this.sortDate,
    required this.qty,
    required this.unit,
    required this.price,
    required this.amount,
    required this.status,
  });
}

class _NewItem {
  final String name;
  final List<_Quote> quotes = [];
  _NewItem(this.name);

  int get totalQty => quotes.fold(0, (s, q) => s + q.qty);
  double get totalAmount => quotes.fold(0.0, (s, q) => s + q.amount);
  _Quote get latest => quotes.first; // list is sorted newest first
}

class EstimateNewItemsScreen extends StatefulWidget {
  const EstimateNewItemsScreen({super.key});

  @override
  State<EstimateNewItemsScreen> createState() => _EstimateNewItemsScreenState();
}

class _EstimateNewItemsScreenState extends State<EstimateNewItemsScreen> {
  static const Color kBg = Color(0xFFF4F6F9);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kGreen = Color(0xFF00A383);
  static const Color kOrange = Color(0xFFE67E22);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHeaderBg = Color(0xFFF7F9FC);
  static const Color kTextDark = Color(0xFF111827);
  static const Color kTextSub = Color(0xFF4B5563);
  static const Color kTextMute = Color(0xFF9CA3AF);

  final _search = TextEditingController();
  List<_NewItem> _items = [];
  bool _loading = true;
  String? _error;
  final Set<String> _expanded = {};

  final _money = NumberFormat('#,##,##0.00', 'en_IN');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static DateTime? _parse(String s) {
    try {
      return DateFormat('dd-MM-yyyy').parseStrict(s);
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        EstimateService().fetchEstimates(forceRefresh: true),
        NewProductService.getNewProducts(forceRefresh: true),
      ]);
      final estimates = results[0] as List<Estimate>;
      final products = results[1] as List<NewProduct>;
      final known = {for (final p in products) _norm(p.productName)};

      final map = <String, _NewItem>{};
      for (final e in estimates) {
        for (final li in e.lineItems) {
          final name = li.description.trim();
          if (name.isEmpty) continue;
          if (li.newProductId != null && li.newProductId!.isNotEmpty) continue;
          final key = _norm(name);
          if (key.isEmpty || known.contains(key)) continue;
          map.putIfAbsent(key, () => _NewItem(name)).quotes.add(_Quote(
            estimateRef: e.referenceNo,
            party: e.partyName,
            date: e.estimateDate,
            sortDate: _parse(e.estimateDate),
            qty: li.quantity,
            unit: li.unit,
            price: li.unitPrice,
            amount: li.lineTotal,
            status: e.status,
          ));
        }
      }
      final list = map.values.toList();
      for (final i in list) {
        i.quotes.sort((a, b) => (b.sortDate ?? DateTime(1900)).compareTo(a.sortDate ?? DateTime(1900)));
      }
      list.sort((a, b) =>
          (b.latest.sortDate ?? DateTime(1900)).compareTo(a.latest.sortDate ?? DateTime(1900)));
      if (mounted) setState(() => _items = list);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<_NewItem> get _rows {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items
        .where((i) =>
    i.name.toLowerCase().contains(q) ||
        i.quotes.any((x) => x.party.toLowerCase().contains(q) || x.estimateRef.toLowerCase().contains(q)))
        .toList();
  }

  void _snack(String m, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));

  // ── Export (one row per estimate line) ───────────────────────────────────
  static const _headers = ['Item Name', 'Estimate No', 'Party', 'Date', 'Qty', 'Unit', 'Price/Unit', 'Amount', 'Status'];

  List<List<Object?>> _exportRows() => [
    for (final i in _rows)
      for (final q in i.quotes) [i.name, q.estimateRef, q.party, q.date, q.qty, q.unit, q.price, q.amount, q.status]
  ];

  Future<void> _excel() async {
    if (_rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    try {
      await SalesExportService.excel(title: 'New Items in Estimates', headers: _headers, rows: _exportRows(), sumCols: const {4, 7});
    } catch (e) {
      _snack('Excel failed: $e', error: true);
    }
  }

  Future<void> _pdf() async {
    if (_rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    try {
      await SalesExportService.pdf(
          title: 'New Items in Estimates', headers: _headers, rows: _exportRows(), moneyCols: const {6, 7}, sumCols: const {4, 7});
    } catch (e) {
      _snack('PDF failed: $e', error: true);
    }
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        surfaceTintColor: kBg,
        foregroundColor: kTextDark,
        elevation: 0,
        title: const Text('New Items', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
        actions: [
          IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF7EC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFF8D9B0)),
            ),
            child: const Row(children: [
              Icon(Icons.info_outline_rounded, color: kOrange, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Items typed by hand in Estimates (not in Inventory / New Products). '
                      'They are only listed here – they are NOT added to stock.',
                  style: TextStyle(fontSize: 13, color: kTextDark),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 13.5, color: kTextDark),
                decoration: InputDecoration(
                  hintText: 'Search item, party or estimate no',
                  hintStyle: const TextStyle(color: kTextMute),
                  prefixIcon: const Icon(Icons.search_rounded, color: kTextMute),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: kBorder)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: kBorder)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _excel,
              icon: const Icon(Icons.grid_on_rounded, size: 17, color: kGreen),
              label: const Text('Excel', style: TextStyle(color: kTextDark)),
              style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: kBorder),
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16)),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _pdf,
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 17, color: kRed),
              label: const Text('PDF', style: TextStyle(color: kTextDark)),
              style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: kBorder),
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16)),
            ),
          ]),
          const SizedBox(height: 14),
          if (_loading)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.all(30),
              child: Center(child: Text('Could not load: $_error', style: const TextStyle(color: kRed))),
            )
          else if (rows.isEmpty)
              Container(
                padding: const EdgeInsets.all(36),
                decoration: BoxDecoration(
                    color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: kBorder)),
                child: const Column(children: [
                  Icon(Icons.fiber_new_outlined, size: 44, color: kTextMute),
                  SizedBox(height: 10),
                  Text('No new items', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kTextDark)),
                  SizedBox(height: 4),
                  Text('Items typed by hand in an Estimate will show here', style: TextStyle(color: kTextSub)),
                ]),
              )
            else
              _table(rows),
        ],
      ),
    );
  }

  Widget _table(List<_NewItem> rows) {
    const flex = [5, 2, 2, 3, 3, 3];
    Widget cell(String t, int f, {TextAlign align = TextAlign.left, TextStyle? style}) => Expanded(
      flex: f,
      child: Text(t,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: style ?? const TextStyle(fontSize: 13, color: kTextDark)),
    );
    const head = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kTextSub);
    return Container(
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: kBorder)),
      child: Column(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: const BoxDecoration(color: kHeaderBg, borderRadius: BorderRadius.vertical(top: Radius.circular(10))),
          child: Row(children: [
            const SizedBox(width: 26),
            cell('Item Name', flex[0], style: head),
            cell('Quoted', flex[1], style: head, align: TextAlign.center),
            cell('Total Qty', flex[2], style: head, align: TextAlign.center),
            cell('Last Price', flex[3], style: head, align: TextAlign.right),
            cell('Last Quoted', flex[4], style: head, align: TextAlign.center),
            cell('Last Party', flex[5], style: head),
          ]),
        ),
        for (final i in rows) ...[
          InkWell(
            onTap: () => setState(() => _expanded.contains(i.name) ? _expanded.remove(i.name) : _expanded.add(i.name)),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
              child: Row(children: [
                SizedBox(
                  width: 26,
                  child: Icon(_expanded.contains(i.name) ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      size: 20, color: kTextSub),
                ),
                Expanded(
                  flex: flex[0],
                  child: Row(children: [
                    Flexible(
                      child: Text(i.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: kTextDark)),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(4)),
                      child: const Text('New item',
                          style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: kOrange)),
                    ),
                  ]),
                ),
                cell('${i.quotes.length}×', flex[1], align: TextAlign.center),
                cell('${i.totalQty}', flex[2], align: TextAlign.center),
                cell('₹${_money.format(i.latest.price)}', flex[3],
                    align: TextAlign.right, style: const TextStyle(fontSize: 13, color: kTextDark, fontWeight: FontWeight.w600)),
                cell(i.latest.date, flex[4], align: TextAlign.center),
                cell(i.latest.party, flex[5]),
              ]),
            ),
          ),
          if (_expanded.contains(i.name))
            Container(
              color: const Color(0xFFFAFBFD),
              padding: const EdgeInsets.fromLTRB(54, 4, 14, 10),
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    cell('Estimate No', 2, style: head),
                    cell('Party', 4, style: head),
                    cell('Date', 2, style: head),
                    cell('Qty', 1, style: head, align: TextAlign.center),
                    cell('Price/Unit', 2, style: head, align: TextAlign.right),
                    cell('Amount', 2, style: head, align: TextAlign.right),
                    cell('   Status', 2, style: head),
                  ]),
                ),
                for (final q in i.quotes)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      cell(q.estimateRef, 2),
                      cell(q.party, 4),
                      cell(q.date, 2),
                      cell('${q.qty}${q.unit == 'NONE' ? '' : ' ${q.unit}'}', 1, align: TextAlign.center),
                      cell('₹${_money.format(q.price)}', 2, align: TextAlign.right),
                      cell('₹${_money.format(q.amount)}', 2, align: TextAlign.right),
                      cell('   ${q.status}', 2,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: q.status == 'Converted' ? kGreen : q.status == 'Expired' ? kTextMute : const Color(0xFFF5A300))),
                    ]),
                  ),
              ]),
            ),
        ],
      ]),
    );
  }
}