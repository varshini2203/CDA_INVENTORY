// lib/screens/reports/expense_report_views.dart
//
// Vyapar-style bodies for the three Expense reports (inside
// UploadedReportPanel, so Add · Upload · Files · Excel · PDF · ⋮ stay on top):
//
//  • Expense            – empty: "Add your 1st Expense" + [Add Expenses]
//                         else:  EXPENSE  [+ Add Expense]
//                                Date | Exp No. | Category | Paid To | Payment Type | Amount | ⋮
//  • Expense Category   – EXPENSE [+ Add Expense]
//                         Expense Category | Category Type | Amount      Total Expense: ₹
//  • Expense Item       – [search]                         [+ Add Expense]
//                         EXPENSE ITEM | UNIT PRICE | QUANTITY | AMOUNT (sortable)
//                         Total Quantity: n                 Total Amount: ₹
//
// App expenses and uploaded rows are shown together (uploaded rows have an
// "Uploaded" tag); ⋮ on a row = Edit / Delete.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/models/expense.dart';
import 'package:cda_inventory/screens/reports/uploaded_report_panel.dart' show UrBody;
import 'package:cda_inventory/services/expense_service.dart';
import 'package:cda_inventory/services/uploaded_report_service.dart';

const _kText = Color(0xFF111827);
const _kSub = Color(0xFF4B5563);
const _kMute = Color(0xFF9CA3AF);
const _kBorder = Color(0xFFE3E7EE);
const _kHead = Color(0xFFF7F8FA);
const _kBlue = Color(0xFF2F6FE4);
const _kRed = Color(0xFFE94D5F);
const _kOrange = Color(0xFFE67E22);

final _money = NumberFormat('#,##,##0.00', 'en_IN');
final _qty = NumberFormat('#,##,##0.##', 'en_IN');
final _df = DateFormat('dd/MM/yyyy');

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
  final t = s.trim();
  if (t.isEmpty) return null;
  for (final f in ['dd/MM/yyyy', 'dd-MM-yyyy', 'd/M/yyyy', 'yyyy-MM-dd']) {
    try {
      return DateFormat(f).parseStrict(t);
    } catch (_) {}
  }
  return DateTime.tryParse(t);
}

DateTime? expenseDate(Expense e) => _date(e.expenseDate) ?? e.createdAt;

/// Shared filters (kept outside the widgets so Excel / PDF use them too).
class ExpFilter {
  String search = '';
  String user = 'All Users';
  int sortCol = -1;
  bool asc = true;
}

/// Callbacks from the page.
class ExpActions {
  final VoidCallback add;
  final void Function(Expense e) edit;
  final void Function(Expense e) delete;
  const ExpActions({required this.add, required this.edit, required this.delete});
}

Widget _tag() => Container(
  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
  decoration: BoxDecoration(color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(4)),
  child: const Text('Uploaded', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: _kOrange)),
);

Widget _menu(VoidCallback onEdit, VoidCallback onDelete) => PopupMenuButton<String>(
  tooltip: 'Edit / Delete',
  color: Colors.white,
  padding: EdgeInsets.zero,
  icon: const Icon(Icons.more_vert_rounded, size: 18, color: _kSub),
  onSelected: (v) => v == 'edit' ? onEdit() : onDelete(),
  itemBuilder: (_) => const [
    PopupMenuItem(
      value: 'edit',
      child: Row(children: [
        Icon(Icons.edit_outlined, size: 18, color: _kText),
        SizedBox(width: 10),
        Text('View / Edit', style: TextStyle(color: _kText, fontWeight: FontWeight.w600)),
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

Widget _addButton(VoidCallback onTap, {String label = 'Add Expense'}) => ElevatedButton.icon(
  onPressed: onTap,
  style: ElevatedButton.styleFrom(
    backgroundColor: const Color(0xFFED1C40),
    foregroundColor: Colors.white,
    elevation: 0,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
  ),
  icon: const Icon(Icons.add_circle_rounded, size: 18),
  label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
);

Widget _users(List<String> users, ExpFilter f, VoidCallback changed) => Container(
  height: 34,
  padding: const EdgeInsets.symmetric(horizontal: 10),
  decoration: BoxDecoration(border: Border.all(color: _kBorder), borderRadius: BorderRadius.circular(4)),
  child: DropdownButtonHideUnderline(
    child: DropdownButton<String>(
      value: users.contains(f.user) ? f.user : 'All Users',
      dropdownColor: Colors.white,
      style: const TextStyle(fontSize: 12.5, color: Color(0xFF1E88E5), fontWeight: FontWeight.w600),
      items: [for (final u in ['All Users', ...users]) DropdownMenuItem(value: u, child: Text(u.toUpperCase()))],
      onChanged: (v) {
        f.user = v ?? 'All Users';
        changed();
      },
    ),
  ),
);

List<String> _userList(List<Expense> list) {
  final s = <String>{for (final e in list) if (e.createdBy.trim().isNotEmpty) e.createdBy.trim()};
  return s.toList()..sort();
}

List<Expense> _byUser(List<Expense> list, ExpFilter f) =>
    f.user == 'All Users' ? list : list.where((e) => e.createdBy.trim() == f.user).toList();

Widget _empty(String text) =>
    Center(child: Text(text, style: const TextStyle(fontSize: 14, color: _kText)));

// ═══════════════════════════════════════════════════════════════════════════
// 1. EXPENSE (list)
// ═══════════════════════════════════════════════════════════════════════════

class _ExpRow {
  final DateTime? date;
  final String no, category, paidTo, payment;
  final double amount;
  final Expense? app;
  final UrRow? up;
  const _ExpRow(this.date, this.no, this.category, this.paidTo, this.payment, this.amount, {this.app, this.up});
}

List<_ExpRow> _expRows(List<Expense> list, ExpFilter f, UrBody body) {
  final h = body.headers;
  final cDate = _col(h, [['date']]);
  final cNo = _col(h, [['no'], ['ref'], ['number']]);
  final cCat = _col(h, [['categor']]);
  final cParty = _col(h, [['party'], ['paid', 'to'], ['name']], skip: {cCat});
  final cPay = _col(h, [['payment']]);
  final cAmt = _col(h, [['total'], ['amount']]);
  final rows = <_ExpRow>[
    for (final e in _byUser(list, f))
      _ExpRow(expenseDate(e), e.expenseNo, e.category, e.paidTo, e.paymentType, e.amount, app: e),
    for (final u in body.rows)
      if (_c(u, cCat).isNotEmpty || _n(_c(u, cAmt)) != 0)
        _ExpRow(_date(_c(u, cDate)) ?? u.created, _c(u, cNo), _c(u, cCat), _c(u, cParty), _c(u, cPay), _n(_c(u, cAmt)),
            up: u),
  ];
  final q = f.search.trim().toLowerCase();
  final out = q.isEmpty
      ? rows
      : rows.where((r) => '${r.no} ${r.category} ${r.paidTo} ${r.payment}'.toLowerCase().contains(q)).toList();
  out.sort((a, b) => (b.date ?? DateTime(2000)).compareTo(a.date ?? DateTime(2000)));
  return out;
}

class ExpenseListView extends StatefulWidget {
  final List<Expense> expenses;
  final ExpFilter filter;
  final UrBody body;
  final ExpActions actions;
  const ExpenseListView(
      {super.key, required this.expenses, required this.filter, required this.body, required this.actions});

  static const headers = ['Date', 'Expense No', 'Category', 'Paid To', 'Payment Type', 'Amount'];

  static ({List<String> headers, List<List<String>> rows}) export(List<Expense> list, ExpFilter f, UrBody body) {
    final rows = _expRows(list, f, body);
    return (
    headers: headers,
    rows: [
      for (final r in rows)
        [r.date == null ? '' : _df.format(r.date!), r.no, r.category, r.paidTo, r.payment, r.amount.toStringAsFixed(2)]
    ],
    );
  }

  @override
  State<ExpenseListView> createState() => _ExpenseListViewState();
}

class _ExpenseListViewState extends State<ExpenseListView> {
  late final _search = TextEditingController(text: widget.filter.search);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _expRows(widget.expenses, widget.filter, widget.body);
    final total = rows.fold<double>(0, (a, r) => a + r.amount);

    // Vyapar first-time screen
    if (widget.expenses.isEmpty && widget.body.rows.isEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 150,
            height: 150,
            decoration: const BoxDecoration(color: Color(0xFFF1F5F9), shape: BoxShape.circle),
            child: const Stack(alignment: Alignment.center, children: [
              Icon(Icons.account_balance_wallet_outlined, size: 70, color: Color(0xFF94A3B8)),
              Positioned(
                right: 26,
                top: 22,
                child: CircleAvatar(
                  radius: 18,
                  backgroundColor: Colors.white,
                  child: Text('₹', style: TextStyle(fontSize: 18, color: Color(0xFF94A3B8), fontWeight: FontWeight.w700)),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 26),
          const Text('Add your 1st Expense', style: TextStyle(fontSize: 17, color: Color(0xFF334155))),
          const SizedBox(height: 14),
          const Text('Record your business expenses & know your real profits.',
              style: TextStyle(fontSize: 14, color: _kMute)),
          const SizedBox(height: 40),
          SizedBox(
            width: 330,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: widget.actions.add,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFED1C40),
                foregroundColor: Colors.white,
                elevation: 2,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
              ),
              icon: const Icon(Icons.add_circle_rounded, size: 20),
              label: const Text('Add Expenses', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            ),
          ),
        ]),
      );
    }

    const head = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF374151));
    const cell = TextStyle(fontSize: 13, color: _kText);
    const flex = [2, 2, 3, 3, 2, 2];
    Widget c(Widget w, int i, {bool right = false}) => Expanded(
      flex: flex[i],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        child: Align(alignment: right ? Alignment.centerRight : Alignment.centerLeft, child: w),
      ),
    );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: Row(children: [
          const Text('EXPENSE', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _kText)),
          const SizedBox(width: 18),
          SizedBox(
            width: 230,
            height: 36,
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => widget.filter.search = v),
              style: const TextStyle(fontSize: 13, color: _kText),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: _kSub),
                hintText: 'Search',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: _kBorder)),
                enabledBorder:
                OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: _kBorder)),
              ),
            ),
          ),
          const SizedBox(width: 12),
          _users(_userList(widget.expenses), widget.filter, () => setState(() {})),
          const Spacer(),
          _addButton(widget.actions.add),
        ]),
      ),
      Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        color: _kHead,
        child: Row(children: [
          c(const Text('DATE', style: head), 0),
          c(const Text('EXP NO.', style: head), 1),
          c(const Text('CATEGORY', style: head), 2),
          c(const Text('PAID TO', style: head), 3),
          c(const Text('PAYMENT TYPE', style: head), 4),
          c(const Text('AMOUNT', style: head), 5, right: true),
          const SizedBox(width: 44),
        ]),
      ),
      Expanded(
        child: rows.isEmpty
            ? _empty('No transactions to show')
            : ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: rows.length,
          itemBuilder: (_, i) {
            final r = rows[i];
            return Container(
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _kBorder))),
              child: Row(children: [
                c(Text(r.date == null ? '--' : _df.format(r.date!), style: cell), 0),
                c(Text(r.no.isEmpty ? '--' : r.no, style: cell), 1),
                c(
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(r.category, style: cell.copyWith(fontWeight: FontWeight.w600))),
                    if (r.up != null) ...[const SizedBox(width: 6), _tag()],
                  ]),
                  2,
                ),
                c(Text(r.paidTo.isEmpty ? '--' : r.paidTo, style: cell), 3),
                c(Text(r.payment.isEmpty ? '--' : r.payment, style: cell), 4),
                c(Text('₹ ${_money.format(r.amount)}', style: cell.copyWith(fontWeight: FontWeight.w600)), 5,
                    right: true),
                SizedBox(
                  width: 44,
                  child: r.app != null
                      ? _menu(() => widget.actions.edit(r.app!), () => widget.actions.delete(r.app!))
                      : _menu(() => widget.body.edit(r.up!), () => widget.body.delete(r.up!)),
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
          Text('${rows.length} expenses', style: const TextStyle(fontSize: 13, color: _kSub)),
          const Spacer(),
          Text('Total Expense: ₹ ${_money.format(total)}',
              style: const TextStyle(fontSize: 14.5, color: _kRed, fontWeight: FontWeight.w700)),
        ]),
      ),
    ]);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 2. EXPENSE CATEGORY REPORT
// ═══════════════════════════════════════════════════════════════════════════

List<({String name, String type, double amount, bool uploaded})> _catRows(
    List<Expense> list, ExpFilter f, UrBody body, Map<String, String> types) {
  final map = <String, ({String name, String type, double amount, bool uploaded})>{};
  void add(String name, String type, double amt, bool up) {
    if (name.trim().isEmpty) return;
    final k = name.trim().toLowerCase();
    final old = map[k];
    map[k] = (
    name: old?.name ?? name.trim(),
    type: old?.type ?? (type.isEmpty ? (types[k] ?? 'Indirect Expense') : type),
    amount: (old?.amount ?? 0) + amt,
    uploaded: (old?.uploaded ?? false) || up,
    );
  }

  for (final e in _byUser(list, f)) {
    add(e.category, '', e.amount, false);
  }
  final h = body.headers;
  final cCat = _col(h, [['categor'], ['name']]);
  final cType = _col(h, [['type']]);
  final cAmt = _col(h, [['amount'], ['total']]);
  for (final u in body.rows) {
    add(_c(u, cCat < 0 ? 0 : cCat), _c(u, cType), _n(_c(u, cAmt)), true);
  }
  final out = map.values.toList()..sort((a, b) => b.amount.compareTo(a.amount));
  return out;
}

class ExpenseCategoryView extends StatefulWidget {
  final List<Expense> expenses;
  final ExpFilter filter;
  final UrBody body;
  final ExpActions actions;
  const ExpenseCategoryView(
      {super.key, required this.expenses, required this.filter, required this.body, required this.actions});

  static const headers = ['Expense Category', 'Category Type', 'Amount'];

  static ({List<String> headers, List<List<String>> rows}) export(List<Expense> list, ExpFilter f, UrBody body) {
    final rows = _catRows(list, f, body, _typeCache);
    return (headers: headers, rows: [for (final r in rows) [r.name, r.type, r.amount.toStringAsFixed(2)]]);
  }

  @override
  State<ExpenseCategoryView> createState() => _ExpenseCategoryViewState();
}

/// Category → type (Indirect / Direct Expense), filled when the page opens.
Map<String, String> _typeCache = {};

class _ExpenseCategoryViewState extends State<ExpenseCategoryView> {
  Map<String, String> get _types => _typeCache;

  @override
  void initState() {
    super.initState();
    ExpenseService.categories().then((c) {
      if (mounted) setState(() => _typeCache = {for (final x in c) x.name.toLowerCase(): x.type});
    });
  }

  @override
  Widget build(BuildContext context) {
    final rows = _catRows(widget.expenses, widget.filter, widget.body, _types);
    final total = rows.fold<double>(0, (a, r) => a + r.amount);
    const head = TextStyle(fontSize: 12.5, color: _kSub);
    const cell = TextStyle(fontSize: 13.5, color: _kText);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
        child: Row(children: [
          _users(_userList(widget.expenses), widget.filter, () => setState(() {})),
          const SizedBox(width: 18),
          const Text('EXPENSE', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: _kText)),
          const Spacer(),
          _addButton(widget.actions.add),
        ]),
      ),
      Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder), bottom: BorderSide(color: _kBorder))),
        child: const Row(children: [
          Expanded(flex: 5, child: Text('Expense Category', style: head)),
          Expanded(flex: 5, child: Text('Category Type', style: head)),
          Expanded(flex: 2, child: Text('Amount', textAlign: TextAlign.right, style: head)),
        ]),
      ),
      Expanded(
        child: rows.isEmpty
            ? _empty('No expenses for these dates')
            : ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: rows.length,
          itemBuilder: (_, i) {
            final r = rows[i];
            return Container(
              padding: const EdgeInsets.symmetric(vertical: 11),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _kBorder))),
              child: Row(children: [
                Expanded(
                  flex: 5,
                  child: Row(children: [
                    Flexible(child: Text(r.name, style: cell.copyWith(fontWeight: FontWeight.w600))),
                    if (r.uploaded) ...[const SizedBox(width: 6), _tag()],
                  ]),
                ),
                Expanded(flex: 5, child: Text(r.type, style: cell)),
                Expanded(
                    flex: 2,
                    child: Text('₹ ${_money.format(r.amount)}', textAlign: TextAlign.right, style: cell)),
              ]),
            );
          },
        ),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder))),
        child: Align(
          alignment: Alignment.centerRight,
          child: Text('Total Expense: ₹ ${_money.format(total)}',
              style: const TextStyle(fontSize: 14.5, color: _kRed, fontWeight: FontWeight.w600)),
        ),
      ),
    ]);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 3. EXPENSE ITEM REPORT
// ═══════════════════════════════════════════════════════════════════════════

List<({String name, double qty, double amount, bool uploaded})> _itemRows(List<Expense> list, ExpFilter f, UrBody body) {
  final map = <String, ({String name, double qty, double amount, bool uploaded})>{};
  void add(String name, double qty, double amt, bool up) {
    if (name.trim().isEmpty) return;
    final k = name.trim().toLowerCase();
    final o = map[k];
    map[k] = (
    name: o?.name ?? name.trim(),
    qty: (o?.qty ?? 0) + qty,
    amount: (o?.amount ?? 0) + amt,
    uploaded: (o?.uploaded ?? false) || up,
    );
  }

  for (final e in _byUser(list, f)) {
    if (e.items.isEmpty) {
      add(e.category, 1, e.amount, false);
    } else {
      for (final i in e.items) {
        add(i.name, i.qty, i.amount, false);
      }
    }
  }
  final h = body.headers;
  final cItem = _col(h, [['item'], ['name']]);
  final cQty = _col(h, [['quant'], ['qty']]);
  final cPrice = _col(h, [['price'], ['rate']]);
  final cAmt = _col(h, [['amount'], ['total']], skip: {cPrice});
  for (final u in body.rows) {
    final q = cQty < 0 ? 1.0 : _n(_c(u, cQty));
    final amt = cAmt >= 0 ? _n(_c(u, cAmt)) : q * _n(_c(u, cPrice));
    add(_c(u, cItem < 0 ? 0 : cItem), q, amt, true);
  }
  var out = map.values.toList();
  final s = f.search.trim().toLowerCase();
  if (s.isNotEmpty) out = out.where((r) => r.name.toLowerCase().contains(s)).toList();
  final c = f.sortCol;
  out.sort((a, b) {
    int r;
    switch (c) {
      case 0:
        r = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        break;
      case 1:
        r = (a.qty == 0 ? 0 : a.amount / a.qty).compareTo(b.qty == 0 ? 0 : b.amount / b.qty);
        break;
      case 2:
        r = a.qty.compareTo(b.qty);
        break;
      default:
        r = a.amount.compareTo(b.amount);
    }
    return c < 0 ? -r : (f.asc ? r : -r);
  });
  return out;
}

class ExpenseItemView extends StatefulWidget {
  final List<Expense> expenses;
  final ExpFilter filter;
  final UrBody body;
  final ExpActions actions;
  const ExpenseItemView(
      {super.key, required this.expenses, required this.filter, required this.body, required this.actions});

  static const headers = ['Expense Item', 'Unit Price', 'Quantity', 'Amount'];

  static ({List<String> headers, List<List<String>> rows}) export(List<Expense> list, ExpFilter f, UrBody body) {
    final rows = _itemRows(list, f, body);
    return (
    headers: headers,
    rows: [
      for (final r in rows)
        [r.name, (r.qty == 0 ? 0 : r.amount / r.qty).toStringAsFixed(2), _qty.format(r.qty), r.amount.toStringAsFixed(2)]
    ],
    );
  }

  @override
  State<ExpenseItemView> createState() => _ExpenseItemViewState();
}

class _ExpenseItemViewState extends State<ExpenseItemView> {
  late final _search = TextEditingController(text: widget.filter.search);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.filter;
    final rows = _itemRows(widget.expenses, f, widget.body);
    final tq = rows.fold<double>(0, (a, r) => a + r.qty);
    final ta = rows.fold<double>(0, (a, r) => a + r.amount);
    const head = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF374151));
    const cell = TextStyle(fontSize: 13.5, color: _kText);
    const flex = [5, 2, 2, 2];
    Widget h(String t, int i) => Expanded(
      flex: flex[i],
      child: InkWell(
        onTap: () => setState(() {
          if (f.sortCol == i) {
            f.asc = !f.asc;
          } else {
            f.sortCol = i;
            f.asc = true;
          }
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(border: i == 0 ? null : const Border(left: BorderSide(color: _kBorder))),
          child: Row(children: [
            Expanded(child: Text(t, style: head)),
            Icon(f.sortCol == i ? (f.asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded) : Icons.filter_alt_outlined,
                size: 15, color: f.sortCol == i ? _kBlue : _kSub),
          ]),
        ),
      ),
    );
    Widget c(String t, int i, {bool bold = false}) => Expanded(
      flex: flex[i],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        child: Text(t, style: bold ? cell.copyWith(fontWeight: FontWeight.w600) : cell),
      ),
    );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: Row(children: [
          SizedBox(
            width: 230,
            height: 36,
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => f.search = v),
              style: const TextStyle(fontSize: 13, color: _kText),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: _kSub),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: _kBorder)),
                enabledBorder:
                OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: _kBorder)),
              ),
            ),
          ),
          const SizedBox(width: 12),
          _users(_userList(widget.expenses), f, () => setState(() {})),
          const Spacer(),
          _addButton(widget.actions.add),
        ]),
      ),
      Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        decoration: const BoxDecoration(color: _kHead, border: Border(bottom: BorderSide(color: _kBorder))),
        child: Row(children: [h('EXPENSE ITEM', 0), h('UNIT PRICE', 1), h('QUANTITY', 2), h('AMOUNT', 3)]),
      ),
      Expanded(
        child: rows.isEmpty
            ? _empty('No transactions to show')
            : ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: rows.length,
          itemBuilder: (_, i) {
            final r = rows[i];
            return Container(
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _kBorder))),
              child: Row(children: [
                Expanded(
                  flex: flex[0],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                    child: Row(children: [
                      Flexible(child: Text(r.name, style: cell.copyWith(fontWeight: FontWeight.w600))),
                      if (r.uploaded) ...[const SizedBox(width: 6), _tag()],
                    ]),
                  ),
                ),
                c('₹ ${_money.format(r.qty == 0 ? 0 : r.amount / r.qty)}', 1),
                c(_qty.format(r.qty), 2),
                c('₹ ${_money.format(r.amount)}', 3, bold: true),
              ]),
            );
          },
        ),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder))),
        child: Row(children: [
          Text('Total Quantity: ${_qty.format(tq)}',
              style: const TextStyle(fontSize: 14, color: _kRed, fontWeight: FontWeight.w600)),
          const Spacer(),
          Text('Total Amount: ₹ ${_money.format(ta)}',
              style: const TextStyle(fontSize: 14, color: _kRed, fontWeight: FontWeight.w600)),
        ]),
      ),
    ]);
  }
}