// lib/screens/reports/party_wise_profit_view.dart
//
// Reports → Details → "Party wise Profit & Loss" — Vyapar-style.
//
//   [This Year ⌄] [Between 01/01/2026 To 31/12/2026]          [Excel Report] [Print]
//   [All Parties ⌄]  [All Firms ⌄]   (App data | Vyapar (imported))  [Import from Vyapar]
//   [search]
//   # | PARTY NAME | PHONE NO. | TOTAL SALE AMOUNT | PROFIT (+) / LOSS (-)
//   Total Sale Amount: ₹ …                       Total Profit(+) / Loss(-): ₹ …
//
// App data = the Bill Wise Profit lines added up per party (same profit
// rule as Vyapar: total − items' GST − item cost).
// Vyapar (imported) = the last imported Vyapar Excel, shown as it is.

import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/screens/reports/bill_wise_profit_view.dart' show BillProfitRow;
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/vyapar_party_profit_service.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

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

class _PRow {
  final String party, phone;
  final double sale, profit;
  final int bills;
  const _PRow(this.party, this.phone, this.sale, this.profit, this.bills);
}

class PartyWiseProfitView extends StatefulWidget {
  final List<BillProfitRow> bills;

  /// lower-case party name → phone
  final Map<String, String> phones;
  final DateTime initialFrom;
  final DateTime initialTo;
  final String? initialBranch;

  const PartyWiseProfitView({
    super.key,
    required this.bills,
    required this.phones,
    required this.initialFrom,
    required this.initialTo,
    this.initialBranch,
  });

  @override
  State<PartyWiseProfitView> createState() => _PartyWiseProfitViewState();
}

class _PartyWiseProfitViewState extends State<PartyWiseProfitView> {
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
  String? _party; // null = All Parties
  final _search = TextEditingController();
  String _sort = 'none';
  bool _asc = true;
  bool _busy = false;

  VyPartyProfitSnapshot? _vy;
  bool _showVy = false;
  bool _loadingVy = true;

  @override
  void initState() {
    super.initState();
    VyaparPartyProfitService.load().then((v) {
      if (mounted) setState(() => _vy = v);
    }).catchError((_) {}).whenComplete(() {
      if (mounted) setState(() => _loadingVy = false);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static String _k(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  List<_PRow> get _all {
    if (_showVy && _vy != null) {
      return [for (final r in _vy!.rows) _PRow(r.party, r.phone, r.sale, r.profit, 0)];
    }
    final m = <String, List<double>>{};
    final names = <String, String>{};
    for (final b in widget.bills) {
      final x = _day(b.date);
      if (x.isBefore(_day(_from)) || x.isAfter(_day(_to))) continue;
      if (_branch != null && normalizeBranch(b.branch) != _branch) continue;
      final k = _k(b.party);
      names.putIfAbsent(k, () => b.party.trim().isEmpty ? '-' : b.party.trim());
      final v = m.putIfAbsent(k, () => [0, 0, 0]);
      v[0] += b.total;
      v[1] += b.profit;
      v[2] += 1;
    }
    return [
      for (final e in m.entries) _PRow(names[e.key]!, widget.phones[e.key] ?? '', e.value[0], e.value[1], e.value[2].toInt()),
    ];
  }

  List<_PRow> get _rows {
    final q = _search.text.trim().toLowerCase();
    final l = _all.where((r) {
      if (_party != null && _k(r.party) != _k(_party!)) return false;
      return q.isEmpty || r.party.toLowerCase().contains(q) || r.phone.contains(q);
    }).toList();
    if (_sort != 'none') {
      int cmp(_PRow a, _PRow b) => switch (_sort) {
        'party' => a.party.toLowerCase().compareTo(b.party.toLowerCase()),
        'sale' => a.sale.compareTo(b.sale),
        _ => a.profit.compareTo(b.profit),
      };
      l.sort((a, b) => _asc ? cmp(a, b) : cmp(b, a));
    } else if (!(_showVy && _vy != null)) {
      l.sort((a, b) => b.sale.compareTo(a.sale));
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

  // ── Import from Vyapar ──────────────────────────────────────────────────
  Future<void> _import() async {
    final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    if (res == null || res.files.isEmpty || res.files.single.bytes == null) return;
    VyPartyProfitSnapshot snap;
    try {
      snap = VyaparPartyProfitService.parse(res.files.single.bytes!, fileName: res.files.single.name);
    } catch (e) {
      _snack(e is FormatException ? e.message : 'Could not read the file: $e', error: true);
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Import Vyapar Party wise Profit & Loss?', style: TextStyle(color: kText, fontSize: 17)),
        content: Text(
          '${snap.period.isEmpty ? res.files.single.name : snap.period}\n'
              '${snap.rows.length} parties\n'
              'Total Sale Amount: ${_money.format(snap.totalSale)}\n'
              'Total Profit(+)/Loss(-): ${_money.format(snap.totalProfit)}\n\n'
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
      await VyaparPartyProfitService.save(snap);
      final saved = await VyaparPartyProfitService.load();
      setState(() {
        _vy = saved ?? snap;
        _showVy = true;
        _party = null;
      });
      _snack('Vyapar Party wise Profit & Loss imported (${snap.rows.length} parties)');
    }, 'Import failed');
  }

  String get _periodText => (_showVy && _vy != null)
      ? (_vy!.period.isEmpty ? 'Vyapar import' : '${_vy!.period} (Vyapar)')
      : '${_d.format(_from)} to ${_d.format(_to)}';
  String get _stem => 'PartyWiseProfitAndLoss_${DateFormat('dd_MM_yy').format(_from)}_to_${DateFormat('dd_MM_yy').format(_to)}';

  Future<void> _excel() => _run(() async {
    final rows = _rows;
    final book = xl.Excel.createExcel();
    final sh = book['Party Wise Profit and Loss'];
    final bold = xl.CellStyle(bold: true);
    xl.CellValue t(String s) => xl.TextCellValue(s);
    xl.CellValue n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
    sh.appendRow([t(_periodText)]);
    sh.appendRow([t('Party wise profit & loss report')]);
    sh.appendRow([t('Party Name:'), t(_party ?? 'All Parties')]);
    sh.appendRow([t('')]);
    const h = ['Sno.', 'Party Name', 'Phone Number', 'Total Sale Amount', 'Profit(+)/Loss(-)'];
    sh.appendRow([for (final c in h) t(c)]);
    for (var c = 0; c < h.length; c++) {
      sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 4)).cellStyle = bold;
    }
    double ts = 0, tp = 0;
    for (var i = 0; i < rows.length; i++) {
      ts += rows[i].sale;
      tp += rows[i].profit;
      sh.appendRow([xl.IntCellValue(i + 1), t(rows[i].party), t(rows[i].phone), n(rows[i].sale), n(rows[i].profit)]);
    }
    sh.appendRow([t('')]);
    sh.appendRow([t('Total'), null, null, n(ts), n(tp)]);
    sh.setColumnWidth(0, 8);
    sh.setColumnWidth(1, 32);
    for (var c = 2; c < 5; c++) {
      sh.setColumnWidth(c, 18);
    }
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    await ExcelExportService.download(book.encode() ?? <int>[], '$_stem.xlsx');
    _snack('Excel exported (${rows.length} parties)');
  }, 'Excel export failed');

  Future<void> _print() => _run(() async {
    final rows = _rows;
    final nf = NumberFormat('#,##,##0.00', 'en_IN');
    String rs(double v) => '${v < 0 ? '-' : ''}Rs. ${nf.format(v.abs())}';
    double ts = 0, tp = 0;
    for (final r in rows) {
      ts += r.sale;
      tp += r.profit;
    }
    const navy = PdfColor.fromInt(0xFF0A1628);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(26),
      build: (_) => [
        pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
        pw.Text('Party wise Profit & Loss', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
        pw.Text('$_periodText  ·  ${_party ?? 'All Parties'}', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: ['#', 'Party Name', 'Phone No.', 'Total Sale Amount', 'Profit (+) / Loss (-)'],
          data: [
            for (var i = 0; i < rows.length; i++)
              ['${i + 1}', rows[i].party, rows[i].phone, rs(rows[i].sale), rs(rows[i].profit)],
          ],
          headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: navy),
          cellStyle: const pw.TextStyle(fontSize: 8.5),
          oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
          cellAlignments: {3: pw.Alignment.centerRight, 4: pw.Alignment.centerRight},
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        ),
        pw.SizedBox(height: 10),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text('Total Sale Amount: ${rs(ts)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Text('Total Profit(+) / Loss(-): ${rs(tp)}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: tp < 0 ? PdfColors.red700 : PdfColors.green700)),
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
    double ts = 0, tp = 0;
    for (final r in rows) {
      ts += r.sale;
      tp += r.profit;
    }
    final vyMode = _showVy && _vy != null;
    final partyNames = (_all.map((r) => r.party).toSet().toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));

    Widget iconLabel(IconData i, String t, Color c, VoidCallback f) => InkWell(
      onTap: _busy ? null : f,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(i, color: c, size: 24),
          const SizedBox(height: 2),
          Text(t, style: const TextStyle(color: kText, fontSize: 10.5)),
        ]),
      ),
    );
    Widget box(Widget child) => Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: Colors.white, border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
      child: DropdownButtonHideUnderline(child: child),
    );
    Widget chip(String label, bool vy) {
      final sel = vyMode == vy;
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
          onSelected: disabled ? null : (_) => setState(() {
            _showVy = vy;
            _party = null;
          }),
        ),
      );
    }

    return Container(
      color: kBg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // ── top card: period, party, firm, source, export ────────────────
        Container(
          margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), border: Border.all(color: kBorder)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (vyMode)
                    Text(_periodText, style: const TextStyle(color: kText, fontSize: 17, fontWeight: FontWeight.w600))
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
                  ],
                ]),
              ),
              if (_busy)
                const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
              iconLabel(Icons.grid_on_rounded, 'Excel Report', const Color(0xFF1E9E48), _excel),
              iconLabel(Icons.print_outlined, 'Print', kText, _print),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(
                width: 200,
                child: box(DropdownButton<String>(
                  value: (_party != null && partyNames.contains(_party)) ? _party : '',
                  isExpanded: true,
                  menuMaxHeight: 420,
                  dropdownColor: Colors.white,
                  style: const TextStyle(color: kText, fontSize: 13),
                  iconEnabledColor: kText,
                  items: [
                    const DropdownMenuItem(value: '', child: Text('All Parties', style: TextStyle(color: kText))),
                    for (final p in partyNames)
                      DropdownMenuItem(value: p, child: Text(p, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kText))),
                  ],
                  onChanged: (v) => setState(() => _party = (v == null || v.isEmpty) ? null : v),
                )),
              ),
              if (!vyMode)
                box(DropdownButton<String>(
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
                )),
              const SizedBox(width: 6),
              chip('App data', false),
              chip(_loadingVy ? 'Vyapar …' : (_vy == null ? 'Vyapar (not imported)' : 'Vyapar (imported)'), true),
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
        // ── table card ────────────────────────────────────────────────────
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
                  Text('Total Sale Amount:  ${_money.format(ts)}', style: const TextStyle(color: kText, fontSize: 13.5)),
                  const Spacer(),
                  const Text('Total Profit(+) / Loss (-):  ', style: TextStyle(color: kText, fontSize: 13.5)),
                  Text(_money.format(tp),
                      style: TextStyle(color: tp < 0 ? kRed : kGreen, fontSize: 13.5, fontWeight: FontWeight.w700)),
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
    ('PARTY NAME', 30, false, 'party'),
    ('PHONE NO.', 20, true, ''),
    ('TOTAL SALE AMOUNT', 20, true, 'sale'),
    ('PROFIT (+) / LOSS (-)', 20, true, 'profit'),
  ];

  Widget _header() => Container(
    decoration: const BoxDecoration(color: kHead, border: Border(top: BorderSide(color: kBorder), bottom: BorderSide(color: kBorder))),
    padding: const EdgeInsets.symmetric(vertical: 11),
    child: Row(children: [
      for (final c in _cols)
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
                  child: Text(c.$1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: kSub, fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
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

  Widget _row(_PRow r, int i) {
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
    final p = r.profit;
    return Tooltip(
      message: r.bills > 0 ? '${r.party} · ${r.bills} bills' : r.party,
      waitDuration: const Duration(milliseconds: 600),
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: i.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
          border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
        ),
        child: Row(children: [
          cell(0, '${i + 1}', color: kSub),
          cell(1, r.party),
          cell(2, r.phone),
          cell(3, _money.format(r.sale)),
          cell(4, p.abs() < 0.005 ? '---' : _money.format(p), color: p < 0 ? kRed : (p > 0 ? kGreen : kSub)),
        ]),
      ),
    );
  }
}
