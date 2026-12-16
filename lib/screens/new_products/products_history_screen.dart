// lib/screens/new_products/products_history_screen.dart
//
// "Products History" — Vyapar desktop "Items" page:
//
//   tabs:  PRODUCTS | SERVICES | CATEGORY | UNITS
//   left:  🔍 search · [+ Add Item] · ITEM | QUANTITY list (green / red qty)
//   right: item card — name, SALE PRICE, PURCHASE PRICE, STOCK QUANTITY,
//          STOCK VALUE, [ADJUST ITEM]
//          TRANSACTIONS — search · Excel · TYPE | INVOICE/REF | NAME | DATE |
//          QUANTITY | PRICE/UNIT | STATUS
//
// Transactions of an item come from: Sale invoices, Purchases, Estimates,
// Sale Orders, Sale Returns, Purchase Returns and stock adjustments made
// here (matched by the linked New Product id, else by item name).
//
// "Adjust Item" adds / reduces New Product stock and keeps a record in
// `new_product_adjustments`.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:cda_inventory/core/access/access_scope.dart';
import 'package:cda_inventory/core/access/restricted_modules.dart';
import 'package:cda_inventory/models/estimate.dart';
import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/models/purchase.dart';
import 'package:cda_inventory/models/purchase_return.dart';
import 'package:cda_inventory/models/sale_order.dart';
import 'package:cda_inventory/models/sale_return.dart';
import 'package:cda_inventory/services/activity_log_service.dart';
import 'package:cda_inventory/services/current_user_service.dart';
import 'package:cda_inventory/services/estimate_service.dart';
import 'package:cda_inventory/services/inventory_service.dart';
import 'package:cda_inventory/services/invoice_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/purchase_return_service.dart';
import 'package:cda_inventory/services/purchase_service.dart';
import 'package:cda_inventory/services/sale_order_service.dart';
import 'package:cda_inventory/services/sale_return_service.dart';
import 'package:cda_inventory/services/sales_export_service.dart';
import 'add_item_dialog.dart';

class ProductsHistoryScreen extends StatefulWidget {
  const ProductsHistoryScreen({super.key});

  @override
  State<ProductsHistoryScreen> createState() => _ProductsHistoryScreenState();
}

class _Txn {
  final String type;
  final String ref;
  final String name;
  final DateTime? date;
  final double qty;
  final double price;
  final String status;
  const _Txn(this.type, this.ref, this.name, this.date, this.qty, this.price, this.status);
}

enum _Tab { products, services, category, units }

class _ProductsHistoryScreenState extends State<ProductsHistoryScreen> {
  static const Color kBg = Color(0xFFF1F3F6);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kOrange = Color(0xFFF5A623);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kGreen = Color(0xFF16A34A);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF7F9FC);
  static const Color kText = Color(0xFF111827);
  static const Color kSub = Color(0xFF4B5563);
  static const Color kMute = Color(0xFF9CA3AF);
  static const Color kSel = Color(0xFFE8F1FD);

  bool _loading = true;
  String? _error;
  _Tab _tab = _Tab.products;

  List<NewProduct> _products = [];
  List<Invoice> _invoices = [];
  List<Purchase> _purchases = [];
  List<Estimate> _estimates = [];
  List<SaleOrder> _saleOrders = [];
  List<SaleReturn> _saleReturns = [];
  List<PurchaseReturn> _purchaseReturns = [];
  List<Map<String, dynamic>> _adjustments = [];

  String? _selectedId; // product id
  String? _selectedGroup; // category / unit name
  String _itemSearch = '';
  String _txnSearch = '';
  bool _showItemSearch = false;
  final _itemSearchCtrl = TextEditingController();
  final _txnSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _itemSearchCtrl.dispose();
    _txnSearchCtrl.dispose();
    super.dispose();
  }

  Future<List<T>> _safe<T>(Future<List<T>> Function() f) async {
    try {
      return await f();
    } catch (e) {
      debugPrint('Products history load: $e');
      return <T>[];
    }
  }

  Future<void> _load({bool force = false}) async {
    final access = context.read<CurrentAccess>();
    final sales = access.canAccessModule(RestrictedModules.invoices);
    final purchases = access.canAccessModule(RestrictedModules.purchases);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await Future.wait<List<dynamic>>([
        _safe(() => NewProductService.getNewProducts(forceRefresh: true)),
        sales ? _safe(() => InvoiceService().fetchInvoices(forceRefresh: force)) : Future.value(<Invoice>[]),
        purchases ? _safe(() => PurchaseService.getAllPurchases(forceRefresh: force)) : Future.value(<Purchase>[]),
        sales ? _safe(() => EstimateService().fetchEstimates(forceRefresh: force)) : Future.value(<Estimate>[]),
        sales ? _safe(() => SaleOrderService.fetchOrders(forceRefresh: force)) : Future.value(<SaleOrder>[]),
        sales ? _safe(() => SaleReturnService.getAllSaleReturns()) : Future.value(<SaleReturn>[]),
        purchases ? _safe(() => PurchaseReturnService.getAllPurchaseReturns()) : Future.value(<PurchaseReturn>[]),
        _safe(() async {
          final s = await FirebaseFirestore.instance.collection('new_product_adjustments').get();
          return s.docs.map((d) => d.data()).toList();
        }),
      ]);
      _products = r[0].cast<NewProduct>()
        ..sort((a, b) => a.productName.toLowerCase().compareTo(b.productName.toLowerCase()));
      _invoices = r[1].cast<Invoice>();
      _purchases = r[2].cast<Purchase>();
      _estimates = r[3].cast<Estimate>();
      _saleOrders = r[4].cast<SaleOrder>();
      _saleReturns = r[5].cast<SaleReturn>();
      _purchaseReturns = r[6].cast<PurchaseReturn>();
      _adjustments = r[7].cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_selectedId == null || !_products.any((p) => p.productId == _selectedId)) {
          final list = _itemsForTab();
          _selectedId = list.isNotEmpty ? list.first.productId : null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  // ── helpers ─────────────────────────────────────────────────────────────
  static String _k(String s) => s.trim().toLowerCase();

  static DateTime? _parse(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    final iso = DateTime.tryParse(v.trim());
    if (iso != null) return iso;
    final p = v.trim().split(RegExp(r'[-/. ]'));
    if (p.length < 3) return null;
    final a = int.tryParse(p[0]), b = int.tryParse(p[1]), c = int.tryParse(p[2]);
    if (a == null || b == null || c == null) return null;
    if (p[0].length == 4) return DateTime(a, b, c);
    return DateTime(c, b, a);
  }

  static String _date(DateTime? d) => d == null
      ? '--'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  static String _rs(double v) {
    final neg = v < 0;
    final parts = v.abs().toStringAsFixed(2).split('.');
    var whole = parts[0];
    if (whole.length > 3) {
      final last3 = whole.substring(whole.length - 3);
      var rest = whole.substring(0, whole.length - 3);
      final g = <String>[];
      while (rest.length > 2) {
        g.insert(0, rest.substring(rest.length - 2));
        rest = rest.substring(0, rest.length - 2);
      }
      if (rest.isNotEmpty) g.insert(0, rest);
      whole = '${g.join(',')},$last3';
    }
    return '${neg ? '-' : ''}₹ $whole.${parts[1]}';
  }

  static String _q(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  NewProduct? get _selected {
    for (final p in _products) {
      if (p.productId == _selectedId) return p;
    }
    return null;
  }

  List<NewProduct> _itemsForTab() {
    final q = _k(_itemSearch);
    Iterable<NewProduct> list = _products;
    if (_tab == _Tab.products) list = list.where((p) => p.itemType != 'Service');
    if (_tab == _Tab.services) list = list.where((p) => p.itemType == 'Service');
    if (_tab == _Tab.category && _selectedGroup != null) {
      list = list.where((p) => _k(p.category.isEmpty ? 'Uncategorised' : p.category) == _k(_selectedGroup!));
    }
    if (_tab == _Tab.units && _selectedGroup != null) {
      list = list.where((p) => _k(p.unit) == _k(_selectedGroup!));
    }
    if (q.isNotEmpty) {
      list = list.where((p) => _k(p.productName).contains(q) || _k(p.productCode).contains(q));
    }
    return list.toList();
  }

  Map<String, List<NewProduct>> get _groups {
    final m = <String, List<NewProduct>>{};
    for (final p in _products) {
      final key = _tab == _Tab.category ? (p.category.trim().isEmpty ? 'Uncategorised' : p.category.trim()) : p.unit;
      m.putIfAbsent(key, () => []).add(p);
    }
    return Map.fromEntries(m.entries.toList()..sort((a, b) => _k(a.key).compareTo(_k(b.key))));
  }

  /// Name key: lower-case, letters/digits only.
  static String _n(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Same, without a leading "1) " / "12. " number and without "(CODE)".
  static String _nBase(String s) => _n(s
      .replaceFirst(RegExp(r'^\s*\d+\s*[).:-]\s*'), '')
      .replaceAll(RegExp(r'\([^)]*\)'), ''));

  /// Every movement of [p] across the app.
  List<_Txn> _txnsFor(NewProduct p) {
    final name = _k(p.productName);
    final full = _n(p.productName);
    final base = _nBase(p.productName);
    bool sameName(String desc) {
      if (desc.trim().isEmpty) return false;
      if (_k(desc) == name || _n(desc) == full) return true;
      final b = _nBase(desc);
      return base.length >= 3 && b == base;
    }

    // Linked id wins when that product still exists; if it was removed
    // (sold out and created again later) fall back to the name.
    final liveIds = {for (final x in _products) x.productId};
    bool match(String? id, String desc) {
      if (id != null && id.isNotEmpty && liveIds.contains(id)) return id == p.productId;
      return sameName(desc);
    }

    final out = <_Txn>[];

    for (final i in _invoices) {
      final party = (i.customer?.name.isNotEmpty == true) ? i.customer!.name : i.vendorName;
      final status = i.status == 'Cancelled' ? 'Cancelled' : i.effectiveStatus;
      for (final li in i.lineItems) {
        if (match(li.newProductId, li.description)) {
          out.add(_Txn('Sale', i.invoiceNo, party, i.purchaseDateTime ?? i.addedAt, li.quantity.toDouble(), li.unitPrice, status));
        }
      }
      if (!i.usesLineItems && sameName(i.productName)) {
        out.add(_Txn('Sale', i.invoiceNo, party, i.purchaseDateTime ?? i.addedAt, i.quantity.toDouble(), i.amount, status));
      }
    }
    for (final pu in _purchases) {
      final d = _parse(pu.purchaseDate) ?? pu.createdAt;
      for (final li in pu.lineItems) {
        if (match(li.newProductId, li.description)) {
          out.add(_Txn('Purchase', pu.invoiceNumber, pu.displayVendorName, d, li.quantity.toDouble(), li.unitPrice,
              pu.paymentType.isEmpty ? 'Paid' : pu.paymentType));
        }
      }
      if (!pu.usesLineItems && sameName(pu.productName)) {
        out.add(_Txn('Purchase', pu.invoiceNumber, pu.displayVendorName, d, pu.quantity.toDouble(), pu.cost, pu.paymentType));
      }
    }
    for (final e in _estimates) {
      for (final li in e.lineItems) {
        if (match(li.newProductId, li.description)) {
          out.add(_Txn('Estimate', e.referenceNo, e.partyName, e.estimateDateTime ?? e.addedAt, li.quantity.toDouble(), li.unitPrice,
              e.effectiveStatus));
        }
      }
    }
    for (final o in _saleOrders) {
      for (final li in o.lineItems) {
        if (match(li.newProductId, li.description)) {
          out.add(_Txn('Sale Order', o.orderNo, o.customer?.name ?? '--', _parse(o.orderDate) ?? o.createdAt,
              li.quantity.toDouble(), li.unitPrice, o.status));
        }
      }
    }
    for (final x in _saleReturns) {
      if (sameName(x.productName)) {
        out.add(_Txn('Sale Return', x.referenceInvoice, x.customerName, _parse(x.returnDate) ?? x.createdAt,
            x.quantity.toDouble(), x.quantity == 0 ? 0 : x.amount / x.quantity, x.reason));
      }
    }
    for (final x in _purchaseReturns) {
      if (sameName(x.productName)) {
        out.add(_Txn('Purchase Return', x.referenceInvoice, x.vendorName, _parse(x.returnDate) ?? x.createdAt,
            x.quantity.toDouble(), x.quantity == 0 ? 0 : x.amount / x.quantity, x.reason));
      }
    }
    for (final a in _adjustments) {
      if ((a['productId'] ?? '') != p.productId) continue;
      final ts = a['date'];
      final reduce = a['type'] == 'reduce';
      out.add(_Txn(
        reduce ? 'Reduce Adjustment' : 'Add Adjustment',
        '--',
        (a['details'] ?? '').toString().isEmpty ? (a['by'] ?? '').toString() : a['details'].toString(),
        ts is Timestamp ? ts.toDate() : null,
        (a['quantity'] as num?)?.toDouble() ?? 0,
        (a['price'] as num?)?.toDouble() ?? 0,
        'Done',
      ));
    }
    // Opening Stock (like Vyapar) = what the item had before the movements
    // above: current − in + out.
    double inQty = 0, outQty = 0;
    for (final t in out) {
      if (t.status == 'Cancelled') continue;
      switch (t.type) {
        case 'Purchase':
        case 'Sale Return':
        case 'Add Adjustment':
          inQty += t.qty;
          break;
        case 'Sale':
        case 'Purchase Return':
        case 'Reduce Adjustment':
          outQty += t.qty;
          break;
      }
    }
    final opening = p.quantity - inQty + outQty;
    if (opening > 0) {
      DateTime? first;
      for (final t in out) {
        if (t.date != null && (first == null || t.date!.isBefore(first))) first = t.date;
      }
      DateTime openDate = p.createdAt ?? p.purchaseDate;
      if (first != null && first.isBefore(openDate)) openDate = first;
      out.add(_Txn('Opening Stock', '--', 'Opening Stock', openDate, opening, p.purchaseCost, ''));
    }
    out.sort((a, b) => (b.date ?? DateTime(2000)).compareTo(a.date ?? DateTime(2000)));
    return out;
  }

  // ── actions ─────────────────────────────────────────────────────────────
  Future<void> _addItem() async {
    final saved = await AddItemDialog.show(context);
    if (saved == true) _load(force: true);
  }

  Future<void> _adjust(NewProduct p) async {
    final res = await showDialog<({bool reduce, int qty, double price, String details, DateTime date})>(
      context: context,
      builder: (_) => _AdjustDialog(product: p),
    );
    if (res == null || res.qty <= 0) return;
    final delta = res.reduce ? -res.qty : res.qty;
    final newQty = (p.quantity + delta) < 0 ? 0 : p.quantity + delta;
    try {
      final ref = FirebaseFirestore.instance.collection('new_products').doc(p.productId);
      final avail = p.availableQuantityForSale + delta;
      await ref.update({
        'quantity': newQty,
        'availableQuantityForSale': avail < 0 ? 0 : avail,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      await FirebaseFirestore.instance.collection('new_product_adjustments').add({
        'productId': p.productId,
        'productName': p.productName,
        'type': res.reduce ? 'reduce' : 'add',
        'quantity': res.qty,
        'price': res.price,
        'details': res.details,
        'date': Timestamp.fromDate(res.date),
        'by': CurrentUserService.nameSync,
        'createdAt': FieldValue.serverTimestamp(),
      });
      try {
        await InventoryService.incrementQuantityByName(
          name: p.productName,
          delta: delta,
          branch: p.branch.toLowerCase().contains('ops') ? 2 : 1,
        );
      } catch (_) {}
      ActivityLogService.logEdit(
        module: 'New Products',
        itemName: p.productName,
        before: {'quantity': p.quantity},
        after: {'quantity': newQty, 'adjustment': '${res.reduce ? 'Reduce' : 'Add'} ${res.qty}'},
      );
      NewProductService.clearCache();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Stock ${res.reduce ? 'reduced' : 'added'}: ${p.productName} → $newQty'),
        backgroundColor: kGreen,
        behavior: SnackBarBehavior.floating,
      ));
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not adjust: $e'), backgroundColor: kRed));
    }
  }

  Future<void> _pdfTxns(NewProduct p, List<_Txn> list) async {
    try {
      await SalesExportService.pdf(
        title: 'Item ${p.productName}',
        headers: const ['Type', 'Invoice/Ref', 'Name', 'Date', 'Quantity', 'Price/Unit', 'Status'],
        rows: [for (final t in list) <Object?>[t.type, t.ref, t.name, _date(t.date), t.qty, t.price, t.status]],
        moneyCols: const {5},
        summary: [
          MapEntry('Sale Price', _rs(p.salePrice)),
          MapEntry('Purchase Price', _rs(p.purchaseCost)),
          MapEntry('Stock Quantity', '${p.quantity}'),
          MapEntry('Stock Value', _rs(p.quantity * p.purchaseCost)),
        ],
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PDF export failed: $e'), backgroundColor: kRed));
    }
  }

  Future<void> _exportTxns(NewProduct p, List<_Txn> list) async {
    try {
      await SalesExportService.excel(
        title: 'Item ${p.productName}',
        headers: const ['Type', 'Invoice/Ref', 'Name', 'Date', 'Quantity', 'Price/Unit', 'Status'],
        rows: [for (final t in list) <Object?>[t.type, t.ref, t.name, _date(t.date), t.qty, t.price, t.status]],
        summary: [
          MapEntry('Stock Quantity', '${p.quantity}'),
          MapEntry('Stock Value', _rs(p.quantity * p.purchaseCost)),
        ],
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Excel export failed: $e'), backgroundColor: kRed));
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // UI
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 900;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: kText,
        elevation: 0.5,
        title: const Text('Products History', style: TextStyle(fontWeight: FontWeight.w700, color: kText)),
        actions: [
          IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _loading ? null : () => _load(force: true)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(child: Text('Could not load: $_error'))
          : Column(children: [
        _tabs(),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(width: 320, child: _leftPanel()),
              const SizedBox(width: 10),
              Expanded(child: _rightPanel()),
            ])
                : (_selectedId == null || _tab == _Tab.category && _selectedGroup == null || _tab == _Tab.units && _selectedGroup == null)
                ? _leftPanel()
                : Column(children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _selectedId = null;
                    if (_tab == _Tab.category || _tab == _Tab.units) _selectedGroup = null;
                  }),
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  label: const Text('All items'),
                ),
              ),
              Expanded(child: _rightPanel()),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _tabs() {
    Widget tab(_Tab t, String label) {
      final sel = _tab == t;
      return Expanded(
        child: InkWell(
          onTap: () => setState(() {
            _tab = t;
            _selectedGroup = null;
            _itemSearch = '';
            _itemSearchCtrl.clear();
            final list = _itemsForTab();
            _selectedId = (t == _Tab.category || t == _Tab.units) ? null : (list.isNotEmpty ? list.first.productId : null);
          }),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: sel ? kBlue : Colors.transparent, width: 3)),
            ),
            alignment: Alignment.center,
            child: Text(label,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: sel ? kBlue : kSub)),
          ),
        ),
      );
    }

    return Container(
      color: Colors.white,
      child: Row(children: [
        tab(_Tab.products, 'PRODUCTS'),
        tab(_Tab.services, 'SERVICES'),
        tab(_Tab.category, 'CATEGORY'),
        tab(_Tab.units, 'UNITS'),
      ]),
    );
  }

  Widget _card({required Widget child}) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: kBorder),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  // ── Left ────────────────────────────────────────────────────────────────
  Widget _leftPanel() {
    final grouped = _tab == _Tab.category || _tab == _Tab.units;
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: Row(children: [
            if (_showItemSearch)
              Expanded(
                child: TextField(
                  controller: _itemSearchCtrl,
                  autofocus: true,
                  onChanged: (v) => setState(() => _itemSearch = v),
                  style: const TextStyle(fontSize: 13, color: kText),
                  decoration: InputDecoration(
                    hintText: 'Search item',
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() {
                        _showItemSearch = false;
                        _itemSearch = '';
                        _itemSearchCtrl.clear();
                      }),
                    ),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                  ),
                ),
              )
            else ...[
              InkWell(
                onTap: () => setState(() => _showItemSearch = true),
                customBorder: const CircleBorder(),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: kHead, shape: BoxShape.circle, border: Border.all(color: kBorder)),
                  child: const Icon(Icons.search_rounded, size: 18, color: kSub),
                ),
              ),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: _addItem,
                style: ElevatedButton.styleFrom(
                  backgroundColor: kOrange,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add Item', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ]),
        ),
        if (grouped && _selectedGroup != null)
          InkWell(
            onTap: () => setState(() {
              _selectedGroup = null;
              _selectedId = null;
            }),
            child: Container(
              color: kSel,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(children: [
                const Icon(Icons.arrow_back_rounded, size: 16, color: kBlue),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('${_tab == _Tab.category ? 'Category' : 'Unit'}: $_selectedGroup',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: kBlue, fontSize: 12.5)),
                ),
              ]),
            ),
          ),
        Container(
          color: kHead,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            Expanded(
              child: Text(grouped && _selectedGroup == null ? (_tab == _Tab.category ? 'CATEGORY' : 'UNIT') : 'ITEM',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: kSub)),
            ),
            Text(grouped && _selectedGroup == null ? 'ITEMS' : 'QUANTITY',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: kSub)),
          ]),
        ),
        Expanded(child: grouped && _selectedGroup == null ? _groupList() : _itemList()),
      ]),
    );
  }

  Widget _groupList() {
    final g = _groups;
    if (g.isEmpty) return const Center(child: Text('Nothing here yet', style: TextStyle(color: kSub)));
    return ListView(children: [
      for (final e in g.entries)
        InkWell(
          onTap: () => setState(() {
            _selectedGroup = e.key;
            final list = _itemsForTab();
            _selectedId = list.isNotEmpty ? list.first.productId : null;
          }),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFF0F2F5)))),
            child: Row(children: [
              Expanded(child: Text(e.key, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kText))),
              Text('${e.value.length}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kBlue)),
              const Icon(Icons.chevron_right_rounded, size: 18, color: kMute),
            ]),
          ),
        ),
    ]);
  }

  Widget _itemList() {
    final list = _itemsForTab();
    if (list.isEmpty) return const Center(child: Text('No items', style: TextStyle(color: kSub)));
    return ListView.builder(
      itemCount: list.length,
      itemBuilder: (_, i) {
        final p = list[i];
        final sel = p.productId == _selectedId;
        return InkWell(
          onTap: () => setState(() => _selectedId = p.productId),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: sel ? kSel : null,
              border: const Border(bottom: BorderSide(color: Color(0xFFF0F2F5))),
            ),
            child: Row(children: [
              Expanded(
                child: Text(p.productName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: sel ? FontWeight.w700 : FontWeight.w600, color: kText)),
              ),
              const SizedBox(width: 8),
              Text('${p.quantity}',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.quantity > 0 ? kGreen : kRed)),
            ]),
          ),
        );
      },
    );
  }

  // ── Right ───────────────────────────────────────────────────────────────
  Widget _rightPanel() {
    final p = _selected;
    if (p == null) {
      return _card(
        child: const Center(child: Text('Select an item on the left', style: TextStyle(color: kSub, fontWeight: FontWeight.w600))),
      );
    }
    final all = _txnsFor(p);
    final q = _k(_txnSearch);
    final txns = q.isEmpty
        ? all
        : all.where((t) => '${t.type} ${t.ref} ${t.name} ${t.status}'.toLowerCase().contains(q)).toList();

    Widget stat(String label, String value, {CrossAxisAlignment align = CrossAxisAlignment.start, Color color = kText}) =>
        Column(crossAxisAlignment: align, children: [
          Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kSub, letterSpacing: 0.3)),
          const SizedBox(height: 3),
          Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: color)),
        ]);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Text(p.productName.toUpperCase(),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kText)),
              ),
              ElevatedButton.icon(
                onPressed: () => _adjust(p),
                style: ElevatedButton.styleFrom(
                  backgroundColor: kBlue,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
                icon: const Icon(Icons.tune_rounded, size: 17),
                label: const Text('ADJUST ITEM', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
              ),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 36, runSpacing: 12, children: [
              stat('SALE PRICE', '${_rs(p.salePrice)} (excl)'),
              stat('PURCHASE PRICE', '${_rs(p.purchaseCost)} (excl)'),
              stat('STOCK QUANTITY', '${p.quantity}', color: p.quantity > 0 ? kGreen : kRed),
              stat('STOCK VALUE', _rs(p.quantity * p.purchaseCost)),
              if (p.category.isNotEmpty) stat('CATEGORY', p.category),
              stat('FIRM', p.branch),
            ]),
          ]),
        ),
      ),
      const SizedBox(height: 10),
      Expanded(
        child: _card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              child: Row(children: [
                const Text('TRANSACTIONS', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: kText)),
                const SizedBox(width: 8),
                Text('(${txns.length})', style: const TextStyle(color: kSub, fontWeight: FontWeight.w600)),
                const Spacer(),
                SizedBox(
                  width: 200,
                  child: TextField(
                    controller: _txnSearchCtrl,
                    onChanged: (v) => setState(() => _txnSearch = v),
                    style: const TextStyle(fontSize: 13, color: kText),
                    decoration: InputDecoration(
                      hintText: 'Search',
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Export to Excel',
                  icon: const Icon(Icons.grid_on_rounded, color: Color(0xFF1E9E48)),
                  onPressed: txns.isEmpty ? null : () => _exportTxns(p, txns),
                ),
                IconButton(
                  tooltip: 'PDF / Print',
                  icon: const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFE5483D)),
                  onPressed: txns.isEmpty ? null : () => _pdfTxns(p, txns),
                ),
              ]),
            ),
            const Divider(height: 1, color: kBorder),
            Expanded(child: _txnTable(txns)),
          ]),
        ),
      ),
    ]);
  }

  static const _cols = ['TYPE', 'INVOICE/ REF', 'NAME', 'DATE', 'QUANTITY', 'PRICE/ UNIT', 'STATUS'];
  static const _flex = [3, 2, 4, 2, 2, 3, 2];

  Color _typeColor(String type) {
    if (type.startsWith('Sale Return') || type.startsWith('Reduce')) return kRed;
    if (type.startsWith('Sale')) return kGreen;
    if (type.startsWith('Purchase Return')) return kOrange;
    if (type.startsWith('Purchase') || type.startsWith('Add')) return kBlue;
    return kMute;
  }

  Widget _txnTable(List<_Txn> txns) {
    return LayoutBuilder(builder: (_, c) {
      final width = c.maxWidth < 760 ? 760.0 : c.maxWidth;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: width,
          child: Column(children: [
            Container(
              color: kHead,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(children: [
                const SizedBox(width: 16),
                for (var i = 0; i < _cols.length; i++)
                  Expanded(
                    flex: _flex[i],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(_cols[i],
                          textAlign: i == 4 || i == 5 ? TextAlign.right : TextAlign.left,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: kSub)),
                    ),
                  ),
              ]),
            ),
            Expanded(
              child: txns.isEmpty
                  ? const Center(child: Text('No transactions for this item yet', style: TextStyle(color: kSub)))
                  : ListView.builder(
                itemCount: txns.length,
                itemBuilder: (_, i) {
                  final t = txns[i];
                  final cells = [
                    t.type,
                    t.ref.isEmpty ? '--' : t.ref,
                    t.name.isEmpty ? '--' : t.name,
                    _date(t.date),
                    _q(t.qty),
                    _rs(t.price),
                    t.status,
                  ];
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFF0F2F5)))),
                    child: Row(children: [
                      Container(
                        width: 8,
                        height: 8,
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(color: _typeColor(t.type), shape: BoxShape.circle),
                      ),
                      for (var c = 0; c < cells.length; c++)
                        Expanded(
                          flex: _flex[c],
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(cells[c],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: c == 4 || c == 5 ? TextAlign.right : TextAlign.left,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: c == 0 || c == 2 ? FontWeight.w600 : FontWeight.w500,
                                  color: c == 6 && t.status == 'Paid' ? kGreen : kText,
                                )),
                          ),
                        ),
                    ]),
                  );
                },
              ),
            ),
          ]),
        ),
      );
    });
  }
}

// ── Adjust Item popup (Vyapar "Stock Adjustment") ──────────────────────────
class _AdjustDialog extends StatefulWidget {
  final NewProduct product;
  const _AdjustDialog({required this.product});

  @override
  State<_AdjustDialog> createState() => _AdjustDialogState();
}

class _AdjustDialogState extends State<_AdjustDialog> {
  bool _reduce = false;
  final _qty = TextEditingController();
  late final TextEditingController _price =
  TextEditingController(text: widget.product.purchaseCost == 0 ? '' : widget.product.purchaseCost.toStringAsFixed(2));
  final _details = TextEditingController();
  DateTime _date = DateTime.now();

  @override
  void dispose() {
    _qty.dispose();
    _price.dispose();
    _details.dispose();
    super.dispose();
  }

  InputDecoration _dec(String label) => InputDecoration(
    labelText: label,
    isDense: true,
    border: const OutlineInputBorder(),
  );

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final q = int.tryParse(_qty.text.trim()) ?? 0;
    final after = _reduce ? (p.quantity - q < 0 ? 0 : p.quantity - q) : p.quantity + q;
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      title: Row(children: [
        const Expanded(child: Text('Stock Adjustment', style: TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF111827)))),
        Text('Add', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _reduce ? Colors.grey : const Color(0xFF2F6FE4))),
        Switch(value: _reduce, onChanged: (v) => setState(() => _reduce = v), activeThumbColor: const Color(0xFFE94D5F)),
        Text('Reduce', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _reduce ? const Color(0xFFE94D5F) : Colors.grey)),
      ]),
      content: SizedBox(
        width: 440,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Item: ${p.productName}', style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF111827))),
          const SizedBox(height: 4),
          Text('Current stock: ${p.quantity}', style: const TextStyle(color: Color(0xFF4B5563))),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _qty,
                autofocus: true,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: _dec('Total Qty *'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _dec('At Price'),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          InkWell(
            onTap: () async {
              final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime.now());
              if (d != null) setState(() => _date = d);
            },
            child: InputDecorator(
              decoration: _dec('Adjustment Date'),
              child: Text('${_date.day.toString().padLeft(2, '0')}/${_date.month.toString().padLeft(2, '0')}/${_date.year}'),
            ),
          ),
          const SizedBox(height: 10),
          TextField(controller: _details, decoration: _dec('Details (reason)')),
          const SizedBox(height: 12),
          Text('Stock after adjustment: $after',
              style: TextStyle(fontWeight: FontWeight.w800, color: _reduce ? const Color(0xFFE94D5F) : const Color(0xFF16A34A))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: q <= 0
              ? null
              : () => Navigator.pop(context, (
          reduce: _reduce,
          qty: q,
          price: double.tryParse(_price.text.trim()) ?? 0,
          details: _details.text.trim(),
          date: _date,
          )),
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2F6FE4), foregroundColor: Colors.white),
          child: const Text('Save'),
        ),
      ],
    );
  }
}