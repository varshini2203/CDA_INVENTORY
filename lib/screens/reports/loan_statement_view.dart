// lib/screens/reports/loan_statement_view.dart
//
// Vyapar-style Loan Statement (inside UploadedReportPanel, so the
// This Month · From–To · Add · Upload · Files · Excel · PDF · ⋮ toolbar stays):
//
//   ACCOUNT: [ HDFC Loan ▾ ]  ⋮ (Edit / Delete account)        [+ Add Loan A/C]
//   [Make Payment (EMI)] [Take More Loan] [Charges on Loan]
//   DATE | TYPE | Amount | Ending Balance | ⋮
//   (empty) No transactions to show
//   Loan Account Summary
//   Opening Balance: ₹ …                         Total Principal Paid: ₹ …
//   Balance Due: ₹ …                             Total Interest Paid: ₹ …

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/screens/reports/uploaded_report_panel.dart' show UrBody;
import 'package:cda_inventory/services/loan_service.dart';
import 'package:cda_inventory/services/uploaded_report_service.dart';

const _kText = Color(0xFF111827);
const _kSub = Color(0xFF4B5563);
const _kMute = Color(0xFF9CA3AF);
const _kBorder = Color(0xFFE3E7EE);
const _kHead = Color(0xFFF7F8FA);
const _kBlue = Color(0xFF1E88E5);
const _kRed = Color(0xFFE94D5F);
const _kGreen = Color(0xFF1E9E48);
const _kOrange = Color(0xFFE67E22);

final _money = NumberFormat('#,##,##0.00', 'en_IN');
final _df = DateFormat('dd/MM/yyyy');

class LoanFilter {
  String? accountId;

  /// Rows last shown (used by the Excel / PDF buttons).
  List<List<String>> lastRows = [];
}

class _Row {
  final DateTime date;
  final String type;
  final double amount;
  final double balance;
  final String detail;
  final LoanTxn? txn;
  final UrRow? up;
  const _Row(this.date, this.type, this.amount, this.balance, {this.detail = '', this.txn, this.up});
}

class LoanStatementView extends StatefulWidget {
  final DateTime from;
  final DateTime to;
  final LoanFilter filter;
  final UrBody body;
  const LoanStatementView({super.key, required this.from, required this.to, required this.filter, required this.body});

  static const headers = ['Date', 'Type', 'Amount', 'Ending Balance'];

  static ({List<String> headers, List<List<String>> rows}) export(LoanFilter f) => (headers: headers, rows: f.lastRows);

  @override
  State<LoanStatementView> createState() => _LoanStatementViewState();
}

class _LoanStatementViewState extends State<LoanStatementView> {
  List<LoanAccount> _accounts = [];
  List<LoanTxn> _txns = [];
  bool _loading = true;
  String? _error;

  LoanFilter get _f => widget.filter;
  LoanAccount? get _acc {
    for (final a in _accounts) {
      if (a.id == _f.accountId) return a;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _loadAccounts();
  }

  Future<void> _loadAccounts({String? select}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final a = await LoanService.accounts();
      _accounts = a;
      if (select != null) _f.accountId = select;
      if (_acc == null) _f.accountId = a.isEmpty ? null : a.first.id;
      await _loadTxns();
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadTxns() async {
    final id = _f.accountId;
    final t = id == null ? <LoanTxn>[] : await LoanService.transactions(id);
    if (mounted) setState(() => _txns = t);
  }

  void _snack(String m, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: error ? _kRed : _kGreen, behavior: SnackBarBehavior.floating));

  Future<DateTime?> _pick(DateTime initial) => showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2010),
    lastDate: DateTime(2100),
    builder: (ctx, child) => Theme(
      data: Theme.of(ctx).copyWith(
        colorScheme: const ColorScheme.light(primary: _kBlue, onPrimary: Colors.white, onSurface: _kText, surface: Colors.white),
      ),
      child: child!,
    ),
  );

  // ── Statement ───────────────────────────────────────────────────────────
  DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  ({List<_Row> rows, double opening, double due, double principal, double interest}) _statement() {
    final from = _day(widget.from), to = _day(widget.to);
    double bal = 0;
    for (final t in _txns) {
      if (_day(t.date).isBefore(from)) bal += t.effect;
    }
    final opening = bal;
    double principal = 0, interest = 0;
    final rows = <_Row>[];
    for (final t in _txns) {
      final d = _day(t.date);
      if (d.isBefore(from) || d.isAfter(to)) continue;
      bal += t.effect;
      if (t.type == LoanTxn.emi) {
        principal += t.principal;
        interest += t.interest;
      }
      rows.add(_Row(
        t.date,
        t.type,
        t.amount,
        bal,
        detail: t.type == LoanTxn.emi
            ? 'Principal ₹${_money.format(t.principal)} + Interest ₹${_money.format(t.interest)}'
            : (t.note.isNotEmpty ? t.note : (t.paidFrom.isNotEmpty ? t.paidFrom : '')),
        txn: t,
      ));
    }
    // uploaded rows (Vyapar loan statement export / rows added with + Add)
    final h = widget.body.headers;
    int col(List<String> keys) => h.indexWhere((x) => keys.any(x.toLowerCase().contains));
    final cDate = col(['date']), cType = col(['type']), cAmt = col(['amount']), cBal = col(['balance']);
    for (final u in widget.body.rows) {
      String c(int i) => (i < 0 || i >= u.cells.length) ? '' : u.cells[i].trim();
      DateTime? d;
      for (final f in ['dd/MM/yyyy', 'dd-MM-yyyy', 'yyyy-MM-dd']) {
        try {
          d = DateFormat(f).parseStrict(c(cDate));
          break;
        } catch (_) {}
      }
      rows.add(_Row(d ?? u.created ?? DateTime.now(), c(cType).isEmpty ? 'Uploaded' : c(cType),
          UploadedReportService.number(c(cAmt)) ?? 0, UploadedReportService.number(c(cBal)) ?? 0,
          up: u));
    }
    rows.sort((a, b) => a.date.compareTo(b.date));
    return (rows: rows, opening: opening, due: bal, principal: principal, interest: interest);
  }

  // ── Account dialog (Add / Edit) — same fields as Vyapar ─────────────────
  Future<void> _accountDialog([LoanAccount? old]) async {
    final name = TextEditingController(text: old?.name ?? '');
    final bank = TextEditingController(text: old?.lenderBank ?? '');
    final no = TextEditingController(text: old?.accountNumber ?? '');
    final desc = TextEditingController(text: old?.description ?? '');
    final bal = TextEditingController(text: old == null ? '' : _n(old.openingBalance));
    final rate = TextEditingController(text: old == null || old.interestRate == 0 ? '' : _n(old.interestRate));
    final term = TextEditingController(text: old == null || old.termMonths == 0 ? '' : '${old.termMonths}');
    final fee = TextEditingController(text: old == null || old.processingFee == 0 ? '' : _n(old.processingFee));
    var asOf = old?.balanceAsOf ?? DateTime.now();
    var recIn = old?.receivedIn ?? 'Cash';
    var feeFrom = old?.feePaidFrom ?? 'Cash';
    final numF = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];

    InputDecoration dec(String l, {String? suffix}) => InputDecoration(
      labelText: l,
      suffixText: suffix,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      border: const OutlineInputBorder(),
    );

    Widget pair(Widget a, Widget b) => Row(children: [Expanded(child: a), const SizedBox(width: 10), Expanded(child: b)]);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: Colors.white,
          titlePadding: const EdgeInsets.fromLTRB(22, 18, 12, 0),
          title: Row(children: [
            Expanded(
              child: Text(old == null ? 'Add Loan Account' : 'Edit Loan Account',
                  style: const TextStyle(color: _kText, fontWeight: FontWeight.w700, fontSize: 17)),
            ),
            IconButton(
              onPressed: () => Navigator.pop(ctx, false),
              icon: const CircleAvatar(
                  radius: 14, backgroundColor: Color(0xFFBDBDBD), child: Icon(Icons.close, size: 16, color: Colors.white)),
            ),
          ]),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(height: 10),
                pair(TextField(controller: name, decoration: dec('Account Name *')),
                    TextField(controller: bank, decoration: dec('Lender Bank'))),
                const SizedBox(height: 14),
                pair(TextField(controller: no, decoration: dec('Account Number')),
                    TextField(controller: desc, decoration: dec('Description'))),
                const SizedBox(height: 14),
                pair(
                  TextField(controller: bal, inputFormatters: numF, decoration: dec('Current Balance *')),
                  InkWell(
                    onTap: () async {
                      final d = await _pick(asOf);
                      if (d != null) setD(() => asOf = d);
                    },
                    child: InputDecorator(decoration: dec('Balance as of'), child: Text(_df.format(asOf))),
                  ),
                ),
                const SizedBox(height: 14),
                pair(
                  DropdownButtonFormField<String>(
                    initialValue: recIn,
                    dropdownColor: Colors.white,
                    decoration: dec('Loan received In'),
                    items: [for (final p in LoanService.paymentModes) DropdownMenuItem(value: p, child: Text(p))],
                    onChanged: (v) => setD(() => recIn = v ?? recIn),
                  ),
                  const SizedBox(),
                ),
                const SizedBox(height: 14),
                pair(TextField(controller: rate, inputFormatters: numF, decoration: dec('Interest Rate', suffix: '% per annum')),
                    TextField(
                        controller: term,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: dec('Term Duration(in Months)'))),
                const SizedBox(height: 14),
                pair(
                  TextField(controller: fee, inputFormatters: numF, decoration: dec('Processing Fee')),
                  DropdownButtonFormField<String>(
                    initialValue: feeFrom,
                    dropdownColor: Colors.white,
                    decoration: dec('Processing Fee Paid from'),
                    items: [for (final p in LoanService.paymentModes) DropdownMenuItem(value: p, child: Text(p))],
                    onChanged: (v) => setD(() => feeFrom = v ?? feeFrom),
                  ),
                ),
              ]),
            ),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: _kBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14)),
              onPressed: () {
                if (name.text.trim().isEmpty || (double.tryParse(bal.text.trim()) ?? -1) < 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Enter Account Name and Current Balance'), backgroundColor: _kRed));
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('SAVE', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
    final acc = LoanAccount(
      id: old?.id,
      name: name.text.trim(),
      lenderBank: bank.text.trim(),
      accountNumber: no.text.trim(),
      description: desc.text.trim(),
      openingBalance: double.tryParse(bal.text.trim()) ?? 0,
      balanceAsOf: asOf,
      receivedIn: recIn,
      interestRate: double.tryParse(rate.text.trim()) ?? 0,
      termMonths: int.tryParse(term.text.trim()) ?? 0,
      processingFee: double.tryParse(fee.text.trim()) ?? 0,
      feePaidFrom: feeFrom,
    );
    for (final c in [name, bank, no, desc, bal, rate, term, fee]) {
      c.dispose();
    }
    if (ok != true) return;
    try {
      if (old == null) {
        final id = await LoanService.addAccount(acc);
        _snack('Loan account added');
        await _loadAccounts(select: id);
      } else {
        await LoanService.updateAccount(acc);
        _snack('Loan account updated');
        await _loadAccounts(select: acc.id);
      }
    } catch (e) {
      _snack('Could not save: $e', error: true);
    }
  }

  Future<void> _deleteAccount(LoanAccount a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('Delete "${a.name}"?', style: const TextStyle(color: _kText, fontWeight: FontWeight.w700, fontSize: 17)),
        content: const Text('The loan account and all its transactions will be deleted.', style: TextStyle(color: _kText)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _kRed, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await LoanService.deleteAccount(a.id!);
      _f.accountId = null;
      _snack('Loan account deleted');
      await _loadAccounts();
    } catch (e) {
      _snack('Could not delete: $e', error: true);
    }
  }

  // ── Transaction dialog (EMI / more loan / charges) ──────────────────────
  Future<void> _txnDialog(String type, [LoanTxn? old]) async {
    final acc = _acc;
    if (acc == null) {
      _snack('Add a loan account first', error: true);
      return;
    }
    final p = TextEditingController(text: old == null ? '' : _n(old.principal));
    final i = TextEditingController(text: old == null || old.interest == 0 ? '' : _n(old.interest));
    final note = TextEditingController(text: old?.note ?? '');
    var date = old?.date ?? DateTime.now();
    var mode = old?.paidFrom ?? 'Cash';
    final isEmi = type == LoanTxn.emi;
    final numF = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];
    InputDecoration dec(String l) =>
        InputDecoration(labelText: l, isDense: true, border: const OutlineInputBorder());

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: Colors.white,
          title: Text('${old == null ? '' : 'Edit '}${type == LoanTxn.emi ? 'Make Payment (EMI)' : type} – ${acc.name}',
              style: const TextStyle(color: _kText, fontWeight: FontWeight.w700, fontSize: 17)),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              InkWell(
                onTap: () async {
                  final d = await _pick(date);
                  if (d != null) setD(() => date = d);
                },
                child: InputDecorator(
                  decoration: dec('Date').copyWith(suffixIcon: const Icon(Icons.calendar_month_outlined, size: 18)),
                  child: Text(_df.format(date)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(controller: p, inputFormatters: numF, decoration: dec(isEmi ? 'Principal Amount *' : 'Amount *')),
              if (isEmi) ...[
                const SizedBox(height: 12),
                TextField(controller: i, inputFormatters: numF, decoration: dec('Interest Amount')),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: LoanService.paymentModes.contains(mode) ? mode : 'Cash',
                dropdownColor: Colors.white,
                decoration: dec(type == LoanTxn.received ? 'Received In' : 'Paid From'),
                items: [for (final m in LoanService.paymentModes) DropdownMenuItem(value: m, child: Text(m))],
                onChanged: (v) => setD(() => mode = v ?? mode),
              ),
              const SizedBox(height: 12),
              TextField(controller: note, decoration: dec('Description')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _kBlue, foregroundColor: Colors.white),
              onPressed: () {
                if ((double.tryParse(p.text.trim()) ?? 0) <= 0) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Enter the amount'), backgroundColor: _kRed));
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final t = LoanTxn(
      id: old?.id,
      date: date,
      type: type,
      principal: double.tryParse(p.text.trim()) ?? 0,
      interest: isEmi ? (double.tryParse(i.text.trim()) ?? 0) : 0,
      paidFrom: mode,
      note: note.text.trim(),
    );
    for (final c in [p, i, note]) {
      c.dispose();
    }
    if (ok != true) return;
    try {
      if (old == null) {
        await LoanService.addTxn(acc.id!, t);
      } else {
        await LoanService.updateTxn(acc.id!, t);
      }
      _snack('Saved');
      await _loadTxns();
    } catch (e) {
      _snack('Could not save: $e', error: true);
    }
  }

  Future<void> _deleteTxn(LoanTxn t) async {
    final acc = _acc;
    if (acc == null || t.id == null) return;
    if (t.auto) {
      _snack('Opening / processing fee rows change from Edit account', error: true);
      return;
    }
    try {
      await LoanService.deleteTxn(acc.id!, t.id!);
      _snack('Deleted');
      await _loadTxns();
    } catch (e) {
      _snack('Could not delete: $e', error: true);
    }
  }

  String _n(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();

  // ── UI ──────────────────────────────────────────────────────────────────
  Widget _smallBtn(String t, IconData i, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(i, size: 16),
      label: Text(t, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
      style: OutlinedButton.styleFrom(
        foregroundColor: _kBlue,
        side: const BorderSide(color: Color(0xFFBBDEFB)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Text('Could not load: $_error', style: const TextStyle(color: _kRed)));

    final s = _statement();
    _f.lastRows = [
      for (final r in s.rows)
        [_df.format(r.date), r.type, r.amount.toStringAsFixed(2), r.balance.toStringAsFixed(2)]
    ];
    final acc = _acc;
    const head = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF374151));
    const cell = TextStyle(fontSize: 13, color: _kText);
    Widget c(Widget w, {bool divider = true}) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        decoration: BoxDecoration(border: divider ? const Border(right: BorderSide(color: _kBorder)) : null),
        child: w,
      ),
    );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('ACCOUNT:', style: TextStyle(fontSize: 12, color: _kBlue, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Container(
              width: 270,
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(border: Border.all(color: const Color(0xFFBDBDBD)), borderRadius: BorderRadius.circular(4)),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: acc?.id,
                  isExpanded: true,
                  hint: const Text('No loan account', style: TextStyle(fontSize: 13, color: _kMute)),
                  dropdownColor: Colors.white,
                  style: const TextStyle(fontSize: 13.5, color: _kText),
                  items: [for (final a in _accounts) DropdownMenuItem(value: a.id, child: Text(a.name))],
                  onChanged: (v) {
                    setState(() => _f.accountId = v);
                    _loadTxns();
                  },
                ),
              ),
            ),
          ]),
          if (acc != null)
            PopupMenuButton<String>(
              tooltip: 'Account options',
              color: Colors.white,
              icon: const Icon(Icons.more_vert_rounded, color: _kSub),
              onSelected: (v) => v == 'edit' ? _accountDialog(acc) : _deleteAccount(acc),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit Loan Account')),
                PopupMenuItem(value: 'delete', child: Text('Delete Loan Account', style: TextStyle(color: _kRed))),
              ],
            ),
          const Spacer(),
          ElevatedButton.icon(
            onPressed: () => _accountDialog(),
            style: ElevatedButton.styleFrom(
              backgroundColor: _kBlue,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            ),
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('Add Loan A/C', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          ),
        ]),
      ),
      if (acc != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Row(children: [
            _smallBtn('Make Payment (EMI)', Icons.payments_outlined, () => _txnDialog(LoanTxn.emi)),
            _smallBtn('Take More Loan', Icons.add_card_outlined, () => _txnDialog(LoanTxn.received)),
            _smallBtn('Charges on Loan', Icons.receipt_long_outlined, () => _txnDialog(LoanTxn.charges)),
            const Spacer(),
            if (acc.lenderBank.isNotEmpty || acc.interestRate > 0)
              Text(
                [
                  if (acc.lenderBank.isNotEmpty) acc.lenderBank,
                  if (acc.accountNumber.isNotEmpty) 'A/c ${acc.accountNumber}',
                  if (acc.interestRate > 0) '${_n(acc.interestRate)}% p.a.',
                  if (acc.termMonths > 0) '${acc.termMonths} months',
                ].join('  •  '),
                style: const TextStyle(fontSize: 12, color: _kSub),
              ),
          ]),
        ),
      Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        color: _kHead,
        child: Row(children: [
          c(const Text('DATE', style: head)),
          c(const Text('TYPE', style: head)),
          c(const Text('Amount', style: head)),
          c(const Text('Ending Balance', style: head), divider: false),
          const SizedBox(width: 44),
        ]),
      ),
      Expanded(
        child: s.rows.isEmpty
            ? Center(
          child: Text(_accounts.isEmpty ? 'No loan accounts yet – tap "+ Add Loan A/C"' : 'No transactions to show',
              style: const TextStyle(fontSize: 14, color: _kText)),
        )
            : ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: s.rows.length,
          itemBuilder: (_, i) {
            final r = s.rows[i];
            return Container(
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _kBorder))),
              child: Row(children: [
                c(Text(_df.format(r.date), style: cell)),
                c(Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [
                    Flexible(child: Text(r.type, style: cell.copyWith(fontWeight: FontWeight.w600))),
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
                  if (r.detail.isNotEmpty)
                    Text(r.detail, style: const TextStyle(fontSize: 11, color: _kSub)),
                ])),
                c(Text('₹ ${_money.format(r.amount)}',
                    style: cell.copyWith(color: r.type == LoanTxn.emi ? _kGreen : _kText))),
                c(Text('₹ ${_money.format(r.balance)}', style: cell.copyWith(fontWeight: FontWeight.w600)),
                    divider: false),
                SizedBox(
                  width: 44,
                  child: PopupMenuButton<String>(
                    tooltip: 'Edit / Delete',
                    color: Colors.white,
                    icon: const Icon(Icons.more_vert_rounded, size: 18, color: _kSub),
                    onSelected: (v) {
                      if (r.up != null) {
                        v == 'edit' ? widget.body.edit(r.up!) : widget.body.delete(r.up!);
                      } else if (r.txn != null) {
                        if (v == 'edit') {
                          r.txn!.auto ? _accountDialog(_acc) : _txnDialog(r.txn!.type, r.txn);
                        } else {
                          _deleteTxn(r.txn!);
                        }
                      }
                    },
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
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Loan Account Summary', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: _kText)),
          const SizedBox(height: 6),
          Row(children: [
            Text('Opening Balance: ₹ ${_money.format(s.opening)}', style: const TextStyle(fontSize: 13.5, color: _kText)),
            const Spacer(),
            Text('Total Principal Paid: ₹ ${_money.format(s.principal)}', style: const TextStyle(fontSize: 13.5, color: _kText)),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            Text('Balance Due: ₹ ${_money.format(s.due)}',
                style: const TextStyle(fontSize: 13.5, color: _kText, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text('Total Interest Paid: ₹ ${_money.format(s.interest)}', style: const TextStyle(fontSize: 13.5, color: _kText)),
          ]),
        ]),
      ),
    ]);
  }
}