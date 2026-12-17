// lib/screens/reports/order_report_views.dart
//
// Vyapar-style "Sale/ Purchase Orders" and "Sale/ Purchase Order Item"
// (inside UploadedReportPanel, so This Month · From–To · Add · Upload ·
// Files · Excel · PDF · ⋮ stay on top):
//
//   FILTERS [Party filter ▾ (type or pick)] [SALE ORDER ▾] [All Orders ▾] [ALL USERS ▾]
//   Orders: DATE | ORDER NO. | NAME | DUE DATE | STATUS | TYPE | TOTAL | ADVANCE | BALANCE | ⋮
//   Items : ITEM NAME | QUANTITY | AMOUNT
//                                                       Total Amount: ₹ …

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/screens/reports/uploaded_report_panel.dart' show UrBody;
import 'package:cda_inventory/services/uploaded_report_service.dart';

const _kText = Color(0xFF111827);
const _kSub = Color(0xFF4B5563);
const _kMute = Color(0xFF9CA3AF);
const _kBorder = Color(0xFFE3E7EE);
const _kHead = Color(0xFFF7F8FA);
const _kLink = Color(0xFF1E88E5);
const _kRed = Color(0xFFE94D5F);
const _kGreen = Color(0xFF1E9E48);
const _kTeal = Color(0xFF00A383);
const _kOrange = Color(0xFFE67E22);
const _kAmber = Color(0xFFF5A300);

final _money = NumberFormat('#,##,##0.00', 'en_IN');
final _qty = NumberFormat('#,##,##0.##', 'en_IN');
final _df = DateFormat('dd/MM/yyyy');

/// One order (sale or purchase) from the app.
class OrderRec {
  final DateTime? date;
  final String no;
  final String party;
  final DateTime? due;
  final String status; // Open / Closed / Cancelled
  final String type; // Sale Order / Purchase Order
  final double total;
  final double advance;
  final String user;
  final List<({String name, double qty, double amount})> items;
  const OrderRec({
    required this.date,
    required this.no,
    required this.party,
    required this.due,
    required this.status,
    required this.type,
    required this.total,
    this.advance = 0,
    this.user = '',
    this.items = const [],
  });
  double get balance => total - advance;
}

class OrderFilter {
  String party = '';
  String type = 'Sale Order'; // Sale Order / Purchase Order / All
  String status = 'All Orders'; // All Orders / Open Orders / Closed Orders / Cancelled Orders / Overdue Orders
  String user = 'All Users';
}

const _types = ['Sale Order', 'Purchase Order', 'All'];
const _statuses = ['All Orders', 'Open Orders', 'Closed Orders', 'Cancelled Orders', 'Overdue Orders'];

/// Order status in Vyapar words: Pending → Open, Received → Closed.
String orderStatus(String s) {
  final t = s.toLowerCase();
  if (t.contains('cancel')) return 'Cancelled';
  if (t.contains('close') || t.contains('receiv') || t.contains('complet') || t.contains('convert')) return 'Closed';
  return 'Open';
}

int _col(List<String> h, List<List<String>> keys, {Set<int> skip = const {}}) {
  for (final k in keys) {
    for (var i = 0; i < h.length; i++) {
      if (skip.contains(i)) continue;
      if (k.every(h[i].toLowerCase().contains)) return i;
    }
  }
  return -1;
}

String _c(UrRow r, int i) => (i < 0 || i >= r.cells.length) ? '' : r.cells[i].trim();
double _n(String s) => UploadedReportService.number(s) ?? 0;
DateTime? _date(String s) {
  for (final f in ['dd/MM/yyyy', 'dd-MM-yyyy', 'd/M/yyyy', 'yyyy-MM-dd']) {
    try {
      return DateFormat(f).parseStrict(s.trim());
    } catch (_) {}
  }
  return null;
}

class _Row {
  final OrderRec o;
  final UrRow? up;
  const _Row(this.o, {this.up});
}

/// App orders + uploaded rows, after the filters.
List<_Row> _rows(List<OrderRec> app, OrderFilter f, UrBody body) {
  final h = body.headers;
  final cDate = _col(h, [['order', 'date'], ['date']]);
  final cNo = _col(h, [['order', 'no'], ['no'], ['ref']]);
  final cName = _col(h, [['party'], ['name']]);
  final cDue = _col(h, [['due']], skip: {cDate});
  final cStatus = _col(h, [['status']]);
  final cType = _col(h, [['type']]);
  final cTotal = _col(h, [['total'], ['amount']]);
  final cAdv = _col(h, [['advance'], ['received'], ['paid']]);
  final cItem = _col(h, [['item']]);
  final cQty = _col(h, [['quant'], ['qty']]);
  final all = <_Row>[
    for (final o in app) _Row(o),
    for (final u in body.rows)
      _Row(
        OrderRec(
          date: _date(_c(u, cDate)) ?? u.created,
          no: _c(u, cNo),
          party: _c(u, cName),
          due: _date(_c(u, cDue)),
          status: _c(u, cStatus).isEmpty ? 'Open' : orderStatus(_c(u, cStatus)),
          type: _c(u, cType).toLowerCase().contains('purchase') ? 'Purchase Order' : 'Sale Order',
          total: _n(_c(u, cTotal)),
          advance: _n(_c(u, cAdv)),
          items: cItem < 0
              ? const []
              : [(name: _c(u, cItem), qty: cQty < 0 ? 1 : _n(_c(u, cQty)), amount: _n(_c(u, cTotal)))],
        ),
        up: u,
      ),
  ];
  final today = DateTime.now();
  final q = f.party.trim().toLowerCase();
  final out = all.where((r) {
    final o = r.o;
    if (f.type != 'All' && o.type != f.type) return false;
    if (q.isNotEmpty && !o.party.toLowerCase().contains(q)) return false;
    if (f.user != 'All Users' && o.user != f.user) return false;
    switch (f.status) {
      case 'Open Orders':
        return o.status == 'Open';
      case 'Closed Orders':
        return o.status == 'Closed';
      case 'Cancelled Orders':
        return o.status == 'Cancelled';
      case 'Overdue Orders':
        return o.status == 'Open' && o.due != null && o.due!.isBefore(DateTime(today.year, today.month, today.day));
    }
    return true;
  }).toList()
    ..sort((a, b) => (b.o.date ?? DateTime(2000)).compareTo(a.o.date ?? DateTime(2000)));
  return out;
}

List<({String name, double qty, double amount})> _items(List<_Row> rows) {
  final m = <String, ({String name, double qty, double amount})>{};
  for (final r in rows) {
    for (final i in r.o.items) {
      if (i.name.trim().isEmpty) continue;
      final k = i.name.trim().toLowerCase();
      final o = m[k];
      m[k] = (name: o?.name ?? i.name.trim(), qty: (o?.qty ?? 0) + i.qty, amount: (o?.amount ?? 0) + i.amount);
    }
  }
  return m.values.toList()..sort((a, b) => b.amount.compareTo(a.amount));
}

class OrderReportView extends StatefulWidget {
  final bool items; // false = Orders, true = Order Item
  final List<OrderRec> orders;
  final List<String> parties;
  final OrderFilter filter;
  final UrBody body;
  const OrderReportView({
    super.key,
    required this.items,
    required this.orders,
    required this.parties,
    required this.filter,
    required this.body,
  });

  static const orderHeaders = ['Date', 'Order No', 'Name', 'Due Date', 'Status', 'Type', 'Total', 'Advance', 'Balance'];
  static const itemHeaders = ['Item Name', 'Quantity', 'Amount'];

  static ({List<String> headers, List<List<String>> rows}) export(
      bool items, List<OrderRec> orders, OrderFilter f, UrBody body) {
    final rows = _rows(orders, f, body);
    if (items) {
      return (
      headers: itemHeaders,
      rows: [for (final i in _items(rows)) [i.name, _qty.format(i.qty), i.amount.toStringAsFixed(2)]],
      );
    }
    return (
    headers: orderHeaders,
    rows: [
      for (final r in rows)
        [
          r.o.date == null ? '' : _df.format(r.o.date!),
          r.o.no,
          r.o.party,
          r.o.due == null ? '' : _df.format(r.o.due!),
          r.o.status,
          r.o.type,
          r.o.total.toStringAsFixed(2),
          r.o.advance.toStringAsFixed(2),
          r.o.balance.toStringAsFixed(2),
        ]
    ],
    );
  }

  @override
  State<OrderReportView> createState() => _OrderReportViewState();
}

class _OrderReportViewState extends State<OrderReportView> {
  late final _party = TextEditingController(text: widget.filter.party);
  final _partyFocus = FocusNode();

  @override
  void dispose() {
    _party.dispose();
    _partyFocus.dispose();
    super.dispose();
  }

  Widget _drop(String value, List<String> items, ValueChanged<String> onChanged, {double width = 160, bool link = false}) =>
      Container(
        width: width,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: _kBorder),
          borderRadius: BorderRadius.circular(3),
          boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 3, offset: Offset(0, 1))],
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: items.contains(value) ? value : items.first,
            isExpanded: true,
            dropdownColor: Colors.white,
            style: TextStyle(
                fontSize: 12.5, color: link ? _kLink : _kText, fontWeight: link ? FontWeight.w600 : FontWeight.w500),
            items: [for (final i in items) DropdownMenuItem(value: i, child: Text(link ? i.toUpperCase() : i))],
            onChanged: (v) => setState(() => onChanged(v ?? items.first)),
          ),
        ),
      );

  Widget _partyField() => SizedBox(
    width: 160,
    height: 34,
    child: RawAutocomplete<String>(
      textEditingController: _party,
      focusNode: _partyFocus,
      optionsBuilder: (v) {
        final q = v.text.trim().toLowerCase();
        return q.isEmpty ? widget.parties : widget.parties.where((p) => p.toLowerCase().contains(q));
      },
      onSelected: (p) => setState(() => widget.filter.party = p),
      fieldViewBuilder: (ctx, c, focus, _) => TextField(
        controller: c,
        focusNode: focus,
        onChanged: (v) => setState(() => widget.filter.party = v),
        style: const TextStyle(fontSize: 12.5, color: _kText),
        decoration: InputDecoration(
          hintText: 'Party filter',
          hintStyle: const TextStyle(fontSize: 12, color: _kMute),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          suffixIcon: c.text.isEmpty
              ? null
              : InkWell(
            onTap: () => setState(() {
              c.clear();
              widget.filter.party = '';
            }),
            child: const Icon(Icons.close_rounded, size: 16, color: _kSub),
          ),
          suffixIconConstraints: const BoxConstraints(minWidth: 24, minHeight: 24),
          border: const OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFBDBDBD))),
          enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFBDBDBD))),
        ),
      ),
      optionsViewBuilder: (ctx, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          color: Colors.white,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 400, maxWidth: 545),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final o in options)
                  InkWell(
                    onTap: () => onSelected(o),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      child: Text(o, style: const TextStyle(fontSize: 13, color: _kText)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Color _statusColor(String s) => s == 'Closed' ? _kGreen : (s == 'Cancelled' ? _kMute : _kAmber);

  @override
  Widget build(BuildContext context) {
    final f = widget.filter;
    final rows = _rows(widget.orders, f, widget.body);
    final users = {for (final o in widget.orders) if (o.user.trim().isNotEmpty) o.user.trim()}.toList()..sort();
    const head = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF374151));
    const cell = TextStyle(fontSize: 12.5, color: _kText);

    final filters = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Wrap(spacing: 14, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        const Text('FILTERS', style: TextStyle(fontSize: 11, color: _kSub, fontWeight: FontWeight.w600)),
        _partyField(),
        _drop(f.type, _types, (v) => f.type = v, link: true),
        _drop(f.status, _statuses, (v) => f.status = v, width: 150),
        _drop(f.user, ['All Users', ...users], (v) => f.user = v, width: 150, link: true),
      ]),
    );

    if (widget.items) {
      final items = _items(rows);
      final tq = items.fold<double>(0, (a, i) => a + i.qty);
      final ta = items.fold<double>(0, (a, i) => a + i.amount);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        filters,
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          color: _kHead,
          child: const Row(children: [
            Expanded(flex: 6, child: Text('ITEM NAME', style: head)),
            Expanded(flex: 2, child: Text('QUANTITY', textAlign: TextAlign.right, style: head)),
            Expanded(flex: 3, child: Text('AMOUNT', textAlign: TextAlign.right, style: head)),
          ]),
        ),
        Expanded(
          child: items.isEmpty
              ? const Center(child: Text('No transactions to show', style: TextStyle(fontSize: 14, color: _kText)))
              : ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: items.length,
            itemBuilder: (_, i) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _kBorder))),
              child: Row(children: [
                Expanded(flex: 6, child: Text(items[i].name, style: cell.copyWith(fontWeight: FontWeight.w600))),
                Expanded(flex: 2, child: Text(_qty.format(items[i].qty), textAlign: TextAlign.right, style: cell)),
                Expanded(
                    flex: 3,
                    child: Text('₹ ${_money.format(items[i].amount)}', textAlign: TextAlign.right, style: cell)),
              ]),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder))),
          child: Row(children: [
            Text('Total Quantity: ${_qty.format(tq)}', style: const TextStyle(fontSize: 14, color: _kText)),
            const Spacer(),
            const Text('Total Amount: ', style: TextStyle(fontSize: 14, color: _kText)),
            Text('₹ ${_money.format(ta)}', style: const TextStyle(fontSize: 14, color: _kTeal, fontWeight: FontWeight.w600)),
          ]),
        ),
      ]);
    }

    final total = rows.fold<double>(0, (a, r) => a + r.o.total);
    const flex = [2, 2, 3, 2, 2, 2, 2, 2, 2];
    Widget hc(String t, int i, {bool right = false}) => Expanded(
      flex: flex[i],
      child: Text(t, textAlign: right ? TextAlign.right : TextAlign.left, style: head),
    );
    Widget dc(Widget w, int i, {bool right = false}) => Expanded(
      flex: flex[i],
      child: Align(alignment: right ? Alignment.centerRight : Alignment.centerLeft, child: w),
    );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      filters,
      Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
        color: _kHead,
        child: Row(children: [
          hc('DATE', 0),
          hc('ORDER NO.', 1),
          hc('NAME', 2),
          hc('DUE DATE', 3),
          hc('STATUS', 4),
          hc('TYPE', 5),
          hc('TOTAL', 6, right: true),
          hc('ADVANCE', 7, right: true),
          hc('BALANCE', 8, right: true),
          const SizedBox(width: 40),
        ]),
      ),
      Expanded(
        child: rows.isEmpty
            ? const Center(child: Text('No transactions to show', style: TextStyle(fontSize: 14, color: _kText)))
            : ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: rows.length,
          itemBuilder: (_, i) {
            final r = rows[i];
            final o = r.o;
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _kBorder))),
              child: Row(children: [
                dc(Text(o.date == null ? '--' : _df.format(o.date!), style: cell), 0),
                dc(Text(o.no.isEmpty ? '--' : o.no, style: cell), 1),
                dc(
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                        child: Text(o.party.isEmpty ? '--' : o.party,
                            overflow: TextOverflow.ellipsis, style: cell.copyWith(fontWeight: FontWeight.w600))),
                    if (r.up != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration:
                        BoxDecoration(color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(4)),
                        child: const Text('Uploaded',
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: _kOrange)),
                      ),
                    ],
                  ]),
                  2,
                ),
                dc(Text(o.due == null ? '--' : _df.format(o.due!), style: cell), 3),
                dc(Text(o.status, style: cell.copyWith(color: _statusColor(o.status), fontWeight: FontWeight.w700)), 4),
                dc(Text(o.type, style: cell), 5),
                dc(Text('₹ ${_money.format(o.total)}', style: cell.copyWith(fontWeight: FontWeight.w600)), 6, right: true),
                dc(Text('₹ ${_money.format(o.advance)}', style: cell), 7, right: true),
                dc(Text('₹ ${_money.format(o.balance)}', style: cell.copyWith(color: o.balance > 0 ? _kRed : _kText)), 8,
                    right: true),
                SizedBox(
                  width: 40,
                  height: 36,
                  child: r.up == null
                      ? null
                      : PopupMenuButton<String>(
                    tooltip: 'Edit / Delete',
                    color: Colors.white,
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.more_vert_rounded, size: 18, color: _kSub),
                    onSelected: (v) => v == 'edit' ? widget.body.edit(r.up!) : widget.body.delete(r.up!),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: _kRed))),
                    ],
                  ),
                ),
              ]),
            );
          },
        ),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder))),
        child: Row(children: [
          Text('${rows.length} orders', style: const TextStyle(fontSize: 13, color: _kSub)),
          const Spacer(),
          const Text('Total Amount: ', style: TextStyle(fontSize: 14.5, color: _kText)),
          Text('₹ ${_money.format(total)}', style: const TextStyle(fontSize: 14.5, color: _kTeal, fontWeight: FontWeight.w600)),
        ]),
      ),
    ]);
  }
}