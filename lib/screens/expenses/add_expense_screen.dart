// lib/screens/expenses/add_expense_screen.dart
//
// Vyapar-style "Add Expense" page:
//
//   Expense #1 tab
//   Expense   GST ⬤                                   Expense No  [ 1 ]
//   [Expense Category* ▾]  (+ Add Expense Category,    Date        [16/12/2026 📅]
//                           Petrol, Rent, Salary…)     Firm/Branch [CDA Admin ▾]
//   [Paid To (optional)]
//   # | ITEM | DESCRIPTION | QTY | PRICE/UNIT | (TAX %) | AMOUNT | 🗑
//   [ADD ROW]                               TOTAL   qty          amount
//   Payment Type [Cash ▾]  + Add Payment type          Shipping [   ]
//   [Description]                                       ☑ Round Off [  ]  Total [ ]
//   ───────────────────────────────────────────── [Share ▾]  [Save]

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/models/expense.dart';
import 'package:cda_inventory/services/current_user_service.dart';
import 'package:cda_inventory/services/expense_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

class AddExpenseScreen extends StatefulWidget {
  final Expense? existing;
  const AddExpenseScreen({super.key, this.existing});

  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _Line {
  final name = TextEditingController();
  final desc = TextEditingController();
  final qty = TextEditingController();
  final price = TextEditingController();
  double tax = 0;

  double get q => double.tryParse(qty.text.trim()) ?? 0;
  double get p => double.tryParse(price.text.trim()) ?? 0;
  double amount(bool gst) => q * p * (gst ? (1 + tax / 100) : 1);
  bool get isEmpty => name.text.trim().isEmpty && q == 0 && p == 0;

  void dispose() {
    name.dispose();
    desc.dispose();
    qty.dispose();
    price.dispose();
  }
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  static const Color kBg = Color(0xFFF2F3F5);
  static const Color kTab = Color(0xFFE9EBEE);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kGreen = Color(0xFF00A383);
  static const Color kBorder = Color(0xFFDDE1E7);
  static const Color kHead = Color(0xFFF7F8FA);
  static const Color kText = Color(0xFF111827);
  static const Color kSub = Color(0xFF4B5563);
  static const Color kMute = Color(0xFF9CA3AF);

  final _no = TextEditingController();
  final _paidTo = TextEditingController();
  final _notes = TextEditingController();
  final _shipping = TextEditingController();
  final _roundCtrl = TextEditingController();
  final List<_Line> _lines = [];

  bool _gst = false;
  String? _category;
  DateTime _date = DateTime.now();
  String _branch = kBranch1;
  String _payment = 'Cash';
  final List<String> _paymentTypes = ['Cash', 'Bank', 'UPI', 'Cheque'];
  bool _roundOff = true;
  bool _saving = false;
  List<ExpenseCategory> _cats = ExpenseService.defaults;

  bool get _isEdit => widget.existing?.id != null;
  final _df = DateFormat('dd/MM/yyyy');
  final _money = NumberFormat('#,##,##0.00', 'en_IN');

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _no.text = e.expenseNo;
      _paidTo.text = e.paidTo;
      _notes.text = e.notes;
      _shipping.text = e.shipping == 0 ? '' : _n(e.shipping);
      _gst = e.gst;
      _category = e.category.isEmpty ? null : e.category;
      _date = _parse(e.expenseDate) ?? e.createdAt ?? DateTime.now();
      _branch = normalizeBranch(e.branch) ?? kBranch1;
      _payment = e.paymentType.isEmpty ? 'Cash' : e.paymentType;
      if (!_paymentTypes.contains(_payment)) _paymentTypes.add(_payment);
      _roundOff = e.roundOff != 0 || e.items.isEmpty;
      if (e.items.isEmpty) {
        // old expense with only an amount
        final l = _Line()
          ..name.text = e.category
          ..qty.text = '1'
          ..price.text = _n(e.amount);
        _lines.add(l);
      } else {
        for (final i in e.items) {
          _lines.add(_Line()
            ..name.text = i.name
            ..desc.text = i.description
            ..qty.text = _n(i.qty)
            ..price.text = _n(i.price)
            ..tax = i.taxPercent);
        }
      }
    } else {
      ExpenseService.nextNo().then((n) {
        if (mounted && _no.text.trim().isEmpty) setState(() => _no.text = n);
      });
    }
    while (_lines.length < 2) {
      _lines.add(_Line());
    }
    ExpenseService.categories().then((c) {
      if (mounted) setState(() => _cats = c);
    });
  }

  @override
  void dispose() {
    for (final c in [_no, _paidTo, _notes, _shipping, _roundCtrl]) {
      c.dispose();
    }
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  static DateTime? _parse(String s) {
    for (final f in ['dd-MM-yyyy', 'dd/MM/yyyy', 'yyyy-MM-dd']) {
      try {
        return DateFormat(f).parseStrict(s.trim());
      } catch (_) {}
    }
    return DateTime.tryParse(s.trim());
  }

  String _n(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();

  // ── Totals ──────────────────────────────────────────────────────────────
  double get _qtyTotal => _lines.fold(0.0, (s, l) => s + l.q);
  double get _linesTotal => _lines.fold(0.0, (s, l) => s + l.amount(_gst));
  double get _ship => double.tryParse(_shipping.text.trim()) ?? 0;
  double get _beforeRound => _linesTotal + _ship;
  double get _round => _roundOff ? (_beforeRound.roundToDouble() - _beforeRound) : 0;
  double get _total => _beforeRound + _round;

  void _snack(String m, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));

  // ── Category ────────────────────────────────────────────────────────────
  Future<void> _addCategory() async {
    final name = TextEditingController();
    var type = ExpenseService.types.first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Add Expense Category', style: TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
          content: SizedBox(
            width: 380,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Expense Category', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: type,
                dropdownColor: Colors.white,
                decoration: const InputDecoration(labelText: 'Expense Type', border: OutlineInputBorder()),
                items: [for (final t in ExpenseService.types) DropdownMenuItem(value: t, child: Text(t))],
                onChanged: (v) => setD(() => type = v ?? type),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kBlue, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final n = name.text.trim();
    name.dispose();
    if (ok != true || n.isEmpty) return;
    try {
      await ExpenseService.addCategory(n, type);
      final c = await ExpenseService.categories();
      if (!mounted) return;
      setState(() {
        _cats = c;
        _category = n;
      });
    } catch (e) {
      _snack('Could not add category: $e', error: true);
    }
  }

  Widget _categoryField() => PopupMenuButton<String>(
    tooltip: 'Expense Category',
    color: Colors.white,
    offset: const Offset(0, 46),
    constraints: const BoxConstraints(minWidth: 340, maxHeight: 360),
    onSelected: (v) => v == '__add__' ? _addCategory() : setState(() => _category = v),
    itemBuilder: (_) => [
      const PopupMenuItem(
        value: '__add__',
        height: 38,
        child: Row(children: [
          Icon(Icons.add_circle_outline_rounded, size: 18, color: kBlue),
          SizedBox(width: 8),
          Text('Add Expense Category', style: TextStyle(color: kBlue, fontWeight: FontWeight.w600)),
        ]),
      ),
      for (final c in _cats)
        PopupMenuItem(
          value: c.name,
          height: 34,
          child: Text(c.name,
              style: TextStyle(color: kText, fontWeight: c.name == _category ? FontWeight.w700 : FontWeight.w500)),
        ),
    ],
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: 'Expense Category *',
        labelStyle: const TextStyle(color: kBlue),
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBlue)),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
        suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded, color: kText),
      ),
      child: Text(_category ?? '', style: const TextStyle(fontSize: 14, color: kText)),
    ),
  );

  // ── Save / Share ────────────────────────────────────────────────────────
  Expense? _build() {
    if (_category == null || _category!.trim().isEmpty) {
      _snack('Select an Expense Category', error: true);
      return null;
    }
    final items = [
      for (final l in _lines)
        if (!l.isEmpty)
          ExpenseItem(
            name: l.name.text.trim().isEmpty ? _category! : l.name.text.trim(),
            description: l.desc.text.trim(),
            qty: l.q == 0 ? 1 : l.q,
            price: l.p,
            taxPercent: _gst ? l.tax : 0,
          ),
    ];
    if (items.isEmpty || _total <= 0) {
      _snack('Add at least one item with a price', error: true);
      return null;
    }
    return Expense(
      id: widget.existing?.id,
      category: _category!,
      amount: double.parse(_total.toStringAsFixed(2)),
      paidTo: _paidTo.text.trim(),
      branch: _branch,
      expenseDate: DateFormat('dd-MM-yyyy').format(_date),
      notes: _notes.text.trim(),
      createdAt: widget.existing?.createdAt,
      expenseNo: _no.text.trim(),
      gst: _gst,
      items: items,
      paymentType: _payment,
      shipping: _ship,
      roundOff: double.parse(_round.toStringAsFixed(2)),
      createdBy: widget.existing?.createdBy.isNotEmpty == true ? widget.existing!.createdBy : CurrentUserService.nameSync,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final e = _build();
    if (e == null) return;
    setState(() => _saving = true);
    try {
      if (_isEdit) {
        await ExpenseService.update(e.id!, e);
      } else {
        await ExpenseService.add(e);
      }
      if (!mounted) return;
      _snack(_isEdit ? 'Expense updated' : 'Expense saved');
      Navigator.pop(context, true);
    } catch (err) {
      _snack('Could not save: $err', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _share() async {
    final e = _build();
    if (e == null) return;
    String rs(double v) => 'Rs. ${_money.format(v)}';
    final doc = pw.Document();
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('Expense', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Text('Chennai Drone Academy  |  ${branchDisplayName(e.branch)}'),
        pw.SizedBox(height: 10),
        pw.Text('Expense No: ${e.expenseNo}    Date: ${_df.format(_date)}'),
        pw.Text('Category: ${e.category}${e.paidTo.isEmpty ? '' : '    Paid To: ${e.paidTo}'}'),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headers: ['#', 'Item', 'Description', 'Qty', 'Price/Unit', if (e.gst) 'Tax %', 'Amount'],
          data: [
            for (var i = 0; i < e.items.length; i++)
              [
                '${i + 1}',
                e.items[i].name,
                e.items[i].description,
                _n(e.items[i].qty),
                rs(e.items[i].price),
                if (e.gst) '${_n(e.items[i].taxPercent)}%',
                rs(e.items[i].amount),
              ]
          ],
          cellStyle: const pw.TextStyle(fontSize: 10),
          headerStyle: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 10),
        if (e.shipping != 0) pw.Text('Shipping: ${rs(e.shipping)}'),
        if (e.roundOff != 0) pw.Text('Round Off: ${rs(e.roundOff)}'),
        pw.Text('Total: ${rs(e.amount)}', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.Text('Payment Type: ${e.paymentType}'),
        if (e.notes.isNotEmpty) pw.Padding(padding: const pw.EdgeInsets.only(top: 8), child: pw.Text(e.notes)),
      ]),
    ));
    try {
      await Printing.sharePdf(bytes: await doc.save(), filename: 'Expense_${e.expenseNo}.pdf');
    } catch (err) {
      _snack('Share failed: $err', error: true);
    }
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  InputDecoration _cellDec([String hint = '']) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: kMute, fontSize: 12.5),
    isDense: true,
    border: InputBorder.none,
    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
  );

  Widget _cell(Widget child, int flex, {bool last = false}) => Expanded(
    flex: flex,
    child: Container(
      decoration: BoxDecoration(border: last ? null : const Border(right: BorderSide(color: kBorder))),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final numFmt = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];
    const head = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF374151));
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Column(children: [
          // tab bar
          Container(
            color: kTab,
            padding: const EdgeInsets.fromLTRB(4, 6, 8, 0),
            child: Row(children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded, color: kSub, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(6))),
                child: Text(_isEdit ? 'Expense #${_no.text}' : 'Expense #1',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kText)),
              ),
            ]),
          ),
          // header
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
            child: Row(children: [
              const Text('Expense', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kText)),
              const SizedBox(width: 40),
              const Text('GST', style: TextStyle(fontSize: 13, color: kText, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Switch(value: _gst, activeThumbColor: kBlue, onChanged: (v) => setState(() => _gst = v)),
            ]),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(24, 20, 24, 24), children: [
              // category + right side
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 340,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _categoryField(),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _paidTo,
                      textCapitalization: TextCapitalization.words,
                      style: const TextStyle(fontSize: 14, color: kText),
                      decoration: InputDecoration(
                        labelText: 'Paid To (optional)',
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
                        enabledBorder:
                        OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBorder)),
                      ),
                    ),
                  ]),
                ),
                const Spacer(),
                SizedBox(
                  width: 300,
                  child: Column(children: [
                    _metaRow(
                      'Expense No',
                      TextField(
                        controller: _no,
                        textAlign: TextAlign.left,
                        style: const TextStyle(fontSize: 14, color: kText),
                        decoration: const InputDecoration(isDense: true, border: UnderlineInputBorder()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _metaRow(
                      'Date',
                      InkWell(
                        onTap: () async {
                          final d = await showDatePicker(
                            context: context,
                            initialDate: _date,
                            firstDate: DateTime(2015),
                            lastDate: DateTime(2100),
                            builder: (ctx, child) => Theme(
                              data: Theme.of(ctx).copyWith(
                                colorScheme: const ColorScheme.light(
                                    primary: kBlue, onPrimary: Colors.white, onSurface: kText, surface: Colors.white),
                              ),
                              child: child!,
                            ),
                          );
                          if (d != null) setState(() => _date = d);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(children: [
                            Text(_df.format(_date), style: const TextStyle(fontSize: 14, color: kText)),
                            const Spacer(),
                            const Icon(Icons.calendar_month_outlined, size: 18, color: kBlue),
                          ]),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _metaRow(
                      'Firm / Branch',
                      DropdownButton<String>(
                        value: _branch,
                        isExpanded: true,
                        dropdownColor: Colors.white,
                        underline: const SizedBox(),
                        style: const TextStyle(fontSize: 14, color: kText),
                        items: [
                          for (final b in const [kBranch1, kBranch2])
                            DropdownMenuItem(value: b, child: Text(branchDisplayName(b))),
                        ],
                        onChanged: (v) => setState(() => _branch = v ?? _branch),
                      ),
                    ),
                  ]),
                ),
              ]),
              const SizedBox(height: 22),
              // items table
              Container(
                decoration: BoxDecoration(color: Colors.white, border: Border.all(color: kBorder)),
                child: Column(children: [
                  Container(
                    color: kHead,
                    child: Row(children: [
                      _cell(const Padding(padding: EdgeInsets.all(12), child: Text('#', style: head)), 1),
                      _cell(const Padding(padding: EdgeInsets.all(12), child: Text('ITEM', style: head)), 7),
                      _cell(const Padding(padding: EdgeInsets.all(12), child: Text('DESCRIPTION', style: head)), 3),
                      _cell(const Padding(padding: EdgeInsets.all(12), child: Text('QTY', style: head)), 2),
                      _cell(
                          const Padding(
                              padding: EdgeInsets.all(12), child: Text('PRICE/UNIT', textAlign: TextAlign.center, style: head)),
                          3),
                      if (_gst) _cell(const Padding(padding: EdgeInsets.all(12), child: Text('TAX %', style: head)), 2),
                      _cell(const Padding(padding: EdgeInsets.all(12), child: Text('AMOUNT', style: head)), 3),
                      const SizedBox(width: 40),
                    ]),
                  ),
                  for (var i = 0; i < _lines.length; i++)
                    Container(
                      color: i.isEven ? const Color(0xFFF7F8FA) : Colors.white,
                      child: Row(children: [
                        _cell(
                            Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text('${i + 1}', textAlign: TextAlign.center, style: const TextStyle(color: kSub))),
                            1),
                        _cell(
                            TextField(
                                controller: _lines[i].name,
                                style: const TextStyle(fontSize: 13.5, color: kText),
                                decoration: _cellDec(),
                                onChanged: (_) => setState(() {})),
                            7),
                        _cell(
                            TextField(
                                controller: _lines[i].desc,
                                style: const TextStyle(fontSize: 13.5, color: kText),
                                decoration: _cellDec()),
                            3),
                        _cell(
                            TextField(
                                controller: _lines[i].qty,
                                inputFormatters: numFmt,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                style: const TextStyle(fontSize: 13.5, color: kText),
                                decoration: _cellDec(),
                                onChanged: (_) => setState(() {})),
                            2),
                        _cell(
                            TextField(
                                controller: _lines[i].price,
                                inputFormatters: numFmt,
                                textAlign: TextAlign.right,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                style: const TextStyle(fontSize: 13.5, color: kText),
                                decoration: _cellDec(),
                                onChanged: (_) => setState(() {})),
                            3),
                        if (_gst)
                          _cell(
                            DropdownButton<double>(
                              value: _lines[i].tax,
                              isExpanded: true,
                              underline: const SizedBox(),
                              dropdownColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              style: const TextStyle(fontSize: 13, color: kText),
                              items: [
                                for (final t in const [0.0, 5.0, 12.0, 18.0, 28.0])
                                  DropdownMenuItem(value: t, child: Text(t == 0 ? 'None' : 'GST ${t.toStringAsFixed(0)}%')),
                              ],
                              onChanged: (v) => setState(() => _lines[i].tax = v ?? 0),
                            ),
                            2,
                          ),
                        _cell(
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(_lines[i].isEmpty ? '' : _money.format(_lines[i].amount(_gst)),
                                  textAlign: TextAlign.right, style: const TextStyle(fontSize: 13.5, color: kText)),
                            ),
                            3),
                        SizedBox(
                          width: 40,
                          child: IconButton(
                            tooltip: 'Remove row',
                            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: kMute),
                            onPressed: () => setState(() {
                              if (_lines.length > 1) {
                                _lines.removeAt(i).dispose();
                              } else {
                                _lines[i].dispose();
                                _lines[i] = _Line();
                              }
                            }),
                          ),
                        ),
                      ]),
                    ),
                  Container(
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
                    child: Row(children: [
                      Expanded(
                        flex: 8,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(60, 8, 12, 8),
                          child: Row(children: [
                            OutlinedButton(
                              onPressed: () => setState(() => _lines.add(_Line())),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: kBlue,
                                side: const BorderSide(color: kBlue),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                              ),
                              child: const Text('ADD ROW', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                            const Spacer(),
                            const Text('TOTAL', style: TextStyle(fontWeight: FontWeight.w700, color: kText)),
                          ]),
                        ),
                      ),
                      const Expanded(flex: 3, child: SizedBox()),
                      Expanded(
                        flex: 2,
                        child: Text(_n(_qtyTotal),
                            textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, color: kText)),
                      ),
                      Expanded(flex: _gst ? 5 : 3, child: const SizedBox()),
                      Expanded(
                        flex: 3,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Text(_money.format(_linesTotal),
                              textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, color: kText)),
                        ),
                      ),
                      const SizedBox(width: 40),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 22),
              // payment + totals
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 300,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    DropdownButtonFormField<String>(
                      key: ValueKey(_paymentTypes.length),
                      initialValue: _payment,
                      dropdownColor: Colors.white,
                      decoration: InputDecoration(
                        labelText: 'Payment Type',
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
                      ),
                      items: [for (final p in _paymentTypes) DropdownMenuItem(value: p, child: Text(p))],
                      onChanged: (v) => setState(() => _payment = v ?? _payment),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final c = TextEditingController();
                        final v = await showDialog<String>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            backgroundColor: Colors.white,
                            title: const Text('Add Payment type'),
                            content: TextField(
                                controller: c,
                                autofocus: true,
                                decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Name')),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                              ElevatedButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Add')),
                            ],
                          ),
                        );
                        c.dispose();
                        if (v != null && v.isNotEmpty) {
                          setState(() {
                            if (!_paymentTypes.contains(v)) _paymentTypes.add(v);
                            _payment = v;
                          });
                        }
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add Payment type'),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _notes,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: 'Description',
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
                      ),
                    ),
                  ]),
                ),
                const Spacer(),
                SizedBox(
                  width: 420,
                  child: Column(children: [
                    Row(children: [
                      const Expanded(child: Text('Shipping', style: TextStyle(fontSize: 14, color: kText))),
                      SizedBox(
                        width: 160,
                        child: TextField(
                          controller: _shipping,
                          inputFormatters: numFmt,
                          textAlign: TextAlign.right,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 80,
                        child: Text(_money.format(_ship), textAlign: TextAlign.right, style: const TextStyle(color: kText)),
                      ),
                    ]),
                    const SizedBox(height: 14),
                    Row(children: [
                      Checkbox(value: _roundOff, activeColor: kBlue, onChanged: (v) => setState(() => _roundOff = v ?? false)),
                      const Text('Round Off', style: TextStyle(fontSize: 12.5, color: kSub)),
                      const SizedBox(width: 8),
                      Container(
                        width: 60,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                        decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
                        child: Text(_round.toStringAsFixed(2), style: const TextStyle(fontSize: 12.5, color: kText)),
                      ),
                      const Spacer(),
                      const Text('Total', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kText)),
                      const SizedBox(width: 12),
                      Container(
                        width: 180,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                            color: Colors.white, border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
                        child: Text(_money.format(_total),
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kText)),
                      ),
                    ]),
                  ]),
                ),
              ]),
            ]),
          ),
          // bottom bar
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: kBorder))),
            child: Row(children: [
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _share,
                icon: const Icon(Icons.share_outlined, size: 18),
                label: const Text('Share'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: kBlue,
                  side: const BorderSide(color: kBlue),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                ),
              ),
              const SizedBox(width: 16),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: kBlue,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 46, vertical: 17),
                ),
                child: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Save', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _metaRow(String label, Widget field) => Row(children: [
    SizedBox(width: 100, child: Text(label, textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, color: kSub))),
    const SizedBox(width: 16),
    Expanded(child: field),
  ]);
}