// lib/screens/invoices/credit_note_from_invoice_screen.dart
//
// Sale Invoices ⋮ → "Convert To Return" — Vyapar "Credit Note" style page,
// pre-filled from the invoice:
//
//   tab strip (Credit Note #1 ×)
//   Credit Note
//   Party (from invoice) · Phone        Return No / Date / Invoice No /
//                                       Invoice Date / State of supply
//   # | ITEM | SOLD QTY | RETURN QTY | UNIT | PRICE/UNIT | DISCOUNT | TAX | AMOUNT
//   TOTAL
//   Reason · "Add returned qty back to stock"            Total (credit)
//   Save
//
// On Save: one Sale Return entry per returned item (existing
// sale_returns collection) and, when ticked, the qty goes back to the
// linked New Product (+ inventory copy).

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/models/sale_return.dart';
import 'package:cda_inventory/services/inventory_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/sale_return_service.dart';

class CreditNoteFromInvoiceScreen extends StatefulWidget {
  final Invoice invoice;
  const CreditNoteFromInvoiceScreen({super.key, required this.invoice});

  @override
  State<CreditNoteFromInvoiceScreen> createState() => _CreditNoteFromInvoiceScreenState();
}

class _Row {
  final String name;
  final String? productId;
  final String unit;
  final int sold;
  final double unitPrice; // without tax
  final double discPercent;
  final double taxPercent;
  final TextEditingController qty;

  _Row({
    required this.name,
    required this.productId,
    required this.unit,
    required this.sold,
    required this.unitPrice,
    required this.discPercent,
    required this.taxPercent,
  }) : qty = TextEditingController(text: '$sold');

  int get q => (int.tryParse(qty.text.trim()) ?? 0).clamp(0, sold).toInt();
  double get gross => q * unitPrice;
  double get disc => gross * discPercent / 100;
  double get tax => (gross - disc) * taxPercent / 100;
  double get amount => gross - disc + tax;
}

class _CreditNoteFromInvoiceScreenState extends State<CreditNoteFromInvoiceScreen> {
  static const Color kBg = Color(0xFFF4F6F9);
  static const Color kTabBar = Color(0xFFECEEF1);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kGreen = Color(0xFF00B894);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHeaderBg = Color(0xFFF7F9FC);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kMute = Color(0xFF9CA3AF);

  static const _reasons = [
    'Damaged Goods',
    'Wrong Item Delivered',
    'Excess Quantity',
    'Quality Issue',
    'Customer Not Satisfied',
    'Size/ Fit Issue',
    'Other',
  ];

  late final List<_Row> _rows;
  late final String _returnNo;
  DateTime _date = DateTime.now();
  String _reason = _reasons.first;
  bool _backToStock = true;
  bool _saving = false;

  Invoice get inv => widget.invoice;
  String get _party => (inv.customer?.name.isNotEmpty == true) ? inv.customer!.name : inv.vendorName;

  @override
  void initState() {
    super.initState();
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    _returnNo = 'CN-${ts.substring(ts.length - 5)}';
    if (inv.usesLineItems) {
      _rows = [
        for (final li in inv.lineItems)
          if (li.description.trim().isNotEmpty && li.quantity > 0)
            _Row(
              name: li.description.trim(),
              productId: li.newProductId,
              unit: li.unit,
              sold: li.quantity,
              unitPrice: li.unitPrice,
              discPercent: li.discountPercent,
              taxPercent: li.taxPercent,
            ),
      ];
    } else {
      _rows = [
        if (inv.productName.isNotEmpty && inv.quantity > 0)
          _Row(
            name: inv.productName,
            productId: null,
            unit: 'NONE',
            sold: inv.quantity,
            unitPrice: inv.displayAmount / inv.quantity,
            discPercent: 0,
            taxPercent: 0,
          ),
      ];
    }
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.qty.dispose();
    }
    super.dispose();
  }

  double get _total => _rows.fold(0.0, (s, r) => s + r.amount);
  int get _totalQty => _rows.fold(0, (s, r) => s + r.q);

  static String _d(DateTime? d) => d == null
      ? '--'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  static String _rs(double v) => '₹${v.toStringAsFixed(2)}';

  void _snack(String m, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating),
  );

  Future<void> _addBackToStock(_Row r) async {
    final pid = r.productId;
    if (pid == null || pid.isEmpty || r.q <= 0) return;
    final ref = FirebaseFirestore.instance.collection('new_products').doc(pid);
    final doc = await ref.get();
    if (!doc.exists) return; // product removed (sold out) — nothing to add to
    final p = NewProduct.fromFirestore(doc);
    await ref.update({
      'quantity': p.quantity + r.q,
      'availableQuantityForSale': p.availableQuantityForSale + r.q,
      'status': NewProductService.stockIn,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    try {
      await InventoryService.incrementQuantityByName(
        name: p.productName,
        delta: r.q,
        branch: p.branch.toLowerCase().contains('ops') ? 2 : 1,
      );
    } catch (_) {}
  }

  Future<void> _save() async {
    final picked = _rows.where((r) => r.q > 0).toList();
    if (picked.isEmpty) {
      _snack('Enter a return qty for at least one item', error: true);
      return;
    }
    setState(() => _saving = true);
    final dateStr =
        '${_date.day.toString().padLeft(2, '0')}-${_date.month.toString().padLeft(2, '0')}-${_date.year}';
    var ok = 0, stockMissed = 0;
    for (final r in picked) {
      final res = await SaleReturnService.addSaleReturn(SaleReturn(
        productName: r.name,
        customerName: _party,
        quantity: r.q,
        amount: double.parse(r.amount.toStringAsFixed(2)),
        reason: '$_reason ($_returnNo)',
        referenceInvoice: inv.invoiceNo,
        branch: (inv.branch == null || inv.branch!.isEmpty) ? 'Branch 1' : inv.branch!,
        returnDate: dateStr,
      ));
      if (res['success'] == true) {
        ok++;
        if (_backToStock) {
          if (r.productId == null) {
            stockMissed++;
          } else {
            try {
              await _addBackToStock(r);
            } catch (_) {
              stockMissed++;
            }
          }
        }
      }
    }
    NewProductService.clearCache();
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok == 0) {
      _snack('Could not save the return', error: true);
      return;
    }
    _snack('Credit Note $_returnNo saved · $ok item(s)'
        '${_backToStock && stockMissed > 0 ? ' · $stockMissed item(s) not linked to New Products' : ''}');
    await Future.delayed(const Duration(milliseconds: 600));
    if (mounted) Navigator.pop(context, true);
  }

  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Column(children: [
          _tabStrip(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Text('Credit Note', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kText)),
                  const SizedBox(height: 16),
                  _header(),
                  const SizedBox(height: 20),
                  _table(),
                  const SizedBox(height: 20),
                  _bottom(),
                ]),
              ),
            ),
          ),
          _footer(),
        ]),
      ),
    );
  }

  Widget _tabStrip() => Container(
    height: 46,
    color: kTabBar,
    child: Row(children: [
      IconButton(
        icon: const Icon(Icons.arrow_back_rounded, size: 19, color: kSub),
        onPressed: () => Navigator.pop(context),
      ),
      Container(
        margin: const EdgeInsets.only(top: 7),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Text('Credit Note #1', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: kText)),
          const SizedBox(width: 10),
          InkWell(onTap: () => Navigator.pop(context), child: const Icon(Icons.close_rounded, size: 15, color: kMute)),
        ]),
      ),
      const Spacer(),
    ]),
  );

  Widget _box(String label, String value, {VoidCallback? onTap, IconData? icon}) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(6),
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: kSub, fontSize: 12.5),
        isDense: true,
        filled: true,
        fillColor: onTap == null ? kHeaderBg : Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
      ),
      child: Row(children: [
        Expanded(child: Text(value, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: kText))),
        if (icon != null) Icon(icon, size: 15, color: kBlue),
      ]),
    ),
  );

  Widget _meta(String label, String value, {VoidCallback? onTap}) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      Text(label, style: const TextStyle(fontSize: 12.5, color: kSub)),
      const SizedBox(width: 14),
      SizedBox(
        width: 180,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: onTap == null ? kHeaderBg : Colors.white,
              border: Border.all(color: kBorder),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(children: [
              Expanded(child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, color: kText))),
              if (onTap != null) ...[
                const SizedBox(width: 6),
                const Icon(Icons.calendar_today_rounded, size: 14, color: kBlue),
              ],
            ]),
          ),
        ),
      ),
    ]),
  );

  Widget _header() {
    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(flex: 2, child: _box('Party', _party)),
        const SizedBox(width: 10),
        Expanded(child: _box('Phone No.', inv.customer?.phone ?? '--')),
      ]),
      if ((inv.customer?.billingAddress ?? '').isNotEmpty) ...[
        const SizedBox(height: 8),
        _box('Billing Address', inv.customer!.billingAddress!),
      ],
    ]);
    final right = Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
      _meta('Return No.', _returnNo),
      _meta('Date', _d(_date), onTap: () async {
        final p = await showDatePicker(
          context: context,
          initialDate: _date,
          firstDate: DateTime(2020),
          lastDate: DateTime.now().add(const Duration(days: 365)),
        );
        if (p != null) setState(() => _date = p);
      }),
      _meta('Invoice Number', inv.invoiceNo),
      _meta('Invoice Date', _d(inv.purchaseDateTime ?? inv.addedAt)),
      _meta('State of supply', (inv.customer?.placeOfSupply ?? '').isEmpty ? '--' : inv.customer!.placeOfSupply),
    ]);
    return LayoutBuilder(builder: (_, c) {
      if (c.maxWidth < 760) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [left, const SizedBox(height: 14), right]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: left),
        const SizedBox(width: 28),
        Expanded(child: right),
      ]);
    });
  }

  static const _cols = ['#', 'ITEM', 'SOLD QTY', 'RETURN QTY', 'UNIT', 'PRICE/UNIT', 'DISCOUNT', 'TAX', 'AMOUNT'];
  static const _w = [36.0, 240.0, 80.0, 100.0, 70.0, 110.0, 100.0, 100.0, 120.0];

  Widget _cell(int i, Widget child, {bool right = false}) => Container(
    width: _w[i],
    height: 46,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    alignment: right ? Alignment.centerRight : Alignment.centerLeft,
    decoration: i == 0 ? null : const BoxDecoration(border: Border(left: BorderSide(color: kBorder))),
    child: child,
  );

  Widget _table() {
    final totalW = _w.fold(0.0, (s, w) => s + w);
    const txt = TextStyle(fontSize: 12.5, color: kText);
    return LayoutBuilder(builder: (_, c) {
      final width = c.maxWidth > totalW ? c.maxWidth : totalW;
      final extra = width - totalW;
      Widget cellW(int i, Widget child, {bool right = false}) => i == 1
          ? Container(
        width: _w[1] + extra,
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.centerLeft,
        decoration: const BoxDecoration(border: Border(left: BorderSide(color: kBorder))),
        child: child,
      )
          : _cell(i, child, right: right);
      return Container(
        decoration: BoxDecoration(border: Border.all(color: kBorder)),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Column(children: [
              Container(
                color: kHeaderBg,
                child: Row(children: [
                  for (var i = 0; i < _cols.length; i++)
                    cellW(i, Text(_cols[i], style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kSub)), right: i >= 2 && i != 4),
                ]),
              ),
              if (_rows.isEmpty)
                const Padding(padding: EdgeInsets.all(20), child: Text('This invoice has no items to return.', style: TextStyle(color: kSub))),
              for (var r = 0; r < _rows.length; r++)
                Container(
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
                  child: Row(children: [
                    cellW(0, Text('${r + 1}', style: const TextStyle(fontSize: 12, color: kMute))),
                    cellW(1, Text(_rows[r].name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: kText))),
                    cellW(2, Text('${_rows[r].sold}', style: txt), right: true),
                    cellW(
                      3,
                      TextField(
                        controller: _rows[r].qty,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.right,
                        onChanged: (_) => setState(() {}),
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: (int.tryParse(_rows[r].qty.text.trim()) ?? 0) > _rows[r].sold ? kRed : kBlue),
                        decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                      ),
                      right: true,
                    ),
                    cellW(4, Text(_rows[r].unit == 'NONE' ? '' : _rows[r].unit, style: txt)),
                    cellW(5, Text(_rows[r].unitPrice.toStringAsFixed(2), style: txt), right: true),
                    cellW(6, Text(_rows[r].disc == 0 ? '' : _rows[r].disc.toStringAsFixed(2), style: txt), right: true),
                    cellW(7, Text(_rows[r].tax == 0 ? '' : '${_rows[r].tax.toStringAsFixed(2)} (${_rows[r].taxPercent.toStringAsFixed(0)}%)', style: txt), right: true),
                    cellW(8, Text(_rows[r].amount.toStringAsFixed(2), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kText)), right: true),
                  ]),
                ),
              Container(
                color: kHeaderBg,
                child: Row(children: [
                  cellW(0, const SizedBox()),
                  cellW(1, const Text('TOTAL', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: kText))),
                  cellW(2, const SizedBox()),
                  cellW(3, Text('$_totalQty', style: const TextStyle(fontWeight: FontWeight.w800, color: kText)), right: true),
                  for (var i = 4; i < 8; i++) cellW(i, const SizedBox()),
                  cellW(8, Text(_total.toStringAsFixed(2), style: const TextStyle(fontWeight: FontWeight.w800, color: kText)), right: true),
                ]),
              ),
            ]),
          ),
        ),
      );
    });
  }

  Widget _bottom() {
    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(
        initialValue: _reason,
        isExpanded: true,
        dropdownColor: Colors.white,
        style: const TextStyle(fontSize: 13, color: kText),
        decoration: InputDecoration(
          labelText: 'Reason for return',
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
        ),
        items: _reasons.map((r) => DropdownMenuItem(value: r, child: Text(r, style: const TextStyle(color: kText)))).toList(),
        onChanged: (v) => setState(() => _reason = v ?? _reason),
      ),
      const SizedBox(height: 10),
      CheckboxListTile(
        value: _backToStock,
        onChanged: (v) => setState(() => _backToStock = v ?? true),
        contentPadding: EdgeInsets.zero,
        dense: true,
        activeColor: kBlue,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('Add returned qty back to stock (New Products)', style: TextStyle(fontSize: 13, color: kText)),
      ),
    ]);
    final right = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: kHeaderBg, border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(6)),
      child: Column(children: [
        Row(children: [
          const Expanded(child: Text('Items returned', style: TextStyle(color: kSub))),
          Text('$_totalQty', style: const TextStyle(fontWeight: FontWeight.w700, color: kText)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          const Expanded(child: Text('Total (Credit)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kText))),
          Text(_rs(_total), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kText)),
        ]),
      ]),
    );
    return LayoutBuilder(builder: (_, c) {
      if (c.maxWidth < 760) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [right, const SizedBox(height: 14), left]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 380, child: left),
        const Spacer(),
        SizedBox(width: 320, child: right),
      ]);
    });
  }

  Widget _footer() => Container(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: kBorder))),
    child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      OutlinedButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        style: OutlinedButton.styleFrom(
          foregroundColor: kText,
          side: const BorderSide(color: kBorder),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        ),
        child: const Text('Cancel'),
      ),
      const SizedBox(width: 12),
      ElevatedButton(
        onPressed: _saving || _rows.isEmpty ? null : _save,
        style: ElevatedButton.styleFrom(
          backgroundColor: kBlue,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 16),
        ),
        child: _saving
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Text('Save', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
    ]),
  );
}
