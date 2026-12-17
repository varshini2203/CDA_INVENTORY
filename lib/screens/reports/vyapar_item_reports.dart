// lib/screens/reports/vyapar_item_reports.dart
//
// Vyapar-style bodies for two report pages (used inside UploadedReportPanel,
// so the Add · Upload · Files · Excel · PDF · ⋮ toolbar stays on top):
//
//  • Item Wise Discount
//      ITEM NAME [....]  [All Categories ▾]  [Party Filter]
//      # | ITEM NAME | TOTAL QTY SOLD | TOTAL SALE AMOUNT | TOTAL DISC. AMOUNT | AVG. DISC. (%) | Details
//      Summary: Total Sale Amount / Total Discount amount
//
//  • Item Serial Report ("SERIAL NUMBER REPORT")
//      Item name [....]   ☐ Show only serial numbers in stock
//      grey bar per item → tap → Serial No | Status | Date | Ref No | Party
//
// App rows (from sales / purchases / inventory) and uploaded rows are shown
// together; uploaded rows carry an "Uploaded" tag with Edit / Delete.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/screens/reports/uploaded_report_panel.dart' show UrBody;
import 'package:cda_inventory/services/uploaded_report_service.dart';

const _kText = Color(0xFF111827);
const _kSub = Color(0xFF4B5563);
const _kMute = Color(0xFF9CA3AF);
const _kBorder = Color(0xFFE3E7EE);
const _kHead = Color(0xFFF7F8FA);
const _kBlue = Color(0xFF2F6FE4);
const _kRed = Color(0xFFE5483D);
const _kGreen = Color(0xFF1E9E48);
const _kOrange = Color(0xFFE67E22);

final _money = NumberFormat('#,##,##0.00', 'en_IN');
final _qtyFmt = NumberFormat('#,##,##0.##', 'en_IN');
final _dfmt = DateFormat('dd/MM/yyyy');

/// Index of the first header containing every word of any of [keys].
int _col(List<String> headers, List<List<String>> keys, {Set<int> skip = const {}}) {
  for (final k in keys) {
    for (var i = 0; i < headers.length; i++) {
      if (skip.contains(i)) continue;
      final h = headers[i].toLowerCase();
      if (k.every(h.contains)) return i;
    }
  }
  return -1;
}

String _cell(UrRow r, int i) => (i < 0 || i >= r.cells.length) ? '' : r.cells[i].trim();
double _num(String s) => UploadedReportService.number(s) ?? 0;

Widget _uploadedTag() => Container(
  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
  decoration: BoxDecoration(color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(4)),
  child: const Text('Uploaded', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: _kOrange)),
);

Widget _rowMenu(UrBody body, UrRow r) => PopupMenuButton<String>(
  tooltip: 'Edit / Delete',
  color: Colors.white,
  padding: EdgeInsets.zero,
  icon: const Icon(Icons.more_vert_rounded, size: 18, color: _kSub),
  onSelected: (v) => v == 'edit' ? body.edit(r) : body.delete(r),
  itemBuilder: (_) => const [
    PopupMenuItem(
      value: 'edit',
      child: Row(children: [
        Icon(Icons.edit_outlined, size: 18, color: _kText),
        SizedBox(width: 10),
        Text('Edit', style: TextStyle(color: _kText, fontWeight: FontWeight.w600)),
      ]),
    ),
    PopupMenuItem(
      value: 'delete',
      child: Row(children: [
        Icon(Icons.delete_outline_rounded, size: 18, color: _kRed),
        SizedBox(width: 10),
        Text('Delete', style: TextStyle(color: _kRed, fontWeight: FontWeight.w600)),
      ]),
    ),
  ],
);

Widget _smallField(TextEditingController c, String hint, double width, VoidCallback onChanged) => SizedBox(
  width: width,
  height: 34,
  child: TextField(
    controller: c,
    onChanged: (_) => onChanged(),
    style: const TextStyle(fontSize: 13, color: _kText),
    decoration: InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 12, color: _kMute),
      isDense: true,
      filled: true,
      fillColor: const Color(0xFFF3F4F6),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: Color(0xFFBDBDBD))),
      enabledBorder:
      OutlineInputBorder(borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: Color(0xFFBDBDBD))),
    ),
  ),
);

// ═══════════════════════════════════════════════════════════════════════════
// ITEM WISE DISCOUNT
// ═══════════════════════════════════════════════════════════════════════════

class DiscLine {
  final DateTime? date;
  final String ref;
  final String party;
  final String item;
  final String category;
  final double qty;
  final double gross;
  final double discount;
  const DiscLine({
    required this.date,
    required this.ref,
    required this.party,
    required this.item,
    required this.category,
    required this.qty,
    required this.gross,
    required this.discount,
  });
}

/// Filters live outside the widget so the Excel / PDF export uses them too.
class DiscFilter {
  String item = '';
  String category = 'All Categories';
  String party = '';
}

class _DiscRow {
  final String name;
  double qty = 0, gross = 0, disc = 0;
  double? avgOverride;
  final List<DiscLine> lines = [];
  final UrRow? uploaded;
  _DiscRow(this.name, {this.uploaded});
  double get avg => avgOverride ?? (gross == 0 ? 0 : disc / gross * 100);
}

List<_DiscRow> _discRows(List<DiscLine> lines, DiscFilter f, UrBody body, String Function(String item)? categoryOf) {
  final qItem = f.item.trim().toLowerCase();
  final qParty = f.party.trim().toLowerCase();
  final byItem = <String, _DiscRow>{};
  for (final l in lines) {
    if (l.discount <= 0) continue;
    if (qItem.isNotEmpty && !l.item.toLowerCase().contains(qItem)) continue;
    if (qParty.isNotEmpty && !l.party.toLowerCase().contains(qParty)) continue;
    if (f.category != 'All Categories' && l.category != f.category) continue;
    final r = byItem.putIfAbsent(l.item.toLowerCase(), () => _DiscRow(l.item));
    r.qty += l.qty;
    r.gross += l.gross;
    r.disc += l.discount;
    r.lines.add(l);
  }
  final out = byItem.values.toList()..sort((a, b) => b.disc.compareTo(a.disc));

  // Uploaded rows (Vyapar "Item Wise Discount" export or rows added by hand)
  final h = body.headers;
  final cItem = _col(h, [['item'], ['name']]);
  final cQty = _col(h, [['qty'], ['quantity']]);
  final cSale = _col(h, [['sale', 'amount'], ['sale']]);
  final cDisc = _col(h, [['disc', 'amount'], ['discount']], skip: {cSale});
  final cAvg = _col(h, [['avg'], ['%']]);
  final cParty = _col(h, [['party']]);
  final cCat = _col(h, [['categor']]);
  for (final u in body.rows) {
    final name = _cell(u, cItem < 0 ? 0 : cItem);
    if (name.isEmpty) continue;
    if (qItem.isNotEmpty && !name.toLowerCase().contains(qItem)) continue;
    if (qParty.isNotEmpty && (cParty < 0 || !_cell(u, cParty).toLowerCase().contains(qParty))) continue;
    final cat = cCat >= 0 && _cell(u, cCat).isNotEmpty ? _cell(u, cCat) : (categoryOf?.call(name) ?? '');
    if (f.category != 'All Categories' && cat != f.category) continue;
    final r = _DiscRow(name, uploaded: u)
      ..qty = _num(_cell(u, cQty))
      ..gross = _num(_cell(u, cSale))
      ..disc = _num(_cell(u, cDisc));
    final a = _cell(u, cAvg);
    if (a.isNotEmpty) r.avgOverride = _num(a.replaceAll('%', ''));
    out.add(r);
  }
  return out;
}

class ItemDiscountView extends StatefulWidget {
  final List<DiscLine> lines;
  final List<String> categories;
  final DiscFilter filter;
  final UrBody body;

  /// Category of an item by name (from New Products) for uploaded rows.
  final String Function(String item)? categoryOf;
  const ItemDiscountView({
    super.key,
    required this.lines,
    required this.categories,
    required this.filter,
    required this.body,
    this.categoryOf,
  });

  static const headers = ['Item Name', 'Total Qty Sold', 'Total Sale Amount', 'Total Disc. Amount', 'Avg. Disc. (%)'];

  /// Rows for the Excel / PDF buttons (same filters as the screen).
  static ({List<String> headers, List<List<String>> rows}) export(List<DiscLine> lines, DiscFilter f, UrBody body,
      [String Function(String item)? categoryOf]) {
    final rows = _discRows(lines, f, body, categoryOf);
    return (
    headers: ['#', ...headers],
    rows: [
      for (var i = 0; i < rows.length; i++)
        [
          '${i + 1}',
          rows[i].name,
          _qtyFmt.format(rows[i].qty),
          rows[i].gross.toStringAsFixed(2),
          rows[i].disc.toStringAsFixed(2),
          rows[i].avg.toStringAsFixed(2),
        ]
    ],
    );
  }

  @override
  State<ItemDiscountView> createState() => _ItemDiscountViewState();
}

class _ItemDiscountViewState extends State<ItemDiscountView> {
  late final _item = TextEditingController(text: widget.filter.item);
  late final _party = TextEditingController(text: widget.filter.party);
  final Set<String> _open = {};

  @override
  void dispose() {
    _item.dispose();
    _party.dispose();
    super.dispose();
  }

  void _apply() => setState(() {
    widget.filter.item = _item.text;
    widget.filter.party = _party.text;
  });

  @override
  Widget build(BuildContext context) {
    final rows = _discRows(widget.lines, widget.filter, widget.body, widget.categoryOf);
    final totalSale = rows.fold<double>(0, (a, r) => a + r.gross);
    final totalDisc = rows.fold<double>(0, (a, r) => a + r.disc);
    final cats = ['All Categories', ...widget.categories];
    if (!cats.contains(widget.filter.category)) widget.filter.category = 'All Categories';

    const head = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF374151));
    const cell = TextStyle(fontSize: 13, color: _kText);
    const flex = [1, 5, 3, 3, 3, 3, 2];
    Widget c(Widget child, int i, {Alignment a = Alignment.centerLeft}) => Expanded(
      flex: flex[i],
      child: Container(
        alignment: a,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(border: i == 0 ? null : const Border(left: BorderSide(color: _kBorder))),
        child: child,
      ),
    );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: Text('Item Wise Discount', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: _kText)),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Wrap(spacing: 22, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Text('ITEM NAME', style: TextStyle(fontSize: 11, color: _kSub, fontWeight: FontWeight.w600)),
            const SizedBox(width: 8),
            _smallField(_item, '', 160, _apply),
          ]),
          Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F4F6),
              border: Border.all(color: const Color(0xFFBDBDBD)),
              borderRadius: BorderRadius.circular(3),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: widget.filter.category,
                dropdownColor: Colors.white,
                style: const TextStyle(fontSize: 12.5, color: _kText),
                items: [for (final c in cats) DropdownMenuItem(value: c, child: Text(c))],
                onChanged: (v) => setState(() => widget.filter.category = v ?? 'All Categories'),
              ),
            ),
          ),
          _smallField(_party, 'Party Filter', 160, _apply),
        ]),
      ),
      Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        decoration: const BoxDecoration(color: _kHead, border: Border(bottom: BorderSide(color: _kBorder))),
        child: Row(children: [
          c(const Text('#', style: head), 0),
          c(const Text('ITEM NAME', style: head), 1),
          c(const Text('TOTAL QTY SOLD', style: head), 2, a: Alignment.centerRight),
          c(const Text('TOTAL SALE AMOUNT', style: head), 3, a: Alignment.centerRight),
          c(const Text('TOTAL DISC. AMOUNT', style: head), 4, a: Alignment.centerRight),
          c(const Text('AVG. DISC. (%)', style: head), 5, a: Alignment.centerRight),
          c(const Text('Details', style: head), 6),
        ]),
      ),
      Expanded(
        child: rows.isEmpty
            ? const Center(child: Text('No Items', style: TextStyle(fontSize: 14, color: _kText)))
            : ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: rows.length,
          itemBuilder: (_, i) {
            final r = rows[i];
            final key = r.uploaded?.id ?? 'app:${r.name}';
            final open = _open.contains(key);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _kBorder))),
                child: Row(children: [
                  c(Text('${i + 1}', style: cell), 0),
                  c(
                    Row(children: [
                      Flexible(child: Text(r.name, style: cell.copyWith(fontWeight: FontWeight.w600))),
                      if (r.uploaded != null) ...[const SizedBox(width: 6), _uploadedTag()],
                    ]),
                    1,
                  ),
                  c(Text(_qtyFmt.format(r.qty), style: cell), 2, a: Alignment.centerRight),
                  c(Text('₹${_money.format(r.gross)}', style: cell), 3, a: Alignment.centerRight),
                  c(Text('₹${_money.format(r.disc)}', style: cell.copyWith(color: _kRed)), 4, a: Alignment.centerRight),
                  c(Text('${r.avg.toStringAsFixed(2)}%', style: cell), 5, a: Alignment.centerRight),
                  c(
                    r.uploaded != null
                        ? _rowMenu(widget.body, r.uploaded!)
                        : InkWell(
                      onTap: () => setState(() => open ? _open.remove(key) : _open.add(key)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(open ? 'Hide' : 'View',
                            style: const TextStyle(fontSize: 12.5, color: _kBlue, fontWeight: FontWeight.w600)),
                        Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: _kBlue),
                      ]),
                    ),
                    6,
                  ),
                ]),
              ),
              if (open)
                Container(
                  color: const Color(0xFFFAFBFD),
                  padding: const EdgeInsets.fromLTRB(40, 6, 10, 8),
                  child: Column(children: [
                    for (final l in r.lines)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(children: [
                          SizedBox(
                              width: 90,
                              child: Text(l.date == null ? '--' : _dfmt.format(l.date!),
                                  style: const TextStyle(fontSize: 12, color: _kSub))),
                          SizedBox(width: 90, child: Text(l.ref, style: const TextStyle(fontSize: 12, color: _kText))),
                          Expanded(child: Text(l.party, style: const TextStyle(fontSize: 12, color: _kText))),
                          SizedBox(
                              width: 70,
                              child: Text('Qty ${_qtyFmt.format(l.qty)}',
                                  textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: _kSub))),
                          SizedBox(
                              width: 120,
                              child: Text('₹${_money.format(l.gross)}',
                                  textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: _kText))),
                          SizedBox(
                              width: 120,
                              child: Text('Disc ₹${_money.format(l.discount)}',
                                  textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: _kRed))),
                        ]),
                      ),
                  ]),
                ),
            ]);
          },
        ),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Summary', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: _kText)),
          const SizedBox(height: 6),
          Text('Total Sale Amount: ${rows.isEmpty ? '-----' : '₹${_money.format(totalSale)}'}',
              style: const TextStyle(fontSize: 13.5, color: _kText)),
          const SizedBox(height: 4),
          Text('Total Discount amount: ${rows.isEmpty ? '-----' : '₹${_money.format(totalDisc)}'}',
              style: const TextStyle(fontSize: 13.5, color: _kText)),
        ]),
      ),
    ]);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ITEM SERIAL REPORT
// ═══════════════════════════════════════════════════════════════════════════

class SerialLine {
  final String item;
  final String serial;
  final String status; // In Stock / Sold / Not in stock
  final double? qty;
  final DateTime? date;
  final String ref;
  final String party;
  final UrRow? uploaded;
  const SerialLine({
    required this.item,
    required this.serial,
    required this.status,
    this.qty,
    this.date,
    this.ref = '',
    this.party = '',
    this.uploaded,
  });
  bool get inStock {
    final s = status.toLowerCase();
    return !(s.contains('sold') || s.contains('not') || s.contains('out'));
  }

  /// Quantity shown like Vyapar: uploaded value, else 1 in stock / 0 sold.
  double get quantity => qty ?? (inStock ? 1 : 0);
}

class SerialFilter {
  String item = '';
  bool inStockOnly = false;
  DateTime? from;
  DateTime? to;
}

List<SerialLine> _serialLines(List<SerialLine> app, SerialFilter f, UrBody body) {
  final h = body.headers;
  final cItem = _col(h, [['item'], ['product']]);
  final cSerial = _col(h, [['serial'], ['imei']]);
  final cStatus = _col(h, [['status'], ['stock']]);
  final cQty = _col(h, [['quantity'], ['qty']]);
  final cDate = _col(h, [['date']]);
  final cRef = _col(h, [['ref'], ['invoice'], ['bill']]);
  final cParty = _col(h, [['party'], ['customer'], ['supplier']]);
  final all = <SerialLine>[
    ...app,
    for (final u in body.rows)
      if (_cell(u, cItem < 0 ? 0 : cItem).isNotEmpty)
        SerialLine(
          item: _cell(u, cItem < 0 ? 0 : cItem),
          serial: _cell(u, cSerial < 0 ? 1 : cSerial),
          qty: _cell(u, cQty).isEmpty ? null : _num(_cell(u, cQty)),
          status: _cell(u, cStatus).isNotEmpty
              ? _cell(u, cStatus)
              : (_cell(u, cQty).isNotEmpty && _num(_cell(u, cQty)) <= 0 ? 'Not in stock' : 'In Stock'),
          date: _parseDate(_cell(u, cDate)) ?? u.created,
          ref: _cell(u, cRef),
          party: _cell(u, cParty),
          uploaded: u,
        ),
  ];
  final q = f.item.trim().toLowerCase();
  bool inDates(SerialLine s) {
    if (s.date == null || f.from == null || f.to == null) return true; // no date (e.g. Inventory) → always shown
    final x = DateTime(s.date!.year, s.date!.month, s.date!.day);
    return !x.isBefore(f.from!) && !x.isAfter(f.to!);
  }

  return all
      .where((s) =>
  (q.isEmpty || s.item.toLowerCase().contains(q) || s.serial.toLowerCase().contains(q)) &&
      (!f.inStockOnly || s.inStock) &&
      inDates(s))
      .toList();
}

DateTime? _parseDate(String s) {
  final t = s.trim();
  if (t.isEmpty) return null;
  for (final f in ['dd/MM/yyyy', 'dd-MM-yyyy', 'd/M/yyyy', 'yyyy-MM-dd']) {
    try {
      return DateFormat(f).parseStrict(t);
    } catch (_) {}
  }
  return DateTime.tryParse(t);
}

class ItemSerialView extends StatefulWidget {
  final List<SerialLine> app;
  final SerialFilter filter;
  final UrBody body;
  const ItemSerialView({super.key, required this.app, required this.filter, required this.body});

  static const headers = ['Item Name', 'Serial No', 'Quantity', 'Status', 'Date', 'Ref No', 'Party'];

  static ({List<String> headers, List<List<String>> rows}) export(List<SerialLine> app, SerialFilter f, UrBody body) {
    final list = _serialLines(app, f, body)
      ..sort((a, b) {
        final c = a.item.toLowerCase().compareTo(b.item.toLowerCase());
        return c != 0 ? c : a.serial.compareTo(b.serial);
      });
    return (
    headers: headers,
    rows: [
      for (final s in list)
        [s.item, s.serial, _qtyFmt.format(s.quantity), s.status, s.date == null ? '' : _dfmt.format(s.date!), s.ref, s.party]
    ],
    );
  }

  @override
  State<ItemSerialView> createState() => _ItemSerialViewState();
}

class _ItemSerialViewState extends State<ItemSerialView> {
  late final _item = TextEditingController(text: widget.filter.item);
  final Set<String> _open = {};

  @override
  void dispose() {
    _item.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = _serialLines(widget.app, widget.filter, widget.body);
    final groups = <String, List<SerialLine>>{};
    final names = <String, String>{};
    for (final s in list) {
      final k = s.item.toLowerCase();
      names.putIfAbsent(k, () => s.item);
      groups.putIfAbsent(k, () => []).add(s);
    }
    final keys = groups.keys.toList()..sort();

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 6, 16, 12),
        child: Text('SERIAL NUMBER REPORT', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _kText)),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 16, 6),
        child: Row(children: [
          const Text('Item name', style: TextStyle(fontSize: 12, color: _kSub)),
          const SizedBox(width: 10),
          _smallField(_item, 'Item or serial no', 180, () => setState(() => widget.filter.item = _item.text)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Row(children: [
          Checkbox(
            value: widget.filter.inStockOnly,
            activeColor: _kBlue,
            visualDensity: VisualDensity.compact,
            onChanged: (v) => setState(() => widget.filter.inStockOnly = v ?? false),
          ),
          const Text('Show only serial numbers in stock', style: TextStyle(fontSize: 12.5, color: _kText)),
          const Spacer(),
          Text('${keys.length} items  •  ${list.length} serial numbers', style: const TextStyle(fontSize: 12, color: _kSub)),
        ]),
      ),
      Expanded(
        child: keys.isEmpty
            ? const Center(
          child: Text('No serial numbers.\nAdd serial numbers on Sales / Purchases, or use Upload ▾ / + Add.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, color: _kSub, height: 1.5)),
        )
            : ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: keys.length,
          itemBuilder: (_, i) {
            final k = keys[i];
            final items = groups[k]!..sort((a, b) => a.serial.compareTo(b.serial));
            final open = _open.contains(k);
            final inStock = items.where((s) => s.inStock).length;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              InkWell(
                onTap: () => setState(() => open ? _open.remove(k) : _open.add(k)),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  color: const Color(0xFFDEDEDE),
                  child: Row(children: [
                    Expanded(
                      child: Text(names[k]!.toUpperCase(),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF616161))),
                    ),
                    Text(
                        '${items.length} serial${items.length == 1 ? '' : 's'}  ($inStock in stock)   '
                            'Quantity ${_qtyFmt.format(items.fold<double>(0, (a, s) => a + s.quantity))}',
                        style: const TextStyle(fontSize: 11.5, color: Color(0xFF616161))),
                    Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: const Color(0xFF616161)),
                  ]),
                ),
              ),
              if (open)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(border: Border.all(color: _kBorder)),
                  child: Column(children: [
                    Container(
                      color: _kHead,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: const Row(children: [
                        Expanded(flex: 3, child: Text('SERIAL NO', style: _hs)),
                        Expanded(flex: 2, child: Text('QUANTITY', style: _hs)),
                        Expanded(flex: 2, child: Text('STATUS', style: _hs)),
                        Expanded(flex: 2, child: Text('DATE', style: _hs)),
                        Expanded(flex: 2, child: Text('REF NO', style: _hs)),
                        Expanded(flex: 3, child: Text('PARTY', style: _hs)),
                        SizedBox(width: 40),
                      ]),
                    ),
                    for (final s in items)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder))),
                        child: Row(children: [
                          Expanded(
                            flex: 3,
                            child: Row(children: [
                              Flexible(
                                child: Text(s.serial,
                                    style: const TextStyle(fontSize: 13, color: _kText, fontWeight: FontWeight.w600)),
                              ),
                              if (s.uploaded != null) ...[const SizedBox(width: 6), _uploadedTag()],
                            ]),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(_qtyFmt.format(s.quantity),
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: s.quantity > 0 ? _kText : _kRed)),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(s.status,
                                style: TextStyle(
                                    fontSize: 12.5, fontWeight: FontWeight.w700, color: s.inStock ? _kGreen : _kRed)),
                          ),
                          Expanded(
                              flex: 2,
                              child: Text(s.date == null ? '--' : _dfmt.format(s.date!),
                                  style: const TextStyle(fontSize: 12.5, color: _kText))),
                          Expanded(
                              flex: 2,
                              child: Text(s.ref.isEmpty ? '--' : s.ref, style: const TextStyle(fontSize: 12.5, color: _kText))),
                          Expanded(
                              flex: 3,
                              child:
                              Text(s.party.isEmpty ? '--' : s.party, style: const TextStyle(fontSize: 12.5, color: _kText))),
                          SizedBox(
                            width: 40,
                            height: 34,
                            child: s.uploaded == null ? null : _rowMenu(widget.body, s.uploaded!),
                          ),
                        ]),
                      ),
                  ]),
                ),
            ]);
          },
        ),
      ),
    ]);
  }
}

const _hs = TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF374151));