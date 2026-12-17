// lib/screens/reports/party_item_view.dart
//
// Reports → Details → "Party Report By Item" — Vyapar-style.
//
//   [This Month ⌄] [Between 01/12/2026 To 31/12/2026] [All Firms ⌄]          [Excel Report] [Print]
//   [All Categories ⌄] [All Items ⌄]   (App data | Vyapar (imported)) [Import from Vyapar]
//   [search]
//   # | PARTY NAME | SALE QUANTITY | SALE AMOUNT | PURCHASE QUANTITY | PURCHASE AMOUNT
//   Total: …
//
// App data: every sale / purchase item line (amount with GST, shipping not
// included — like Vyapar). Credit notes / sale returns are minus on the
// sale side, purchase returns minus on the purchase side. Click a party to
// see its items.
// Vyapar (imported): the last imported PartyReportByItem Excel, as it is.

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/vyapar_sale_import_service.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

/// One item line of a sale / purchase / return.
class PartyItemLine {
  final DateTime date;
  final String party;
  final String item;
  final String category;
  final bool isSale;
  final double qty; // minus for returns
  final double amount; // with GST; minus for returns
  final String? branch;
  const PartyItemLine({
    required this.date,
    required this.party,
    required this.item,
    required this.category,
    required this.isSale,
    required this.qty,
    required this.amount,
    this.branch,
  });
}

class _Agg {
  final String party;
  double sq = 0, sa = 0, pq = 0, pa = 0;
  _Agg(this.party);
}

// ── Vyapar snapshot ───────────────────────────────────────────────────────
class _VySnap {
  final String period, category, item, fileName;
  final List<_Agg> rows;
  final DateTime? importedAt;
  _VySnap(this.period, this.category, this.item, this.rows, this.fileName, this.importedAt);
}

DocumentReference<Map<String, dynamic>> get _vyDoc =>
    FirebaseFirestore.instance.collection('vyapar_reports').doc('party_item');

_VySnap _parseVy(Uint8List bytes, String fileName) {
  final book = VyaparSaleImportService.readSheets(bytes);
  if (book.isEmpty) throw const FormatException('Empty file.');
  final rows = book.values.first;
  final norm = VyaparSaleImportService.normName;
  final num = VyaparSaleImportService.parseNum;
  String cell(List<String> r, int i) => (i >= 0 && i < r.length) ? r[i].trim() : '';
  var period = '', cat = 'All Categories', item = 'All Items';
  var head = -1;
  for (var i = 0; i < rows.length && i < 15; i++) {
    final a = norm(cell(rows[i], 0));
    if (a == 'date range') period = '${cell(rows[i], 1)} to ${cell(rows[i], 2)}';
    if (a == 'item category') cat = cell(rows[i], 1);
    if (a == 'item name') item = cell(rows[i], 1);
    if (a == 'party name') {
      head = i;
      break;
    }
  }
  if (head < 0) throw const FormatException('"Party Name" header not found — choose the Vyapar Party Report By Item Excel.');
  final out = <_Agg>[];
  for (final r in rows.skip(head + 1)) {
    final p = cell(r, 0);
    if (p.isEmpty || p.toLowerCase() == 'total') continue;
    out.add(_Agg(p)
      ..sq = num(cell(r, 1))
      ..sa = num(cell(r, 2))
      ..pq = num(cell(r, 3))
      ..pa = num(cell(r, 4)));
  }
  if (out.isEmpty) throw const FormatException('No parties found in this file.');
  return _VySnap(period, cat, item, out, fileName, null);
}

Future<void> _saveVy(_VySnap s) => _vyDoc.set({
  'period': s.period,
  'category': s.category,
  'item': s.item,
  'file_name': s.fileName,
  'rows': [
    for (final r in s.rows) {'party': r.party, 'sq': r.sq, 'sa': r.sa, 'pq': r.pq, 'pa': r.pa},
  ],
  'imported_at': FieldValue.serverTimestamp(),
});

Future<_VySnap?> _loadVy() async {
  final m = (await _vyDoc.get()).data();
  if (m == null) return null;
  double d(Object? v) => (v as num?)?.toDouble() ?? 0;
  final at = m['imported_at'];
  return _VySnap(
    m['period']?.toString() ?? '',
    m['category']?.toString() ?? 'All Categories',
    m['item']?.toString() ?? 'All Items',
    [
      for (final x in (m['rows'] as List? ?? const []))
        if (x is Map)
          _Agg(x['party']?.toString() ?? '')
            ..sq = d(x['sq'])
            ..sa = d(x['sa'])
            ..pq = d(x['pq'])
            ..pa = d(x['pa']),
    ],
    m['file_name']?.toString() ?? '',
    at is Timestamp ? at.toDate() : null,
  );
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

class PartyItemView extends StatefulWidget {
  final List<PartyItemLine> lines;
  final DateTime initialFrom;
  final DateTime initialTo;
  final String? initialBranch;
  const PartyItemView({
    super.key,
    required this.lines,
    required this.initialFrom,
    required this.initialTo,
    this.initialBranch,
  });

  @override
  State<PartyItemView> createState() => _PartyItemViewState();
}

class _PartyItemViewState extends State<PartyItemView> {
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
  String? _category;
  String? _item;
  final _search = TextEditingController();
  String _sort = 'none';
  bool _asc = true;
  bool _busy = false;
  _VySnap? _vy;
  bool _showVy = false;

  @override
  void initState() {
    super.initState();
    _loadVy().then((v) {
      if (mounted) setState(() => _vy = v);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _vyMode => _showVy && _vy != null;
  static String _k(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  Iterable<PartyItemLine> get _inPeriod => widget.lines.where((l) {
    final x = _day(l.date);
    if (x.isBefore(_day(_from)) || x.isAfter(_day(_to))) return false;
    return _branch == null || normalizeBranch(l.branch) == _branch;
  });

  Iterable<PartyItemLine> get _filtered => _inPeriod.where((l) =>
  (_category == null || l.category == _category) && (_item == null || _k(l.item) == _k(_item!)));

  List<_Agg> get _rows {
    List<_Agg> l;
    if (_vyMode) {
      l = List.of(_vy!.rows);
    } else {
      final m = <String, _Agg>{};
      for (final x in _filtered) {
        final a = m.putIfAbsent(_k(x.party), () => _Agg(x.party.trim().isEmpty ? '-' : x.party.trim()));
        if (x.isSale) {
          a.sq += x.qty;
          a.sa += x.amount;
        } else {
          a.pq += x.qty;
          a.pa += x.amount;
        }
      }
      l = m.values.toList();
    }
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty) l = l.where((a) => a.party.toLowerCase().contains(q)).toList();
    if (_sort != 'none') {
      int cmp(_Agg a, _Agg b) => switch (_sort) {
        'party' => a.party.toLowerCase().compareTo(b.party.toLowerCase()),
        'sq' => a.sq.compareTo(b.sq),
        'sa' => a.sa.compareTo(b.sa),
        'pq' => a.pq.compareTo(b.pq),
        _ => a.pa.compareTo(b.pa),
      };
      l.sort((a, b) => _asc ? cmp(a, b) : cmp(b, a));
    }
    return l;
  }

  String _q(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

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
      snap = _parseVy(res.files.single.bytes!, res.files.single.name);
    } catch (e) {
      _snack(e is FormatException ? e.message : 'Could not read the file: $e', error: true);
      return;
    }
    if (!mounted) return;
    final ts = snap.rows.fold(0.0, (s, r) => s + r.sa), tp = snap.rows.fold(0.0, (s, r) => s + r.pa);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Import Vyapar Party Report By Item?', style: TextStyle(color: kText, fontSize: 17)),
        content: Text(
          '${snap.period}\n${snap.category} · ${snap.item}\n${snap.rows.length} parties\n'
              'Sale Amount: ${_money.format(ts)}\nPurchase Amount: ${_money.format(tp)}\n\n'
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
      await _saveVy(snap);
      final saved = await _loadVy();
      setState(() {
        _vy = saved ?? snap;
        _showVy = true;
      });
      _snack('Imported ${snap.rows.length} parties from Vyapar');
    }, 'Import failed');
  }

  String get _title => _vyMode
      ? '${_vy!.period} · ${_vy!.category} · ${_vy!.item} (Vyapar)'
      : '${_d.format(_from)} to ${_d.format(_to)} · ${_category ?? 'All Categories'} · ${_item ?? 'All Items'}';
  String get _stem => 'PartyReportByItem_${DateFormat('dd_MM_yy').format(_from)}_to_${DateFormat('dd_MM_yy').format(_to)}';

  Future<void> _excel() => _run(() async {
    final rows = _rows;
    final book = xl.Excel.createExcel();
    final sh = book['Party Report By Item'];
    xl.CellValue t(String s) => xl.TextCellValue(s);
    xl.CellValue n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
    sh.appendRow([t(_title)]);
    sh.appendRow([t('')]);
    sh.appendRow([for (final h in ['Party Name', 'Sale Quantity', 'Sale Amount', 'Purchase Quantity', 'Purchase Amount']) t(h)]);
    for (var c = 0; c < 5; c++) {
      sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 2)).cellStyle = xl.CellStyle(bold: true);
    }
    double a = 0, b = 0, c2 = 0, d = 0;
    for (final r in rows) {
      a += r.sq;
      b += r.sa;
      c2 += r.pq;
      d += r.pa;
      sh.appendRow([t(r.party), n(r.sq), n(r.sa), n(r.pq), n(r.pa)]);
    }
    sh.appendRow([t('')]);
    sh.appendRow([t('Total'), n(a), n(b), n(c2), n(d)]);
    sh.setColumnWidth(0, 30);
    for (var c = 1; c < 5; c++) {
      sh.setColumnWidth(c, 18);
    }
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    await ExcelExportService.download(book.encode() ?? <int>[], '$_stem.xlsx');
    _snack('Excel exported (${rows.length} parties)');
  }, 'Excel export failed');

  Future<void> _print() => _run(() async {
    final rows = _rows;
    final nf = NumberFormat('#,##,##0.00', 'en_IN');
    double a = 0, b = 0, c = 0, d = 0;
    for (final r in rows) {
      a += r.sq;
      b += r.sa;
      c += r.pq;
      d += r.pa;
    }
    const navy = PdfColor.fromInt(0xFF0A1628);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(26),
      build: (_) => [
        pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
        pw.Text('Party Report By Item', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
        pw.Text(_title, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: ['#', 'Party Name', 'Sale Qty', 'Sale Amount', 'Purchase Qty', 'Purchase Amount'],
          data: [
            for (var i = 0; i < rows.length; i++)
              ['${i + 1}', rows[i].party, _q(rows[i].sq), nf.format(rows[i].sa), _q(rows[i].pq), nf.format(rows[i].pa)],
            ['', 'Total', _q(a), nf.format(b), _q(c), nf.format(d)],
          ],
          headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: navy),
          cellStyle: const pw.TextStyle(fontSize: 8.5),
          oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
          cellAlignments: {for (final k in [2, 3, 4, 5]) k: pw.Alignment.centerRight},
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        ),
      ],
    ));
    final Uint8List bytes = await doc.save();
    await Printing.layoutPdf(name: '$_stem.pdf', onLayout: (_) async => bytes);
  }, 'Print failed');

  // Items of one party (click a row, app data only)
  void _showItems(_Agg a) {
    if (_vyMode) return;
    final m = <String, List<double>>{};
    final names = <String, String>{};
    for (final l in _filtered.where((l) => _k(l.party) == _k(a.party))) {
      final k = _k(l.item);
      names.putIfAbsent(k, () => l.item);
      final v = m.putIfAbsent(k, () => [0, 0, 0, 0]);
      if (l.isSale) {
        v[0] += l.qty;
        v[1] += l.amount;
      } else {
        v[2] += l.qty;
        v[3] += l.amount;
      }
    }
    final keys = m.keys.toList()..sort((x, y) => x.compareTo(y));
    Widget c(String s, int f, {bool r = false, bool b = false}) => Expanded(
      flex: f,
      child: Text(s,
          textAlign: r ? TextAlign.right : TextAlign.left,
          style: TextStyle(color: b ? kSub : kText, fontSize: 12.5, fontWeight: b ? FontWeight.w700 : FontWeight.w400)),
    );
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 560),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(
                    child: Text('${a.party} — items',
                        style: const TextStyle(color: kText, fontSize: 16, fontWeight: FontWeight.w700))),
                IconButton(icon: const Icon(Icons.close_rounded, color: kSub), onPressed: () => Navigator.pop(ctx)),
              ]),
              Container(
                color: kHead,
                padding: const EdgeInsets.all(8),
                child: Row(children: [
                  c('ITEM', 5, b: true),
                  c('SALE QTY', 2, r: true, b: true),
                  c('SALE AMOUNT', 3, r: true, b: true),
                  c('PURCHASE QTY', 2, r: true, b: true),
                  c('PURCHASE AMOUNT', 3, r: true, b: true),
                ]),
              ),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final k in keys)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(children: [
                        c(names[k]!, 5),
                        c(_q(m[k]![0]), 2, r: true),
                        c(_money.format(m[k]![1]), 3, r: true),
                        c(_q(m[k]![2]), 2, r: true),
                        c(_money.format(m[k]![3]), 3, r: true),
                      ]),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    double a = 0, b = 0, c = 0, d = 0;
    for (final r in rows) {
      a += r.sq;
      b += r.sa;
      c += r.pq;
      d += r.pa;
    }
    final period = _inPeriod.toList();
    final cats = <String>{for (final l in period) l.category}.toList()..sort();
    final items = (<String, String>{for (final l in period.where((l) => _category == null || l.category == _category)) _k(l.item): l.item}
        .values
        .toList()
      ..sort((x, y) => x.toLowerCase().compareTo(y.toLowerCase())));

    Widget box(Widget child, {double? width}) => Container(
      height: 36,
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: Colors.white, border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
      child: DropdownButtonHideUnderline(child: child),
    );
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
                  ],
                ]),
              ),
              if (_busy)
                const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
              iconLabel(Icons.grid_on_rounded, 'Excel Report', const Color(0xFF1E9E48), _excel),
              iconLabel(Icons.print_outlined, 'Print', kText, _print),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (!_vyMode) ...[
                box(
                  DropdownButton<String>(
                    value: (_category != null && cats.contains(_category)) ? _category : '',
                    isExpanded: true,
                    menuMaxHeight: 420,
                    dropdownColor: Colors.white,
                    style: const TextStyle(color: kText, fontSize: 13),
                    iconEnabledColor: kText,
                    items: [
                      const DropdownMenuItem(value: '', child: Text('All Categories', style: TextStyle(color: kText))),
                      for (final c in cats) DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(color: kText))),
                    ],
                    onChanged: (v) => setState(() {
                      _category = (v == null || v.isEmpty) ? null : v;
                      _item = null;
                    }),
                  ),
                  width: 180,
                ),
                box(
                  DropdownButton<String>(
                    value: (_item != null && items.contains(_item)) ? _item : '',
                    isExpanded: true,
                    menuMaxHeight: 420,
                    dropdownColor: Colors.white,
                    style: const TextStyle(color: kText, fontSize: 13),
                    iconEnabledColor: kText,
                    items: [
                      const DropdownMenuItem(value: '', child: Text('All Items', style: TextStyle(color: kText))),
                      for (final i in items)
                        DropdownMenuItem(value: i, child: Text(i, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kText))),
                    ],
                    onChanged: (v) => setState(() => _item = (v == null || v.isEmpty) ? null : v),
                  ),
                  width: 240,
                ),
              ],
              chip('App data', false),
              chip(_vy == null ? 'Vyapar (not imported)' : 'Vyapar (imported)', true),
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
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(children: [
                  _cell(0, ''),
                  _cell(1, 'Total:', bold: true),
                  _cell(2, _q(a), bold: true),
                  _cell(3, _money.format(b), bold: true),
                  _cell(4, _q(c), bold: true),
                  _cell(5, _money.format(d), bold: true),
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
    ('PARTY NAME', 28, false, 'party'),
    ('SALE QUANTITY', 16, true, 'sq'),
    ('SALE AMOUNT', 17, true, 'sa'),
    ('PURCHASE QUANTITY', 16, true, 'pq'),
    ('PURCHASE AMOUNT', 17, true, 'pa'),
  ];

  Widget _cell(int k, String s, {Color color = kText, bool bold = false}) => Expanded(
    flex: _cols[k].$2,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Text(s,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: _cols[k].$3 ? TextAlign.right : TextAlign.left,
          style: TextStyle(color: color, fontSize: 13, fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
    ),
  );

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

  Widget _row(_Agg r, int i) => InkWell(
    onTap: _vyMode ? null : () => _showItems(r),
    child: Container(
      height: 40,
      decoration: BoxDecoration(
        color: i.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
        border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
      ),
      child: Row(children: [
        _cell(0, '${i + 1}', color: kSub),
        _cell(1, r.party, bold: true),
        _cell(2, _q(r.sq)),
        _cell(3, _money.format(r.sa), color: r.sa < 0 ? kRed : kText),
        _cell(4, _q(r.pq)),
        _cell(5, _money.format(r.pa)),
      ]),
    ),
  );
}
