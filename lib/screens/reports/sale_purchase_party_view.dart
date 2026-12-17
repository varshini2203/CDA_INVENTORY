// lib/screens/reports/sale_purchase_party_view.dart
//
// Reports → Details → "Sale Purchase By Party" — Vyapar-style.
//
//   [This Year ⌄] [Between 01/01/2026 To 31/12/2026] [All Firms ⌄]       [Excel Report] [Print]
//   (App data | Vyapar (imported)) [Import from Vyapar]
//   [search]
//   # | PARTY NAME | SALE AMOUNT | PURCHASE AMOUNT
//   Total Sale Amount: ₹ …                         Total Purchase Amount: ₹ …
//
// App data (like Vyapar): Sale = sale bills − credit notes / sale returns,
// Purchase = purchase bills − purchase returns (bill totals with GST).
// Click a party to see its bills. Vyapar (imported) = the last imported
// SalePurchaseReportByParty Excel, as it is.

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/screens/reports/all_parties_view.dart' show PartyListRow;
import 'package:cda_inventory/screens/reports/all_transactions_view.dart' show TxnRow;
import 'package:cda_inventory/screens/reports/party_details_page.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/vyapar_sale_import_service.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

class _Agg {
  final String party;
  double sale = 0, purchase = 0;
  _Agg(this.party);
}

class _VySnap {
  final List<_Agg> rows;
  final String fileName;
  final DateTime? importedAt;
  _VySnap(this.rows, this.fileName, this.importedAt);
}

DocumentReference<Map<String, dynamic>> _vyDocFor(bool byGroup) =>
    FirebaseFirestore.instance.collection('vyapar_reports').doc(byGroup ? 'sale_purchase_group' : 'sale_purchase_party');

_VySnap _parseVy(Uint8List bytes, String fileName, {bool byGroup = false}) {
  final book = VyaparSaleImportService.readSheets(bytes);
  if (book.isEmpty) throw const FormatException('Empty file.');
  final rows = book.values.first;
  final norm = VyaparSaleImportService.normName;
  final num = VyaparSaleImportService.parseNum;
  String cell(List<String> r, int i) => (i >= 0 && i < r.length) ? r[i].trim() : '';
  var head = -1;
  for (var i = 0; i < rows.length && i < 10; i++) {
    final h = rows[i].map(norm).toList();
    if (h.isNotEmpty && h.first == (byGroup ? 'group name' : 'party name') && h.contains('purchase amount')) {
      head = i;
      break;
    }
  }
  if (head < 0) {
    throw FormatException(byGroup
        ? '"Group Name | Sale Amount | Purchase Amount" header not found — choose the Vyapar Party Group Sale Purchase Excel.'
        : '"Party Name | Sale Amount | Purchase Amount" header not found.');
  }
  final out = <_Agg>[];
  for (final r in rows.skip(head + 1)) {
    final p = cell(r, 0);
    if (p.isEmpty || p.toLowerCase() == 'total') continue;
    out.add(_Agg(p)
      ..sale = num(cell(r, 1))
      ..purchase = num(cell(r, 2)));
  }
  if (out.isEmpty) throw FormatException(byGroup ? 'No groups found in this file.' : 'No parties found in this file.');
  return _VySnap(out, fileName, null);
}

enum _Period { thisMonth, lastMonth, thisQuarter, thisYear, lastYear, custom }

extension on _Period {
  String get label => switch (this) {
    _Period.thisMonth => 'This Month',
    _Period.lastMonth => 'Last Month',
    _Period.thisQuarter => 'This Quarter',
    _Period.thisYear => 'This Year',
    _Period.lastYear => 'Last Year',
    _Period.custom => 'Custom',
  };
}

class SalePurchasePartyView extends StatefulWidget {
  final List<TxnRow> txns;

  /// Party details (phone, address …) for the Parties page opened on click.
  final List<PartyListRow> parties;

  /// true = "Sale Purchase By Party Group" (Vyapar's party groups; this app
  /// has none, so every party is in "General", like Vyapar's default).
  final bool byGroup;
  final DateTime initialFrom;
  final DateTime initialTo;
  final String? initialBranch;
  const SalePurchasePartyView({
    super.key,
    required this.txns,
    this.parties = const [],
    this.byGroup = false,
    required this.initialFrom,
    required this.initialTo,
    this.initialBranch,
  });

  @override
  State<SalePurchasePartyView> createState() => _SalePurchasePartyViewState();
}

class _SalePurchasePartyViewState extends State<SalePurchasePartyView> {
  static const Color kBg = Color(0xFFF0F4F8);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF5F7FA);
  static const Color kGreen = Color(0xFF0E9F6E);
  static const Color kRed = Color(0xFFE5484D);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kPill = Color(0xFFE6F0FB);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  final _d = DateFormat('dd/MM/yyyy');
  late DateTime _from = widget.initialFrom;
  late DateTime _to = widget.initialTo;
  _Period _period = _Period.custom;
  late String? _branch = normalizeBranch(widget.initialBranch);
  final _search = TextEditingController();
  String _sort = 'none';
  bool _asc = true;
  bool _busy = false;
  _VySnap? _vy;
  bool _showVy = false;

  DocumentReference<Map<String, dynamic>> get _vyDoc => _vyDocFor(widget.byGroup);
  String get _nameLabel => widget.byGroup ? 'Group Name' : 'Party Name';
  String get _what => widget.byGroup ? 'groups' : 'parties';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final m = (await _vyDoc.get()).data();
      if (m == null || !mounted) return;
      final at = m['imported_at'];
      setState(() => _vy = _VySnap(
        [
          for (final x in (m['rows'] as List? ?? const []))
            if (x is Map)
              _Agg(x['party']?.toString() ?? '')
                ..sale = (x['sale'] as num?)?.toDouble() ?? 0
                ..purchase = (x['purchase'] as num?)?.toDouble() ?? 0,
        ],
        m['file_name']?.toString() ?? '',
        at is Timestamp ? at.toDate() : null,
      ));
    } catch (_) {}
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _vyMode => _showVy && _vy != null;
  static String _k(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  static double _saleOf(TxnRow t) => switch (t.type) {
    'Sale' => t.total,
    'Credit Note' || 'Sale Return' => -t.total,
    _ => 0,
  };
  static double _purOf(TxnRow t) => switch (t.type) {
    'Purchase' => t.total,
    'Purchase Return' => -t.total,
    _ => 0,
  };

  Iterable<TxnRow> get _period_ => widget.txns.where((t) {
    final x = _day(t.date);
    if (x.isBefore(_day(_from)) || x.isAfter(_day(_to))) return false;
    if (_saleOf(t) == 0 && _purOf(t) == 0 && !const {'Sale', 'Purchase'}.contains(t.type)) return false;
    return _branch == null || normalizeBranch(t.branch) == _branch;
  });

  List<_Agg> get _rows {
    List<_Agg> l;
    if (_vyMode) {
      l = List.of(_vy!.rows);
    } else {
      final m = <String, _Agg>{};
      for (final t in _period_) {
        final a = widget.byGroup
            ? m.putIfAbsent('general', () => _Agg('General'))
            : m.putIfAbsent(_k(t.party), () => _Agg(t.party.trim().isEmpty ? '-' : t.party.trim()));
        a.sale += _saleOf(t);
        a.purchase += _purOf(t);
      }
      l = m.values.toList();
    }
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty) l = l.where((a) => a.party.toLowerCase().contains(q)).toList();
    if (_sort != 'none') {
      int cmp(_Agg a, _Agg b) => switch (_sort) {
        'party' => a.party.toLowerCase().compareTo(b.party.toLowerCase()),
        'sale' => a.sale.compareTo(b.sale),
        _ => a.purchase.compareTo(b.purchase),
      };
      l.sort((a, b) => _asc ? cmp(a, b) : cmp(b, a));
    }
    return l;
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

  Future<void> _import() async {
    final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    if (res == null || res.files.isEmpty || res.files.single.bytes == null) return;
    _VySnap snap;
    try {
      snap = _parseVy(res.files.single.bytes!, res.files.single.name, byGroup: widget.byGroup);
    } catch (e) {
      _snack(e is FormatException ? e.message : 'Could not read the file: $e', error: true);
      return;
    }
    if (!mounted) return;
    final ts = snap.rows.fold(0.0, (s, r) => s + r.sale), tp = snap.rows.fold(0.0, (s, r) => s + r.purchase);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('Import Vyapar Sale Purchase By ${widget.byGroup ? 'Party Group' : 'Party'}?',
            style: const TextStyle(color: kText, fontSize: 17)),
        content: Text(
          '${snap.fileName}\n${snap.rows.length} $_what\n'
              'Total Sale Amount: ${_money.format(ts)}\nTotal Purchase Amount: ${_money.format(tp)}\n\n'
              'This replaces the last import. App data is not changed.',
          style: const TextStyle(color: kText, height: 1.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Import')),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await _vyDoc.set({
        'file_name': snap.fileName,
        'rows': [
          for (final r in snap.rows) {'party': r.party, 'sale': r.sale, 'purchase': r.purchase},
        ],
        'imported_at': FieldValue.serverTimestamp(),
      });
      setState(() {
        _vy = snap;
        _showVy = true;
      });
      await _load();
      _snack('Imported ${snap.rows.length} $_what from Vyapar');
    }, 'Import failed');
  }

  String get _title =>
      _vyMode ? 'Vyapar import${_vy!.fileName.isEmpty ? '' : ' (${_vy!.fileName})'}' : '${_d.format(_from)} to ${_d.format(_to)}';
  String get _stem => '${widget.byGroup ? 'PartyGroupSalePurchaseReport' : 'SalePurchaseReportByParty'}'
      '_${DateFormat('dd_MM_yy').format(_from)}_to_${DateFormat('dd_MM_yy').format(_to)}';

  Future<void> _excel() => _run(() async {
    final rows = _rows;
    final book = xl.Excel.createExcel();
    final sh = book[widget.byGroup ? 'Sale Purchase By Party Group' : 'Sale Purchase By Party'];
    xl.CellValue t(String s) => xl.TextCellValue(s);
    xl.CellValue n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
    sh.appendRow([t(_nameLabel), t('Sale Amount'), t('Purchase Amount')]);
    for (var c = 0; c < 3; c++) {
      sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = xl.CellStyle(bold: true);
    }
    sh.appendRow([t('')]);
    double a = 0, b = 0;
    for (final r in rows) {
      a += r.sale;
      b += r.purchase;
      sh.appendRow([t(r.party), n(r.sale), n(r.purchase)]);
    }
    sh.appendRow([t('')]);
    sh.appendRow([t('Total'), n(a), n(b)]);
    sh.setColumnWidth(0, 32);
    sh.setColumnWidth(1, 18);
    sh.setColumnWidth(2, 18);
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    await ExcelExportService.download(book.encode() ?? <int>[], '$_stem.xlsx');
    _snack('Excel exported (${rows.length} $_what)');
  }, 'Excel export failed');

  Future<void> _print() => _run(() async {
    final rows = _rows;
    final nf = NumberFormat('#,##,##0.00', 'en_IN');
    String rs(double v) => v.abs() < 0.005 ? '---' : '${v < 0 ? '-' : ''}Rs. ${nf.format(v.abs())}';
    double a = 0, b = 0;
    for (final r in rows) {
      a += r.sale;
      b += r.purchase;
    }
    const navy = PdfColor.fromInt(0xFF0A1628);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(26),
      build: (_) => [
        pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
        pw.Text(widget.byGroup ? 'Sale Purchase By Party Group' : 'Sale Purchase By Party',
            style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
        pw.Text(_title, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: ['#', _nameLabel, 'Sale Amount', 'Purchase Amount'],
          data: [
            for (var i = 0; i < rows.length; i++) ['${i + 1}', rows[i].party, rs(rows[i].sale), rs(rows[i].purchase)],
          ],
          headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: navy),
          cellStyle: const pw.TextStyle(fontSize: 8.5),
          oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
          cellAlignments: {2: pw.Alignment.centerRight, 3: pw.Alignment.centerRight},
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        ),
        pw.SizedBox(height: 10),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text('Total Sale Amount: Rs. ${nf.format(a)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.green700)),
          pw.Text('Total Purchase Amount: Rs. ${nf.format(b)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.red700)),
        ]),
      ],
    ));
    final Uint8List bytes = await doc.save();
    await Printing.layoutPdf(name: '$_stem.pdf', onLayout: (_) async => bytes);
  }, 'Print failed');

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    double a = 0, b = 0;
    for (final r in rows) {
      a += r.sale;
      b += r.purchase;
    }
    Widget iconLabel(IconData i, String t, Color col, VoidCallback f) => InkWell(
      onTap: _busy ? null : f,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(i, color: col, size: 24),
          const SizedBox(height: 2),
          Text(t, style: const TextStyle(color: kText, fontSize: 10.5)),
        ]),
      ),
    );
    Widget chip(String label, bool vy) {
      final sel = _vyMode == vy;
      final disabled = vy && _vy == null;
      return Padding(
        padding: const EdgeInsets.only(left: 8),
        child: ChoiceChip(
          label: Text(label,
              style: TextStyle(color: sel ? Colors.white : (disabled ? kSub : kText), fontSize: 12.5, fontWeight: FontWeight.w600)),
          selected: sel,
          selectedColor: kBlue,
          backgroundColor: kHead,
          disabledColor: kHead,
          side: const BorderSide(color: kBorder),
          showCheckmark: false,
          onSelected: disabled ? null : (_) => setState(() => _showVy = vy),
        ),
      );
    }

    return Container(
      color: kBg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), border: Border.all(color: kBorder)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (_vyMode)
                    Text(_title, style: const TextStyle(color: kText, fontSize: 16, fontWeight: FontWeight.w600))
                  else ...[
                    PopupMenuButton<_Period>(
                      color: Colors.white,
                      tooltip: '',
                      position: PopupMenuPosition.under,
                      onSelected: (p) => p == _Period.custom ? _pickRange() : _setPeriod(p),
                      itemBuilder: (_) => [
                        for (final p in _Period.values)
                          PopupMenuItem(value: p, child: Text(p.label, style: const TextStyle(color: kText))),
                      ],
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(_period.label, style: const TextStyle(color: kText, fontSize: 19, fontWeight: FontWeight.w600)),
                        const Icon(Icons.keyboard_arrow_down_rounded, color: kText),
                      ]),
                    ),
                    InkWell(
                      onTap: _pickRange,
                      child: Container(
                        height: 34,
                        decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Container(
                            color: const Color(0xFFA0A7B4),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: const Text('Between',
                                style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text('${_d.format(_from)}    To    ${_d.format(_to)}',
                                style: const TextStyle(color: kText, fontSize: 13)),
                          ),
                        ]),
                      ),
                    ),
                    Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _branch ?? '',
                          dropdownColor: Colors.white,
                          style: const TextStyle(color: kText, fontSize: 13),
                          iconEnabledColor: kText,
                          items: [
                            const DropdownMenuItem(value: '', child: Text('All Firms', style: TextStyle(color: kText))),
                            for (final e in kBranchOptions.entries)
                              if (e.key != null)
                                DropdownMenuItem(value: e.key!, child: Text(e.value, style: const TextStyle(color: kText))),
                          ],
                          onChanged: (v) => setState(() => _branch = (v == null || v.isEmpty) ? null : v),
                        ),
                      ),
                    ),
                  ],
                ]),
              ),
              if (_busy)
                const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
              iconLabel(Icons.grid_on_rounded, 'Excel Report', const Color(0xFF1E9E48), _excel),
              iconLabel(Icons.print_outlined, 'Print', kText, _print),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 4, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              chip('App data', false),
              chip(_vy == null ? 'Vyapar (not imported)' : 'Vyapar (imported)', true),
              const SizedBox(width: 6),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: kBlue,
                  backgroundColor: kPill,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
                onPressed: _busy ? null : _import,
                icon: const Icon(Icons.upload_file_rounded, size: 18),
                label: const Text('Import from Vyapar', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ]),
          ]),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), border: Border.all(color: kBorder)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    width: 220,
                    height: 34,
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(color: kText, fontSize: 13),
                      cursorColor: kBlue,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kSub),
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: kBorder)),
                        focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(3), borderSide: const BorderSide(color: kBlue)),
                      ),
                    ),
                  ),
                ),
              ),
              _header(),
              Expanded(
                child: rows.isEmpty
                    ? const Center(child: Text('No transactions to show', style: TextStyle(color: kSub)))
                    : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => _row(rows[i], i)),
              ),
              Container(
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(children: [
                  const Text('Total Sale Amount: ', style: TextStyle(color: kText, fontSize: 13.5)),
                  Text(_money.format(a), style: const TextStyle(color: kGreen, fontSize: 13.5, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  const Text('Total Purchase Amount: ', style: TextStyle(color: kText, fontSize: 13.5)),
                  Text(_money.format(b), style: const TextStyle(color: kRed, fontSize: 13.5, fontWeight: FontWeight.w700)),
                ]),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  static const _cols = [
    ('#', 5, false, ''),
    ('PARTY NAME', 36, false, 'party'),
    ('SALE AMOUNT', 25, true, 'sale'),
    ('PURCHASE AMOUNT', 25, true, 'purchase'),
  ];

  String _colLabel(int i) => (i == 1 && widget.byGroup) ? 'GROUP NAME' : _cols[i].$1;

  Widget _header() => Container(
    decoration: const BoxDecoration(color: kHead, border: Border(top: BorderSide(color: kBorder), bottom: BorderSide(color: kBorder))),
    padding: const EdgeInsets.symmetric(vertical: 11),
    child: Row(children: [
      for (final (i, c) in _cols.indexed)
        Expanded(
          flex: c.$2,
          child: InkWell(
            onTap: c.$4.isEmpty
                ? null
                : () => setState(() {
              if (_sort == c.$4) {
                _asc = !_asc;
              } else {
                _sort = c.$4;
                _asc = c.$4 == 'party';
              }
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Flexible(
                    child: Text(_colLabel(i),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: kSub, fontSize: 11.5, fontWeight: FontWeight.w700))),
                if (c.$4.isNotEmpty)
                  Icon(
                    _sort == c.$4 ? (_asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded) : Icons.filter_alt_outlined,
                    size: 14,
                    color: _sort == c.$4 ? kBlue : kSub,
                  ),
              ]),
            ),
          ),
        ),
    ]),
  );

  Widget _row(_Agg r, int i) {
    Widget cell(int k, String s, {Color color = kText}) => Expanded(
      flex: _cols[k].$2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Text(s,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: _cols[k].$3 ? TextAlign.right : TextAlign.left,
            style: TextStyle(color: color, fontSize: 13)),
      ),
    );
    return InkWell(
      // Click a party → Vyapar-style Parties page (details + transactions).
      onTap: widget.byGroup
          ? null
          : () => PartyDetailsPage.open(context, parties: widget.parties, txns: widget.txns, party: r.party),
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: i.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
          border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
        ),
        child: Row(children: [
          cell(0, '${i + 1}', color: kSub),
          cell(1, r.party),
          cell(2, r.sale.abs() < 0.005 ? '---' : _money.format(r.sale), color: r.sale.abs() < 0.005 ? kSub : kGreen),
          cell(3, r.purchase.abs() < 0.005 ? '---' : _money.format(r.purchase), color: r.purchase.abs() < 0.005 ? kSub : kRed),
        ]),
      ),
    );
  }
}
