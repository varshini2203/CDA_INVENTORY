// lib/screens/reports/purchase_bills_report_view.dart
//
// Reports → Details → "Purchase" — Vyapar-style "Purchase Bills" report.
//
//   Purchase Bills ............. [Import from Vyapar] [+ Add Purchase]
//   [This Year ⌄] [Between 01/01/2026 To 31/12/2026] [All Firms ⌄] [All Users ⌄]   [Excel Report] [Print]
//   [ Paid ₹ … ] + [ Unpaid ₹ … ] = [ Total ₹ … ]
//   TRANSACTIONS  [search]
//   DATE ▾ | INVOICE NO ▾ | PARTY NAME ▾ | TRANSACTION | PAYMENT TYPE ▾ |
//   AMOUNT ▾ | BALANCE | STATUS | print · share · ⋮
//
// A purchase in this app has no separate "paid" amount, so a bill counts as
// Paid unless it carries "Balance due in Vyapar: X" (from the import).

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import 'package:cda_inventory/models/purchase.dart';
import 'package:cda_inventory/screens/invoices/invoice_row_actions.dart' show PdfPreviewPopup;
import 'package:cda_inventory/screens/purchases/add_purchase_screen.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/pdf_export_service.dart';
import 'package:cda_inventory/services/purchase_pdf_service.dart';
import 'package:cda_inventory/services/transaction_report_service.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';
import 'package:cda_inventory/widgets/reports/vyapar_purchase_import_dialog.dart';

enum _Period { thisMonth, lastMonth, thisQuarter, thisYear, lastYear, all, custom }

extension on _Period {
  String get label => switch (this) {
    _Period.thisMonth => 'This Month',
    _Period.lastMonth => 'Last Month',
    _Period.thisQuarter => 'This Quarter',
    _Period.thisYear => 'This Year',
    _Period.lastYear => 'Last Year',
    _Period.all => 'All Purchase Bills',
    _Period.custom => 'Custom',
  };
}

class PurchaseBillsReportView extends StatefulWidget {
  final List<Purchase> purchases;
  final DateTime initialFrom;
  final DateTime initialTo;
  final String? initialBranch;
  final Future<void> Function() onReload;

  const PurchaseBillsReportView({
    super.key,
    required this.purchases,
    required this.initialFrom,
    required this.initialTo,
    required this.onReload,
    this.initialBranch,
  });

  @override
  State<PurchaseBillsReportView> createState() => _PurchaseBillsReportViewState();
}

class _PurchaseBillsReportViewState extends State<PurchaseBillsReportView> {
  static const Color kBg = Color(0xFFF0F4F8);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF5F7FA);
  static const Color kPill = Color(0xFFE6F0FB);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kGreen = Color(0xFF0E9F6E);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  final _d = DateFormat('dd/MM/yyyy');

  late DateTime _from = widget.initialFrom;
  late DateTime _to = widget.initialTo;
  _Period _period = _Period.custom;
  late String? _branch = normalizeBranch(widget.initialBranch);
  String? _user;
  final _searchCtrl = TextEditingController();

  String _sortKey = 'date';
  bool _asc = false;
  String? _fPay;
  String _fParty = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    if (_day(_from) == DateTime(now.year, 1, 1) && _to.year == now.year) _period = _Period.thisYear;
    if (_day(_from) == DateTime(now.year, now.month, 1)) _period = _Period.thisMonth;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  // ── data helpers ────────────────────────────────────────────────────────
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  static DateTime? _dateOf(Purchase p) {
    final s = p.purchaseDate.trim().split(RegExp(r'[-/. ]'));
    if (s.length >= 3) {
      final a = int.tryParse(s[0]), b = int.tryParse(s[1]), c = int.tryParse(s[2]);
      if (a != null && b != null && c != null) {
        if (s[0].length == 4) return DateTime(a, b, c);
        if (b >= 1 && b <= 12) return DateTime(c < 100 ? 2000 + c : c, b, a);
      }
    }
    return DateTime.tryParse(p.purchaseDate) ?? p.createdAt;
  }

  String _party(Purchase p) => p.displayVendorName.trim().isEmpty ? '-' : p.displayVendorName.trim();
  String _pay(Purchase p) => p.paymentType.trim().isEmpty ? '-' : p.paymentType.trim();
  double _balance(Purchase p) {
    final m = RegExp(r'Balance due in Vyapar:\s*([0-9.]+)').firstMatch(p.description ?? '');
    return m == null ? 0 : (double.tryParse(m.group(1)!) ?? 0);
  }

  String _status(Purchase p) {
    final b = _balance(p);
    if (b <= 0.01) return 'Paid';
    return b >= p.displayAmount - 0.01 ? 'Unpaid' : 'Partial';
  }

  String _amt(double v) => _money.format(v).replaceAll('.00', '');

  bool _inRange(DateTime? d, DateTime from, DateTime to) {
    if (_period == _Period.all) return true;
    if (d == null) return false;
    final x = _day(d);
    return !x.isBefore(_day(from)) && !x.isAfter(_day(to));
  }

  List<Purchase> get _base => widget.purchases
      .where((p) =>
  _inRange(_dateOf(p), _from, _to) &&
      (_branch == null || normalizeBranch(p.branch) == _branch) &&
      (_user == null || (p.addedBy ?? '').trim() == _user))
      .toList();

  List<Purchase> get _rows {
    final q = _searchCtrl.text.trim().toLowerCase();
    final pq = _fParty.trim().toLowerCase();
    final list = _base.where((p) {
      if (_fPay != null && _pay(p) != _fPay) return false;
      if (pq.isNotEmpty && !_party(p).toLowerCase().contains(pq)) return false;
      if (q.isEmpty) return true;
      return [
        p.invoiceNumber,
        _party(p),
        p.partyPhone ?? '',
        _pay(p),
        p.description ?? '',
        p.displayAmount.toStringAsFixed(2),
        for (final li in p.lineItems) ...[li.description, li.skuCode ?? '', ...li.serialNumbers],
      ].join(' ').toLowerCase().contains(q);
    }).toList();
    int cmp(Purchase a, Purchase b) => switch (_sortKey) {
      'no' => a.invoiceNumber.compareTo(b.invoiceNumber),
      'party' => _party(a).toLowerCase().compareTo(_party(b).toLowerCase()),
      'amount' => a.displayAmount.compareTo(b.displayAmount),
      _ => (_dateOf(a) ?? DateTime(2000)).compareTo(_dateOf(b) ?? DateTime(2000)),
    };
    list.sort((a, b) => _asc ? cmp(a, b) : cmp(b, a));
    return list;
  }

  // ── actions ─────────────────────────────────────────────────────────────
  void _snack(String m, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));
  }

  Future<void> _run(Future<void> Function() f, String err) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      _snack('$err: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  TxnReport _report(List<Purchase> rows) {
    final ds = rows.map(_dateOf).whereType<DateTime>().toList()..sort();
    final from = _period == _Period.all && ds.isNotEmpty ? ds.first : _from;
    final to = _period == _Period.all && ds.isNotEmpty ? ds.last : _to;
    return TransactionReportService.buildPurchase(rows, from, to);
  }

  Future<void> _excel() async {
    final rows = _rows;
    if (rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    await _run(() async {
      final r = _report(rows);
      await ExcelExportService.download(
          TransactionReportService.toExcel(r), TransactionReportService.fileName(r.type, r.from, r.to, 'xlsx'));
      _snack('Excel exported (${rows.length} bills)');
    }, 'Excel export failed');
  }

  Future<void> _pdf({required bool print}) async {
    final rows = _rows;
    if (rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    await _run(() async {
      final r = _report(rows);
      final bytes = await TransactionReportService.toPdf(r);
      final name = TransactionReportService.fileName(r.type, r.from, r.to, 'pdf');
      if (print) {
        await Printing.layoutPdf(name: name, onLayout: (_) async => bytes);
      } else {
        await PdfExportService.download(bytes, name);
        _snack('PDF exported (${rows.length} bills)');
      }
    }, 'PDF failed');
  }

  Future<void> _open(Widget screen, String name) async {
    await Navigator.push(context, MaterialPageRoute(settings: RouteSettings(name: name), builder: (_) => screen));
    await widget.onReload();
  }

  String _billName(Purchase p) => 'Purchase_${p.invoiceNumber.isEmpty ? _d.format(_dateOf(p) ?? DateTime.now()).replaceAll('/', '-') : p.invoiceNumber}.pdf';

  Future<void> _import() async {
    final changed = await VyaparPurchaseImportDialog.show(context, defaultBranch: _branch);
    if (!changed || !mounted) return;
    await widget.onReload();
    _snack('Vyapar purchases imported');
  }

  void _setPeriod(_Period p) {
    final now = DateTime.now();
    setState(() {
      _period = p;
      switch (p) {
        case _Period.thisMonth:
          _from = DateTime(now.year, now.month, 1);
          _to = DateTime(now.year, now.month + 1, 0);
        case _Period.lastMonth:
          _from = DateTime(now.year, now.month - 1, 1);
          _to = DateTime(now.year, now.month, 0);
        case _Period.thisQuarter:
          final q = (now.month - 1) ~/ 3;
          _from = DateTime(now.year, q * 3 + 1, 1);
          _to = DateTime(now.year, q * 3 + 4, 0);
        case _Period.thisYear:
          _from = DateTime(now.year, 1, 1);
          _to = DateTime(now.year, 12, 31);
        case _Period.lastYear:
          _from = DateTime(now.year - 1, 1, 1);
          _to = DateTime(now.year - 1, 12, 31);
        case _Period.all:
          final ds = widget.purchases.map(_dateOf).whereType<DateTime>().toList()..sort();
          _from = ds.isEmpty ? DateTime(now.year, 1, 1) : ds.first;
          _to = ds.isEmpty ? now : ds.last;
        case _Period.custom:
          break;
      }
    });
  }

  Future<void> _pickRange() async {
    final f = await showLightDatePicker(context: context, initialDate: _from, helpText: 'From date');
    if (f == null || !mounted) return;
    final t = await showLightDatePicker(
        context: context, initialDate: _to.isBefore(f) ? f : _to, firstDate: f, helpText: 'To date');
    if (t == null) return;
    setState(() {
      _period = _Period.custom;
      _from = f;
      _to = t;
    });
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    double paid = 0, unpaid = 0;
    for (final p in _base) {
      final b = _balance(p);
      unpaid += b;
      paid += p.displayAmount - b;
    }
    return Container(
      color: kBg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
          child: Row(children: [
            const Expanded(
                child: Text('Purchase Bills', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kText))),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: kBlue,
                backgroundColor: kPill,
                side: BorderSide.none,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              onPressed: _import,
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: const Text('Import from Vyapar', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                  backgroundColor: kRed,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
              onPressed: () => _open(const AddPurchaseScreen(), 'Add Purchase'),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add Purchase', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
        _card(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: _filters()),
              _topIcon(Icons.grid_on_rounded, 'Excel Report', const Color(0xFF1E9E48), _excel),
              PopupMenuButton<bool>(
                tooltip: 'Print / Export PDF',
                color: Colors.white,
                enabled: !_busy,
                onSelected: (p) => _pdf(print: p),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: true, child: Text('Print', style: TextStyle(color: kText))),
                  PopupMenuItem(value: false, child: Text('Export PDF', style: TextStyle(color: kText))),
                ],
                child: _iconLabel(Icons.print_outlined, 'Print', kText),
              ),
            ]),
            const SizedBox(height: 12),
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 8, children: [
              _sumCard('Paid', paid, const Color(0xFFB9F2E3)),
              const Text('+', style: TextStyle(fontSize: 22, color: kText, fontWeight: FontWeight.w600)),
              _sumCard('Unpaid', unpaid, const Color(0xFFD3E5FA)),
              const Text('=', style: TextStyle(fontSize: 22, color: kText, fontWeight: FontWeight.w600)),
              _sumCard('Total', paid + unpaid, const Color(0xFFF7CB8E)),
              Text('${_base.length} bills', style: const TextStyle(color: kSub, fontSize: 12.5)),
            ]),
          ]),
        ),
        Expanded(child: _card(padding: EdgeInsets.zero, bottom: 12, child: _table(rows))),
      ]),
    );
  }

  Widget _card({required Widget child, EdgeInsets padding = EdgeInsets.zero, double bottom = 8}) => Container(
    margin: EdgeInsets.fromLTRB(12, 0, 12, bottom),
    padding: padding,
    decoration: BoxDecoration(
        color: Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: kBorder)),
    child: child,
  );

  Widget _iconLabel(IconData i, String t, Color c) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(i, color: c, size: 24),
      const SizedBox(height: 2),
      Text(t, style: const TextStyle(color: kText, fontSize: 10.5)),
    ]),
  );

  Widget _topIcon(IconData i, String t, Color c, VoidCallback onTap) =>
      InkWell(onTap: _busy ? null : onTap, borderRadius: BorderRadius.circular(6), child: _iconLabel(i, t, c));

  Widget _sumCard(String label, double v, Color bg) => Container(
    constraints: const BoxConstraints(minWidth: 150),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: const TextStyle(color: kText, fontSize: 13)),
      const SizedBox(height: 2),
      Text(_money.format(v), style: const TextStyle(color: kText, fontSize: 18, fontWeight: FontWeight.w800)),
    ]),
  );

  Widget _pill({required Widget child, VoidCallback? onTap}) => Material(
    color: kPill,
    shape: const StadiumBorder(),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: child),
    ),
  );

  Widget _menuPill<T>(String label, List<(T, String)> items, ValueChanged<T> onSel) => PopupMenuButton<T>(
    color: Colors.white,
    tooltip: '',
    position: PopupMenuPosition.under,
    onSelected: onSel,
    itemBuilder: (_) => [
      for (final it in items)
        PopupMenuItem<T>(value: it.$1, child: Text(it.$2, style: const TextStyle(color: kText, fontSize: 13.5))),
    ],
    child: _pill(
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: const TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(width: 4),
        const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: kText),
      ]),
    ),
  );

  Widget _filters() {
    final users = <String>{
      for (final p in widget.purchases)
        if ((p.addedBy ?? '').trim().isNotEmpty) p.addedBy!.trim(),
    }.toList()
      ..sort();
    return Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      _menuPill<_Period>(_period.label, [for (final p in _Period.values) (p, p.label)],
              (p) => p == _Period.custom ? _pickRange() : _setPeriod(p)),
      _pill(
        onTap: _pickRange,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Text('Between  ', style: TextStyle(color: kSub, fontSize: 12.5)),
          Text('${_d.format(_from)}   To   ${_d.format(_to)}',
              style: const TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w600)),
        ]),
      ),
      _menuPill<String>(
        _branch == null ? 'All Firms' : branchDisplayName(_branch),
        [('', 'All Firms'), for (final e in kBranchOptions.entries) if (e.key != null) (e.key!, e.value)],
            (v) => setState(() => _branch = v.isEmpty ? null : v),
      ),
      _menuPill<String>(_user ?? 'All Users', [('', 'All Users'), for (final u in users) (u, u)],
              (v) => setState(() => _user = v.isEmpty ? null : v)),
    ]);
  }

  static const List<(String, double, bool)> _cols = [
    ('DATE', 1.1, false),
    ('INVOICE NO', 1.0, false),
    ('PARTY NAME', 2.0, false),
    ('TRANSACTION', 1.1, false),
    ('PAYMENT TYPE', 1.3, false),
    ('AMOUNT', 1.2, true),
    ('BALANCE', 1.0, true),
    ('STATUS', 0.9, false),
    ('', 1.2, false),
  ];
  int _f(double x) => (x * 100).round();

  Widget _table(List<Purchase> rows) {
    final total = rows.fold<double>(0, (s, p) => s + p.displayAmount);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Row(children: [
          const Text('TRANSACTIONS', style: TextStyle(color: kText, fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(width: 16),
          SizedBox(
            width: 260,
            height: 36,
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: kText, fontSize: 13.5),
              cursorColor: kBlue,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kSub),
                hintText: 'Search party, item, bill no…',
                hintStyle: const TextStyle(color: kSub, fontSize: 13),
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBorder)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBlue)),
              ),
            ),
          ),
          if (_fPay != null || _fParty.isNotEmpty || _sortKey != 'date' || _asc) ...[
            const SizedBox(width: 10),
            ActionChip(
              backgroundColor: kPill,
              side: BorderSide.none,
              label: const Text('Clear filters', style: TextStyle(color: kBlue, fontSize: 12)),
              onPressed: () => setState(() {
                _fPay = null;
                _fParty = '';
                _sortKey = 'date';
                _asc = false;
              }),
            ),
          ],
          if (_busy) ...[
            const Spacer(),
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ],
        ]),
      ),
      Expanded(
        child: LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth < 1040 ? 1040.0 : c.maxWidth;
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: w,
              child: Column(children: [
                _header(),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(child: Text('No purchase bills for these filters', style: TextStyle(color: kSub)))
                      : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => _row(rows[i], i)),
                ),
                Container(
                  color: kHead,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: Row(children: [
                    Expanded(
                        flex: _f(1.1 + 1.0 + 2.0 + 1.1 + 1.3),
                        child: Text('${rows.length} rows', style: const TextStyle(color: kSub, fontSize: 12.5))),
                    Expanded(
                        flex: _f(1.2),
                        child: Text(_money.format(total),
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: kText, fontWeight: FontWeight.w800, fontSize: 13))),
                    Expanded(flex: _f(1.0 + 0.9 + 1.2), child: const SizedBox()),
                  ]),
                ),
              ]),
            ),
          );
        }),
      ),
    ]);
  }

  Widget _header() {
    final pays = <String>{for (final p in _base) _pay(p)}.toList()..sort();
    List<(String, String)> menu(int i) => switch (i) {
      0 => [('s:date:0', 'Newest first'), ('s:date:1', 'Oldest first')],
      1 => [('s:no:1', 'A to Z'), ('s:no:0', 'Z to A')],
      2 => [('s:party:1', 'A to Z'), ('s:party:0', 'Z to A'), ('party', 'Filter by name…')],
      4 => [('pay:', 'All'), for (final p in pays) ('pay:$p', p)],
      5 => [('s:amount:0', 'High to Low'), ('s:amount:1', 'Low to High')],
      _ => const [],
    };
    return Container(
      height: 42,
      decoration: const BoxDecoration(
          color: kHead, border: Border(top: BorderSide(color: kBorder), bottom: BorderSide(color: kBorder))),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(children: [
        for (var i = 0; i < _cols.length; i++)
          Expanded(
            flex: _f(_cols[i].$2),
            child: Container(
              padding: const EdgeInsets.only(left: 8, right: 2),
              decoration: const BoxDecoration(border: Border(right: BorderSide(color: kBorder))),
              child: Row(children: [
                Expanded(
                  child: Text(_cols[i].$1,
                      textAlign: _cols[i].$3 ? TextAlign.right : TextAlign.left,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: kSub, fontSize: 12, fontWeight: FontWeight.w700)),
                ),
                if (menu(i).isNotEmpty)
                  PopupMenuButton<String>(
                    color: Colors.white,
                    tooltip: 'Filter / sort',
                    constraints: const BoxConstraints(maxHeight: 420),
                    onSelected: _onMenu,
                    itemBuilder: (_) => [
                      for (final m in menu(i))
                        PopupMenuItem(
                            value: m.$1, height: 38, child: Text(m.$2, style: const TextStyle(color: kText, fontSize: 13))),
                    ],
                    child: const Padding(
                      padding: EdgeInsets.all(6),
                      child: Icon(Icons.filter_alt_outlined, size: 16, color: kSub),
                    ),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }

  Future<void> _onMenu(String v) async {
    if (v.startsWith('s:')) {
      final p = v.split(':');
      setState(() {
        _sortKey = p[1];
        _asc = p[2] == '1';
      });
    } else if (v.startsWith('pay:')) {
      setState(() => _fPay = v.substring(4).isEmpty ? null : v.substring(4));
    } else if (v == 'party') {
      final ctrl = TextEditingController(text: _fParty);
      final r = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Filter by party name', style: TextStyle(color: kText, fontSize: 16)),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            style: const TextStyle(color: kText),
            onSubmitted: (t) => Navigator.pop(ctx, t),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Clear')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Apply')),
          ],
        ),
      );
      ctrl.dispose();
      if (r != null) setState(() => _fParty = r.trim());
    }
  }

  Widget _row(Purchase p, int idx) {
    final st = _status(p);
    final d = _dateOf(p);
    Widget txt(int c, String s, {Color color = kText, FontWeight w = FontWeight.w400}) => Expanded(
      flex: _f(_cols[c].$2),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(s,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: _cols[c].$3 ? TextAlign.right : TextAlign.left,
            style: TextStyle(color: color, fontSize: 13, fontWeight: w)),
      ),
    );
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: idx.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
        border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
      ),
      child: Row(children: [
        txt(0, d == null ? '-' : _d.format(d)),
        txt(1, p.invoiceNumber),
        txt(2, _party(p)),
        txt(3, 'Purchase'),
        txt(4, _pay(p)),
        txt(5, _amt(p.displayAmount)),
        txt(6, _amt(_balance(p)), color: _balance(p) > 0.01 ? kRed : kText),
        txt(7, st, color: st == 'Paid' ? kGreen : kRed, w: FontWeight.w600),
        Expanded(
          flex: _f(_cols[8].$2),
          child: Row(children: [
            IconButton(
              tooltip: 'Print bill',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.print_outlined, size: 20, color: kSub),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                final b = await PurchasePdfService.generate(p);
                await Printing.layoutPdf(name: _billName(p), onLayout: (_) async => b);
              }, 'Print failed'),
            ),
            IconButton(
              tooltip: 'Share bill',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.reply_rounded, size: 20, color: kSub),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                final b = await PurchasePdfService.generate(p);
                await Printing.sharePdf(bytes: b, filename: _billName(p));
              }, 'Share failed'),
            ),
            PopupMenuButton<String>(
              color: Colors.white,
              icon: const Icon(Icons.more_vert_rounded, size: 20, color: kSub),
              onSelected: (v) async {
                if (v == 'edit') {
                  await _open(AddPurchaseScreen(purchaseToEdit: p), 'Edit Purchase');
                } else if (v == 'preview') {
                  await PdfPreviewPopup.show(context,
                      title: 'Purchase Bill',
                      fileName: _billName(p),
                      emailSubject: 'Purchase Bill',
                      build: () => PurchasePdfService.generate(p));
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('View/Edit', style: TextStyle(color: kText))),
                PopupMenuItem(value: 'preview', child: Text('Preview PDF', style: TextStyle(color: kText))),
              ],
            ),
          ]),
        ),
      ]),
    );
  }
}
