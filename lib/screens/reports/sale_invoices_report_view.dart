// lib/screens/reports/sale_invoices_report_view.dart
//
// Reports → Details → "Sale" — Vyapar-style "Sale Invoices" report.
//
//   Sale Invoices ............ [Import from Vyapar] [+ Add Sale]
//   Filter by : [This Year ⌄] [01/01/2026 To 31/12/2026] [All Firms ⌄] [All Users ⌄]
//   ┌ Total Sales Amount  ₹ …   [↗ 12% vs last year]
//   └ Received: ₹ …  |  Balance: ₹ …
//   Transactions                              🔍  📊  xls  🖨
//   Date ▾ | Invoice no ▾ | Party Name ▾ | Transaction ▾ | Payment Type ▾ |
//   Amount ▾ | Balance ▾ | Status ▾ | Actions (print · share · ⋮)
//
// Every column header has a filter / sort menu (funnel icon).
// Cancelled sales are listed but never counted in the totals.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/models/payment_record.dart';
import 'package:cda_inventory/models/sale_return.dart';
import 'package:cda_inventory/screens/invoices/add_invoice_screen.dart';
import 'package:cda_inventory/screens/invoices/invoice_row_actions.dart'
    show PdfPreviewPopup, showPaymentHistoryDialog;
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/invoice_pdf_service.dart';
import 'package:cda_inventory/services/pdf_export_service.dart';
import 'package:cda_inventory/services/sale_invoices_report_service.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';
import 'package:cda_inventory/widgets/reports/vyapar_import_dialog.dart';

enum _Period { thisMonth, lastMonth, thisQuarter, thisYear, lastYear, all, custom }

extension on _Period {
  String get label => switch (this) {
    _Period.thisMonth => 'This Month',
    _Period.lastMonth => 'Last Month',
    _Period.thisQuarter => 'This Quarter',
    _Period.thisYear => 'This Year',
    _Period.lastYear => 'Last Year',
    _Period.all => 'All Sale Invoices',
    _Period.custom => 'Custom',
  };
}

class SaleInvoicesReportView extends StatefulWidget {
  /// Every invoice (the view filters by date / firm / user itself).
  final List<Invoice> invoices;

  /// Sale returns — shown as "Credit Note" rows and SUBTRACTED from the
  /// totals, exactly like Vyapar's Sale report.
  final List<SaleReturn> saleReturns;
  final DateTime initialFrom;
  final DateTime initialTo;
  final String? initialBranch;

  /// Called after something changed (import, edit, new sale) — reload data.
  final Future<void> Function() onReload;

  const SaleInvoicesReportView({
    super.key,
    required this.invoices,
    this.saleReturns = const [],
    required this.initialFrom,
    required this.initialTo,
    required this.onReload,
    this.initialBranch,
  });

  @override
  State<SaleInvoicesReportView> createState() => _SaleInvoicesReportViewState();
}

class _SaleInvoicesReportViewState extends State<SaleInvoicesReportView> {
  // ── Theme (Vyapar look) ────────────────────────────────────────────────
  static const Color kBg = Color(0xFFF0F4F8);
  static const Color kNavy = Color(0xFF0A1628);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF5F7FA);
  static const Color kPill = Color(0xFFE6F0FB);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kGreen = Color(0xFF0E9F6E);
  static const Color kAmber = Color(0xFFE08E00);
  static const Color kCard = Color(0xFFF8F5FF);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  final _d = DateFormat('dd/MM/yyyy');
  final _dCell = DateFormat('dd/MM/yyyy');

  // ── Filters ────────────────────────────────────────────────────────────
  late DateTime _from = widget.initialFrom;
  late DateTime _to = widget.initialTo;
  _Period _period = _Period.custom;
  late String? _branch = normalizeBranch(widget.initialBranch);
  String? _user;

  bool _showSearch = false;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();

  // column sort + filters
  String _sortKey = 'date';
  bool _asc = false;
  String? _fTxn; // 'Sale' / 'Sale [Cancelled]'
  String? _fPay;
  String? _fStatus;
  String _fParty = '';
  bool _fDueOnly = false;

  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _period = _guessPeriod();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // ═════════════════════════════════════════════════════════════════════
  //  Data helpers
  // ═════════════════════════════════════════════════════════════════════
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
  DateTime? _dateOf(Invoice i) => i.purchaseDateTime ?? i.addedAt;
  bool _isCancelled(Invoice i) => i.status == 'Cancelled';
  bool _isCredit(Invoice i) => SaleInvoicesReportService.isCreditNote(i);

  /// Invoices + sale returns (as Credit Note rows).
  List<Invoice> get _all => [...widget.invoices, ...widget.saleReturns.map(_creditRow)];

  static DateTime? _parseDate(String v) {
    final t = v.trim();
    if (t.isEmpty) return null;
    final iso = DateTime.tryParse(t);
    if (iso != null) return iso;
    final p = t.split(RegExp(r'[-/. ]'));
    if (p.length < 3) return null;
    final a = int.tryParse(p[0]), b = int.tryParse(p[1]), c = int.tryParse(p[2]);
    if (a == null || b == null || c == null) return null;
    if (p[0].length == 4) return DateTime(a, b, c);
    if (b < 1 || b > 12) return null;
    return DateTime(c < 100 ? 2000 + c : c, b, a);
  }

  /// A sale return as a report row. Paid = amount, unless the return says
  /// "Balance to pay: X" (Vyapar credit notes not yet paid back).
  static Invoice _creditRow(SaleReturn r) {
    final d = _parseDate(r.returnDate) ?? r.createdAt;
    final m = RegExp(r'Balance to pay:\s*([0-9.]+)').firstMatch(r.reason);
    final due = m == null ? 0.0 : (double.tryParse(m.group(1)!) ?? 0.0);
    final paid = (r.amount - due).clamp(0.0, r.amount).toDouble();
    String two(int n) => n.toString().padLeft(2, '0');
    return Invoice(
      id: 'return_${r.id}',
      invoiceNo: r.referenceInvoice.trim().isEmpty ? 'Return' : r.referenceInvoice.trim(),
      productName: r.productName,
      vendorName: r.customerName,
      quantity: r.quantity,
      amount: r.amount,
      purchaseDate: d == null ? r.returnDate : '${two(d.day)}-${two(d.month)}-${d.year}',
      status: SaleInvoicesReportService.creditNoteStatus,
      notes: r.reason,
      payments: [
        if (paid > 0.009) PaymentRecord(id: 'return_pay', amount: paid, date: d ?? DateTime.now(), method: ''),
      ],
      addedBy: r.reason.toLowerCase().contains('imported from vyapar') ? 'Vyapar Import' : null,
      addedAt: d,
      branch: r.branch,
      paymentMode: '',
    );
  }
  String _amt(double v) => _money.format(v).replaceAll('.00', '');
  String _party(Invoice i) => SaleInvoicesReportService.partyOf(i);
  String _pay(Invoice i) => SaleInvoicesReportService.paymentOf(i);
  String _txn(Invoice i) => _isCancelled(i) ? 'Sale [Cancelled]' : (_isCredit(i) ? 'Credit Note' : 'Sale');
  double _amount(Invoice i) => _isCancelled(i) ? 0 : i.displayAmount;
  double _balance(Invoice i) => _isCancelled(i) ? 0 : i.balanceDue;

  String _status(Invoice i) {
    if (_isCancelled(i)) return 'Cancelled';
    if (_isCredit(i)) return i.balanceDue > 0.01 ? 'Unpaid' : 'Paid';
    return switch (i.effectiveStatus) {
      'Paid' => 'Paid',
      'Partially Paid' => 'Partial',
      'Overdue' => 'Overdue',
      _ => 'Unpaid',
    };
  }

  Color _statusColor(String s) => switch (s) {
    'Paid' => kGreen,
    'Partial' => kAmber,
    'Cancelled' => kSub,
    _ => kRed,
  };

  bool _inRange(DateTime? d, DateTime from, DateTime to) {
    if (_period == _Period.all) return true;
    if (d == null) return false;
    final x = _day(d);
    return !x.isBefore(_day(from)) && !x.isAfter(_day(to));
  }

  /// Date + firm + user (the top filter bar) — used by the summary card.
  List<Invoice> _base({DateTime? from, DateTime? to}) => _all
      .where((i) =>
  _inRange(_dateOf(i), from ?? _from, to ?? _to) &&
      (_branch == null || normalizeBranch(i.branch) == _branch) &&
      (_user == null || (i.addedBy ?? '').trim() == _user))
      .toList();

  /// Base + search + column filters + sort — the table rows.
  List<Invoice> get _rows {
    final q = _searchCtrl.text.trim().toLowerCase();
    final pq = _fParty.trim().toLowerCase();
    final list = _base().where((i) {
      if (_fTxn != null && _txn(i) != _fTxn) return false;
      if (_fPay != null && _pay(i) != _fPay) return false;
      if (_fStatus != null && _status(i) != _fStatus) return false;
      if (pq.isNotEmpty && !_party(i).toLowerCase().contains(pq)) return false;
      if (_fDueOnly && _balance(i) <= 0.01) return false;
      if (q.isEmpty) return true;
      final hay = [
        i.invoiceNo,
        _party(i),
        i.customer?.phone ?? '',
        _pay(i),
        _status(i),
        i.notes ?? '',
        _amount(i).toStringAsFixed(2),
        for (final li in i.lineItems) ...[li.description, li.skuCode ?? '', ...li.serialNumbers],
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();

    int cmp(Invoice a, Invoice b) {
      switch (_sortKey) {
        case 'no':
          final na = int.tryParse(a.invoiceNo.trim()), nb = int.tryParse(b.invoiceNo.trim());
          if (na != null && nb != null) return na.compareTo(nb);
          return a.invoiceNo.compareTo(b.invoiceNo);
        case 'party':
          return _party(a).toLowerCase().compareTo(_party(b).toLowerCase());
        case 'amount':
          return _amount(a).compareTo(_amount(b));
        case 'balance':
          return _balance(a).compareTo(_balance(b));
        default:
          final c = (_dateOf(a) ?? DateTime(2000)).compareTo(_dateOf(b) ?? DateTime(2000));
          if (c != 0) return c;
          final na = int.tryParse(a.invoiceNo.trim()) ?? 0, nb = int.tryParse(b.invoiceNo.trim()) ?? 0;
          return na.compareTo(nb);
      }
    }

    list.sort((a, b) => _asc ? cmp(a, b) : cmp(b, a));
    return list;
  }

  /// Sales minus Credit Notes (Vyapar's way); cancelled not counted.
  ({double total, double received, double balance, int count, double credit, int credits}) _totals(
      List<Invoice> l) {
    double t = 0, r = 0, b = 0, cr = 0;
    var n = 0, nc = 0;
    for (final i in l) {
      if (_isCancelled(i)) continue;
      final s = SaleInvoicesReportService.sign(i);
      t += s * i.displayAmount;
      r += s * i.amountPaid;
      b += s * i.balanceDue;
      if (_isCredit(i)) {
        cr += i.displayAmount;
        nc++;
      } else {
        n++;
      }
    }
    return (total: t, received: r, balance: b, count: n, credit: cr, credits: nc);
  }

  /// Same-length period just before the current one (for the % badge).
  (DateTime, DateTime, String)? _previousPeriod() {
    switch (_period) {
      case _Period.all:
        return null;
      case _Period.thisYear:
      case _Period.lastYear:
        return (DateTime(_from.year - 1, _from.month, _from.day), DateTime(_to.year - 1, _to.month, _to.day), 'vs last year');
      case _Period.thisMonth:
      case _Period.lastMonth:
        return (DateTime(_from.year, _from.month - 1, 1), DateTime(_from.year, _from.month, 0), 'vs last month');
      case _Period.thisQuarter:
        return (DateTime(_from.year, _from.month - 3, 1), DateTime(_from.year, _from.month, 0), 'vs last quarter');
      case _Period.custom:
        final days = _day(_to).difference(_day(_from)).inDays + 1;
        final end = _day(_from).subtract(const Duration(days: 1));
        return (end.subtract(Duration(days: days - 1)), end, 'vs previous $days days');
    }
  }

  // ═════════════════════════════════════════════════════════════════════
  //  Filter actions
  // ═════════════════════════════════════════════════════════════════════
  _Period _guessPeriod() {
    final now = DateTime.now();
    final f = _day(_from), t = _day(_to);
    if (f == DateTime(now.year, now.month, 1)) return _Period.thisMonth;
    if (f == DateTime(now.year, 1, 1) && t.year == now.year) return _Period.thisYear;
    return _Period.custom;
  }

  void _setPeriod(_Period p) {
    final now = DateTime.now();
    setState(() {
      _period = p;
      switch (p) {
        case _Period.thisMonth:
          _from = DateTime(now.year, now.month, 1);
          _to = DateTime(now.year, now.month + 1, 0);
          break;
        case _Period.lastMonth:
          _from = DateTime(now.year, now.month - 1, 1);
          _to = DateTime(now.year, now.month, 0);
          break;
        case _Period.thisQuarter:
          final q = (now.month - 1) ~/ 3;
          _from = DateTime(now.year, q * 3 + 1, 1);
          _to = DateTime(now.year, q * 3 + 4, 0);
          break;
        case _Period.thisYear:
          _from = DateTime(now.year, 1, 1);
          _to = DateTime(now.year, 12, 31);
          break;
        case _Period.lastYear:
          _from = DateTime(now.year - 1, 1, 1);
          _to = DateTime(now.year - 1, 12, 31);
          break;
        case _Period.all:
          final ds = widget.invoices.map(_dateOf).whereType<DateTime>().toList()..sort();
          _from = ds.isEmpty ? DateTime(now.year, 1, 1) : ds.first;
          _to = ds.isEmpty ? now : ds.last;
          break;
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

  void _clearColumnFilters() => setState(() {
    _fTxn = null;
    _fPay = null;
    _fStatus = null;
    _fParty = '';
    _fDueOnly = false;
    _sortKey = 'date';
    _asc = false;
  });

  bool get _hasColumnFilters =>
      _fTxn != null || _fPay != null || _fStatus != null || _fParty.isNotEmpty || _fDueOnly ||
          _sortKey != 'date' || _asc;

  String get _filterText => [
    'Period: ${_period == _Period.all ? 'All' : '${_d.format(_from)} to ${_d.format(_to)}'}',
    'Firm: ${branchDisplayName(_branch)}',
    'User: ${_user ?? 'All Users'}',
    if (_fTxn != null) 'Transaction: $_fTxn',
    if (_fPay != null) 'Payment: $_fPay',
    if (_fStatus != null) 'Status: $_fStatus',
    if (_fParty.isNotEmpty) 'Party: $_fParty',
    if (_fDueOnly) 'Balance due only',
    if (_searchCtrl.text.trim().isNotEmpty) 'Search: "${_searchCtrl.text.trim()}"',
  ].join('  |  ');

  // ═════════════════════════════════════════════════════════════════════
  //  Actions
  // ═════════════════════════════════════════════════════════════════════
  void _snack(String m, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(m),
      backgroundColor: error ? kRed : kGreen,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _run(Future<void> Function() f, String errorPrefix) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      _snack('$errorPrefix: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportExcel() async {
    final rows = _rows;
    if (rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    await _run(() async {
      final bytes = SaleInvoicesReportService.toExcel(rows, filters: _filterText);
      await ExcelExportService.download(bytes, SaleInvoicesReportService.fileName('xlsx'));
      _snack('Excel exported (${rows.length} invoices)');
    }, 'Excel export failed');
  }

  Future<void> _exportPdf({required bool print}) async {
    final rows = _rows;
    if (rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    await _run(() async {
      final bytes = await SaleInvoicesReportService.toPdf(rows, filters: _filterText);
      final name = SaleInvoicesReportService.fileName('pdf');
      if (print) {
        await Printing.layoutPdf(name: name, onLayout: (_) async => bytes);
      } else {
        await PdfExportService.download(bytes, name);
        _snack('PDF exported (${rows.length} invoices)');
      }
    }, 'PDF failed');
  }

  Future<void> _printInvoice(Invoice inv) => _run(() async {
    final bytes = await InvoicePdfService.generate(inv);
    await Printing.layoutPdf(name: 'Invoice_${inv.invoiceNo}.pdf', onLayout: (_) async => bytes);
  }, 'Print failed');

  Future<void> _shareInvoice(Invoice inv) => _run(() async {
    final bytes = await InvoicePdfService.generate(inv);
    await Printing.sharePdf(bytes: bytes, filename: 'Invoice_${inv.invoiceNo}.pdf');
  }, 'Share failed');

  Future<void> _open(Widget screen, String name) async {
    final changed = await Navigator.push(
        context, MaterialPageRoute(settings: RouteSettings(name: name), builder: (_) => screen));
    if (changed != false) await widget.onReload();
  }

  Future<void> _onMore(Invoice inv, String v) async {
    switch (v) {
      case 'edit':
        await _open(AddInvoiceScreen(invoiceToEdit: inv), 'Edit Invoice');
        break;
      case 'duplicate':
        await _open(AddInvoiceScreen(duplicateFrom: inv), 'Add Invoice');
        break;
      case 'payments':
        await showPaymentHistoryDialog(context, inv);
        break;
      case 'preview':
        await PdfPreviewPopup.show(
          context,
          title: 'Invoice ${inv.invoiceNo}',
          fileName: 'Invoice_${inv.invoiceNo}.pdf',
          emailSubject: 'Invoice ${inv.invoiceNo}',
          build: () => InvoicePdfService.generate(inv),
        );
        break;
    }
  }

  Future<void> _import() async {
    final imported = await VyaparImportDialog.show(context, defaultBranch: _branch);
    if (!imported || !mounted) return;
    await widget.onReload();
    _setPeriod(_Period.all);
    _snack('Vyapar sales imported');
  }

  Future<void> _openAnalyze() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (_) => _AnalyzeSheet(
        rows: _rows.where((i) => !_isCancelled(i) && !_isCredit(i)).toList(),
        money: _money,
        party: _party,
        pay: _pay,
        dateOf: _dateOf,
        sortKey: _sortKey,
        asc: _asc,
        onSort: (k, a) => setState(() {
          _sortKey = k;
          _asc = a;
        }),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════
  //  UI
  // ═════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Container(
      color: kBg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _titleRow(),
        _card(child: _filterRow(), padding: const EdgeInsets.fromLTRB(14, 10, 14, 10)),
        _card(child: _summaryCard(), padding: const EdgeInsets.all(12)),
        Expanded(child: _card(child: _transactions(rows), padding: EdgeInsets.zero, bottom: 12)),
      ]),
    );
  }

  Widget _card({required Widget child, EdgeInsets padding = EdgeInsets.zero, double bottom = 8}) => Container(
    margin: EdgeInsets.fromLTRB(12, 0, 12, bottom),
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: kBorder),
    ),
    child: child,
  );

  Widget _titleRow() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
    child: Row(children: [
      const Expanded(
        child: Text('Sale Invoices', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kText)),
      ),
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
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
        onPressed: () => _open(const AddInvoiceScreen(), 'Add Invoice'),
        icon: const Icon(Icons.add_rounded, size: 18),
        label: const Text('Add Sale', style: TextStyle(fontWeight: FontWeight.w600)),
      ),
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

  Widget _menuPill<T>({
    required String label,
    required List<(T, String)> items,
    required ValueChanged<T> onSelected,
  }) =>
      PopupMenuButton<T>(
        color: Colors.white,
        tooltip: '',
        position: PopupMenuPosition.under,
        onSelected: onSelected,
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

  Widget _filterRow() {
    final users = <String>{
      for (final i in widget.invoices)
        if ((i.addedBy ?? '').trim().isNotEmpty) i.addedBy!.trim(),
    }.toList()
      ..sort();
    return Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      const Text('Filter by :', style: TextStyle(color: kText, fontWeight: FontWeight.w600, fontSize: 13.5)),
      _menuPill<_Period>(
        label: _period.label,
        items: [for (final p in _Period.values) (p, p.label)],
        onSelected: (p) => p == _Period.custom ? _pickRange() : _setPeriod(p),
      ),
      _pill(
        onTap: _pickRange,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.calendar_month_outlined, size: 16, color: kText),
          const SizedBox(width: 6),
          Text('${_d.format(_from)}   To   ${_d.format(_to)}',
              style: const TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w600)),
        ]),
      ),
      _menuPill<String>(
        label: _branch == null ? 'All Firms' : branchDisplayName(_branch),
        items: [
          ('', 'All Firms'),
          for (final e in kBranchOptions.entries)
            if (e.key != null) (e.key!, e.value),
        ],
        onSelected: (v) => setState(() => _branch = v.isEmpty ? null : v),
      ),
      _menuPill<String>(
        label: _user ?? 'All Users',
        items: [('', 'All Users'), for (final u in users) (u, u)],
        onSelected: (v) => setState(() => _user = v.isEmpty ? null : v),
      ),
    ]);
  }

  Widget _summaryCard() {
    final cur = _totals(_base());
    final prev = _previousPeriod();
    double? pct;
    if (prev != null) {
      final p = _totals(_base(from: prev.$1, to: prev.$2)).total;
      pct = p <= 0 ? (cur.total > 0 ? 100 : 0) : (cur.total - p) / p * 100;
    }
    final up = (pct ?? 0) >= 0;
    final badge = up ? kGreen : kRed;

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(minWidth: 300, maxWidth: 460),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: kBorder),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Total Sales Amount', style: TextStyle(color: kSub, fontSize: 13)),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(_money.format(cur.total),
                      style: const TextStyle(color: kText, fontSize: 22, fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
            if (pct != null)
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badge.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('${pct.abs().toStringAsFixed(pct.abs() >= 100 ? 0 : 1)}%',
                        style: TextStyle(color: badge, fontSize: 12, fontWeight: FontWeight.w700)),
                    Icon(up ? Icons.north_east_rounded : Icons.south_east_rounded, size: 14, color: badge),
                  ]),
                ),
                const SizedBox(height: 3),
                Text(prev!.$3, style: const TextStyle(color: kSub, fontSize: 10.5)),
              ]),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text.rich(TextSpan(children: [
              const TextSpan(text: 'Received: ', style: TextStyle(color: kSub, fontSize: 12.5)),
              TextSpan(
                  text: _money.format(cur.received),
                  style: const TextStyle(color: kText, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ])),
            Container(width: 1, height: 14, color: kBorder),
            Text.rich(TextSpan(children: [
              const TextSpan(text: 'Balance: ', style: TextStyle(color: kSub, fontSize: 12.5)),
              TextSpan(
                  text: _money.format(cur.balance),
                  style: TextStyle(
                      color: cur.balance > 0.01 ? kRed : kText, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ])),
            Container(width: 1, height: 14, color: kBorder),
            Text('${cur.count} invoices', style: const TextStyle(color: kSub, fontSize: 12.5)),
            if (cur.credits > 0) ...[
              Container(width: 1, height: 14, color: kBorder),
              Tooltip(
                message: 'Sale returns are subtracted from the totals, like Vyapar',
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                      text: 'Credit Notes (${cur.credits}): ',
                      style: const TextStyle(color: kSub, fontSize: 12.5)),
                  TextSpan(
                      text: '- ${_money.format(cur.credit)}',
                      style: const TextStyle(color: kAmber, fontSize: 12.5, fontWeight: FontWeight.w700)),
                ])),
              ),
            ],
          ]),
        ]),
      ),
    );
  }

  // ── Transactions table ─────────────────────────────────────────────────
  static const List<(String, double, bool)> _cols = [
    // label, flex, right-aligned
    ('Date', 1.1, false),
    ('Invoice no', 0.9, false),
    ('Party Name', 2.0, false),
    ('Transaction', 1.2, false),
    ('Payment Type', 1.5, false),
    ('Amount', 1.1, true),
    ('Balance', 1.0, true),
    ('Status', 0.9, false),
    ('Actions', 1.2, false),
  ];

  int _f(double flex) => (flex * 100).round();

  Widget _iconBtn(IconData icon, String tip, VoidCallback? onTap, {Color color = kSub}) => IconButton(
    tooltip: tip,
    visualDensity: VisualDensity.compact,
    onPressed: _busy ? null : onTap,
    icon: Icon(icon, size: 21, color: color),
  );

  Widget _transactions(List<Invoice> rows) {
    final t = _totals(rows);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: Row(children: [
          const Text('Transactions', style: TextStyle(color: kText, fontSize: 16, fontWeight: FontWeight.w700)),
          if (_hasColumnFilters) ...[
            const SizedBox(width: 10),
            ActionChip(
              visualDensity: VisualDensity.compact,
              backgroundColor: kPill,
              side: BorderSide.none,
              avatar: const Icon(Icons.filter_alt_off_rounded, size: 16, color: kBlue),
              label: const Text('Clear column filters', style: TextStyle(color: kBlue, fontSize: 12)),
              onPressed: _clearColumnFilters,
            ),
          ],
          const Spacer(),
          if (_showSearch)
            SizedBox(
              width: 240,
              height: 38,
              child: TextField(
                controller: _searchCtrl,
                focusNode: _searchFocus,
                style: const TextStyle(color: kText, fontSize: 13.5),
                cursorColor: kBlue,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Search invoice, party, item, serial…',
                  hintStyle: const TextStyle(color: kSub, fontSize: 13),
                  filled: true,
                  fillColor: Colors.white,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18, color: kSub),
                    onPressed: () => setState(() {
                      _searchCtrl.clear();
                      _showSearch = false;
                    }),
                  ),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: kBorder)),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: kBlue)),
                ),
              ),
            )
          else
            _iconBtn(Icons.search_rounded, 'Search', () {
              setState(() => _showSearch = true);
              WidgetsBinding.instance.addPostFrameCallback((_) => _searchFocus.requestFocus());
            }),
          _iconBtn(Icons.bar_chart_rounded, 'Sort / Analyze', _openAnalyze),
          Tooltip(
            message: 'Export to Excel',
            child: InkWell(
              onTap: _busy ? null : _exportExcel,
              borderRadius: BorderRadius.circular(4),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 6),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                decoration: BoxDecoration(color: const Color(0xFF1E9E48), borderRadius: BorderRadius.circular(4)),
                child: const Text('xls', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
          PopupMenuButton<bool>(
            tooltip: 'Print / Export PDF',
            enabled: !_busy,
            color: Colors.white,
            onSelected: (p) => _exportPdf(print: p),
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.print_outlined, size: 21, color: kSub),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: true,
                child: Row(children: [
                  Icon(Icons.print_outlined, size: 19, color: kText),
                  SizedBox(width: 10),
                  Text('Print', style: TextStyle(color: kText)),
                ]),
              ),
              PopupMenuItem(
                value: false,
                child: Row(children: [
                  Icon(Icons.picture_as_pdf_outlined, size: 19, color: kRed),
                  SizedBox(width: 10),
                  Text('Export PDF', style: TextStyle(color: kText)),
                ]),
              ),
            ],
          ),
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
                _headerRow(),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(
                      child: Text('No sale invoices for these filters', style: TextStyle(color: kSub)))
                      : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, i) => _dataRow(rows[i], i),
                  ),
                ),
                Container(
                  color: kHead,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: Row(children: [
                    Expanded(
                      flex: _f(_cols[0].$2 + _cols[1].$2 + _cols[2].$2 + _cols[3].$2 + _cols[4].$2),
                      child: Text('${rows.length} rows${t.credits > 0 ? '  ·  ${t.credits} credit notes (minus)' : ''}'
                          '${t.count + t.credits != rows.length ? '  ·  ${rows.length - t.count - t.credits} cancelled (not counted)' : ''}',
                          style: const TextStyle(color: kSub, fontSize: 12.5)),
                    ),
                    Expanded(
                      flex: _f(_cols[5].$2),
                      child: Text(_money.format(t.total),
                          textAlign: TextAlign.right,
                          style: const TextStyle(color: kText, fontWeight: FontWeight.w800, fontSize: 13)),
                    ),
                    Expanded(
                      flex: _f(_cols[6].$2),
                      child: Text(_money.format(t.balance),
                          textAlign: TextAlign.right,
                          style: const TextStyle(color: kText, fontWeight: FontWeight.w800, fontSize: 13)),
                    ),
                    Expanded(flex: _f(_cols[7].$2 + _cols[8].$2), child: const SizedBox()),
                  ]),
                ),
              ]),
            ),
          );
        }),
      ),
    ]);
  }

  // Header cell with the funnel / sort menu
  Widget _headerRow() {
    final pays = <String>{for (final i in _base()) _pay(i)}.toList()..sort();
    Widget cell(int idx) {
      final (label, flex, right) = _cols[idx];
      final active = switch (idx) {
        0 => _sortKey == 'date' && _asc,
        1 => _sortKey == 'no',
        2 => _sortKey == 'party' || _fParty.isNotEmpty,
        3 => _fTxn != null,
        4 => _fPay != null,
        5 => _sortKey == 'amount',
        6 => _sortKey == 'balance' || _fDueOnly,
        7 => _fStatus != null,
        _ => false,
      };
      final items = <(String, String)>[
        if (idx == 0) ...[('s:date:0', 'Newest first'), ('s:date:1', 'Oldest first')],
        if (idx == 1) ...[('s:no:1', 'Low to High'), ('s:no:0', 'High to Low')],
        if (idx == 2) ...[('s:party:1', 'A to Z'), ('s:party:0', 'Z to A'), ('party', 'Filter by name…')],
        if (idx == 3) ...[
          ('txn:', 'All'),
          ('txn:Sale', 'Sale'),
          ('txn:Credit Note', 'Credit Note'),
          ('txn:Sale [Cancelled]', 'Sale [Cancelled]'),
        ],
        if (idx == 4) ...[('pay:', 'All'), for (final p in pays) ('pay:$p', p)],
        if (idx == 5) ...[('s:amount:0', 'High to Low'), ('s:amount:1', 'Low to High')],
        if (idx == 6) ...[
          ('s:balance:0', 'High to Low'),
          ('s:balance:1', 'Low to High'),
          ('due', _fDueOnly ? 'Show all' : 'Only with balance'),
        ],
        if (idx == 7) ...[
          ('st:', 'All'),
          for (final s in ['Paid', 'Partial', 'Unpaid', 'Overdue', 'Cancelled']) ('st:$s', s),
        ],
      ];
      return Expanded(
        flex: _f(flex),
        child: Container(
          padding: const EdgeInsets.only(left: 8, right: 2),
          decoration: const BoxDecoration(border: Border(right: BorderSide(color: kBorder))),
          child: Row(children: [
            Expanded(
              child: Text(label,
                  textAlign: right ? TextAlign.right : TextAlign.left,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: kText, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
            if (items.isNotEmpty)
              PopupMenuButton<String>(
                tooltip: 'Filter / sort $label',
                color: Colors.white,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(maxHeight: 420),
                onSelected: _onHeaderMenu,
                itemBuilder: (_) => [
                  for (final it in items)
                    PopupMenuItem(
                      value: it.$1,
                      height: 38,
                      child: Text(it.$2, style: const TextStyle(color: kText, fontSize: 13)),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(active ? Icons.filter_alt_rounded : Icons.filter_alt_outlined,
                      size: 16, color: active ? kBlue : kSub),
                ),
              ),
          ]),
        ),
      );
    }

    return Container(
      height: 42,
      decoration: const BoxDecoration(
        color: kHead,
        border: Border(top: BorderSide(color: kBorder), bottom: BorderSide(color: kBorder)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(children: [for (var i = 0; i < _cols.length; i++) cell(i)]),
    );
  }

  Future<void> _onHeaderMenu(String v) async {
    if (v.startsWith('s:')) {
      final p = v.split(':');
      setState(() {
        _sortKey = p[1];
        _asc = p[2] == '1';
      });
    } else if (v.startsWith('txn:')) {
      setState(() => _fTxn = v.substring(4).isEmpty ? null : v.substring(4));
    } else if (v.startsWith('pay:')) {
      setState(() => _fPay = v.substring(4).isEmpty ? null : v.substring(4));
    } else if (v.startsWith('st:')) {
      setState(() => _fStatus = v.substring(3).isEmpty ? null : v.substring(3));
    } else if (v == 'due') {
      setState(() => _fDueOnly = !_fDueOnly);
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
            decoration: const InputDecoration(hintText: 'Party name contains…', hintStyle: TextStyle(color: kSub)),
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

  Widget _dataRow(Invoice inv, int idx) {
    final st = _status(inv);
    final cancelled = _isCancelled(inv);
    final d = _dateOf(inv);
    Widget txt(int col, String s, {Color color = kText, FontWeight w = FontWeight.w400}) => Expanded(
      flex: _f(_cols[col].$2),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(s,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: _cols[col].$3 ? TextAlign.right : TextAlign.left,
            style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: w,
                decoration: cancelled && col == 5 ? TextDecoration.lineThrough : null)),
      ),
    );
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: idx.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
        border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
      ),
      child: Row(children: [
        txt(0, d == null ? '-' : _dCell.format(d)),
        txt(1, inv.invoiceNo),
        txt(2, _party(inv)),
        txt(3, _txn(inv), color: cancelled ? kSub : (_isCredit(inv) ? kAmber : kText)),
        txt(4, _pay(inv)),
        txt(5, _amt(cancelled ? inv.displayAmount : _amount(inv))),
        txt(6, _amt(_balance(inv)), color: _balance(inv) > 0.01 ? kRed : kText),
        txt(7, st, color: _statusColor(st), w: FontWeight.w600),
        if (_isCredit(inv))
          Expanded(
            flex: _f(_cols[8].$2),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Text('Sale Return', style: TextStyle(color: kSub, fontSize: 12)),
            ),
          )
        else
        Expanded(
          flex: _f(_cols[8].$2),
          child: Row(children: [
            _iconBtn(Icons.print_outlined, 'Print invoice', () => _printInvoice(inv)),
            _iconBtn(Icons.reply_rounded, 'Share invoice', () => _shareInvoice(inv)),
            PopupMenuButton<String>(
              tooltip: 'More',
              color: Colors.white,
              icon: const Icon(Icons.more_vert_rounded, size: 20, color: kSub),
              onSelected: (v) => _onMore(inv, v),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('View/Edit', style: TextStyle(color: kText))),
                PopupMenuItem(value: 'payments', child: Text('Payment History', style: TextStyle(color: kText))),
                PopupMenuItem(value: 'duplicate', child: Text('Duplicate', style: TextStyle(color: kText))),
                PopupMenuItem(value: 'preview', child: Text('Preview PDF', style: TextStyle(color: kText))),
              ],
            ),
          ]),
        ),
      ]),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  Sort / Analyze sheet
// ═══════════════════════════════════════════════════════════════════════════
class _AnalyzeSheet extends StatefulWidget {
  final List<Invoice> rows;
  final NumberFormat money;
  final String Function(Invoice) party;
  final String Function(Invoice) pay;
  final DateTime? Function(Invoice) dateOf;
  final String sortKey;
  final bool asc;
  final void Function(String key, bool asc) onSort;

  const _AnalyzeSheet({
    required this.rows,
    required this.money,
    required this.party,
    required this.pay,
    required this.dateOf,
    required this.sortKey,
    required this.asc,
    required this.onSort,
  });

  @override
  State<_AnalyzeSheet> createState() => _AnalyzeSheetState();
}

class _AnalyzeSheetState extends State<_AnalyzeSheet> {
  static const Color kNavy = Color(0xFF0A1628);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);

  late String _key = widget.sortKey;
  late bool _asc = widget.asc;

  static const _sorts = <(String, bool, String)>[
    ('date', false, 'Date: Newest'),
    ('date', true, 'Date: Oldest'),
    ('amount', false, 'Amount: High to Low'),
    ('amount', true, 'Amount: Low to High'),
    ('balance', false, 'Balance: High to Low'),
    ('no', true, 'Invoice No'),
    ('party', true, 'Party A-Z'),
  ];

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Text(t, style: const TextStyle(color: kNavy, fontSize: 14, fontWeight: FontWeight.w800)),
  );

  Widget _bars(List<MapEntry<String, double>> rows, Color color) {
    if (rows.isEmpty) return const Text('No data', style: TextStyle(color: kSub));
    final max = rows.map((e) => e.value).fold<double>(0, (a, b) => b > a ? b : a);
    return Column(children: [
      for (final e in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            SizedBox(
              width: 160,
              child: Text(e.key,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: kText)),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: max <= 0 ? 0 : e.value / max,
                  minHeight: 10,
                  color: color,
                  backgroundColor: color.withValues(alpha: 0.12),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 120,
              child: Text(widget.money.format(e.value),
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kText)),
            ),
          ]),
        ),
    ]);
  }

  List<MapEntry<String, double>> _group(String Function(Invoice) key, {int? top, bool sortByValue = true}) {
    final m = <String, double>{};
    for (final i in widget.rows) {
      final k = key(i);
      m[k] = (m[k] ?? 0) + i.displayAmount;
    }
    final e = m.entries.toList();
    if (sortByValue) e.sort((a, b) => b.value.compareTo(a.value));
    return top == null ? e : e.take(top).toList();
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final total = rows.fold<double>(0, (s, i) => s + i.displayAmount);
    final bal = rows.fold<double>(0, (s, i) => s + i.balanceDue);
    final avg = rows.isEmpty ? 0.0 : total / rows.length;
    final monthFmt = DateFormat('MMM yyyy');
    final months = <DateTime, double>{};
    for (final i in rows) {
      final d = widget.dateOf(i);
      if (d == null) continue;
      final k = DateTime(d.year, d.month);
      months[k] = (months[k] ?? 0) + i.displayAmount;
    }
    final monthRows = (months.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
        .map((e) => MapEntry(monthFmt.format(e.key), e.value))
        .toList();

    Widget stat(String l, String v) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFF5F7FA),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE3E7EE)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l, style: const TextStyle(fontSize: 11.5, color: kSub, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(v, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kText)),
          ),
        ]),
      ),
    );

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
        children: [
          Center(
            child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2))),
          ),
          const SizedBox(height: 12),
          Row(children: [
            const Icon(Icons.bar_chart_rounded, color: kNavy),
            const SizedBox(width: 8),
            const Text('Sort & Analyze', style: TextStyle(color: kNavy, fontSize: 18, fontWeight: FontWeight.w800)),
            const Spacer(),
            IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.black54), onPressed: () => Navigator.pop(context)),
          ]),
          Text('${rows.length} sale invoices shown (cancelled not counted)',
              style: const TextStyle(fontSize: 12, color: kSub)),
          _title('Sort by'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final s in _sorts)
              ChoiceChip(
                label: Text(s.$3,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _key == s.$1 && _asc == s.$2 ? Colors.white : kText)),
                selected: _key == s.$1 && _asc == s.$2,
                selectedColor: kNavy,
                backgroundColor: Colors.grey.shade100,
                showCheckmark: false,
                onSelected: (_) {
                  setState(() {
                    _key = s.$1;
                    _asc = s.$2;
                  });
                  widget.onSort(s.$1, s.$2);
                },
              ),
          ]),
          _title('Summary'),
          Row(children: [
            stat('Invoices', '${rows.length}'),
            const SizedBox(width: 8),
            stat('Total Sales', widget.money.format(total)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            stat('Balance Due', widget.money.format(bal)),
            const SizedBox(width: 8),
            stat('Average Bill', widget.money.format(avg)),
          ]),
          _title('Sales by Month'),
          _bars(monthRows, const Color(0xFF2F6FE4)),
          _title('Sales by Payment Type'),
          _bars(_group(widget.pay), const Color(0xFF7B4FD6)),
          _title('Top 10 Customers'),
          _bars(_group(widget.party, top: 10), const Color(0xFF0E9F6E)),
        ],
      ),
    );
  }
}
