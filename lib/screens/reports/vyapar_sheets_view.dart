// lib/screens/reports/vyapar_sheets_view.dart
//
// Reusable "Import from Vyapar" page for report screens.
//
//   (App data | Vyapar (imported))  [Import from Vyapar]
//   App data  → the app's own table (passed in as [appChild])
//   Vyapar    → the last imported Vyapar Excel, one tab per sheet, shown as
//               it is, with summary cards from [cards].
//
// Saved in Firestore `vyapar_reports/<docId>` (a new import replaces it).
// Used by: Sale Summary By HSN (docId 'hsn').

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/vyapar_sale_import_service.dart';

/// One sheet of the imported Excel (rows as text, as in Vyapar).
class VySheet {
  final String name;
  final List<List<String>> rows;
  const VySheet(this.name, this.rows);

  /// Rows after the header row whose first cell (normalised) is [head],
  /// up to (not including) the "Total" row.
  /// Index of the first header row that has a cell matching [test]
  /// (normalised text), or -1.
  int headerWhere(bool Function(String cell) test) {
    final norm = VyaparSaleImportService.normName;
    return rows.indexWhere((r) => r.where((c) => c.isNotEmpty && !RegExp(r'^-?[\d.,]+$').hasMatch(c)).length >= 2 &&
        r.any((c) => test(norm(c))));
  }

  /// Rows after row [i] up to the "Total" row / next header.
  List<List<String>> rowsAfter(int i) {
    if (i < 0) return const [];
    final out = <List<String>>[];
    for (final r in rows.skip(i + 1)) {
      if (r.isNotEmpty && r[0].toLowerCase() == 'total') break;
      out.add(r);
    }
    return out;
  }

  List<List<String>> dataAfter(String head) {
    final norm = VyaparSaleImportService.normName;
    final i = rows.indexWhere((r) => r.isNotEmpty && norm(r[0]) == head);
    if (i < 0) return const [];
    final out = <List<String>>[];
    for (final r in rows.skip(i + 1)) {
      if (r.isNotEmpty && r[0].toLowerCase() == 'total') break;
      out.add(r);
    }
    return out;
  }
}

/// A summary card.
typedef VyCard = (String label, String value, Color color);

class _Snap {
  final String period, gstin, legalName, fileName;
  final List<VySheet> sheets;
  final DateTime? importedAt;
  const _Snap(this.period, this.gstin, this.legalName, this.sheets, this.fileName, this.importedAt);
}

DocumentReference<Map<String, dynamic>> _ref(String id) =>
    FirebaseFirestore.instance.collection('vyapar_reports').doc(id);

_Snap _parse(Uint8List bytes, String fileName, String? headKey, String what) {
  final book = VyaparSaleImportService.readSheets(bytes);
  if (book.isEmpty) throw const FormatException('Empty file.');
  final norm = VyaparSaleImportService.normName;
  var period = '';
  const gstin = '', legal = '';
  final sheets = <VySheet>[];
  var first = true;
  for (final e in book.entries) {
    // keep only the used width, drop empty rows
    var rows = [
      for (final r in e.value)
        if (r.any((c) => c.trim().isNotEmpty)) [for (final c in r) c.trim()],
    ];
    if (first) {
      String from = '', to = '';
      for (final r in rows.take(5)) {
        if (r.isEmpty) continue;
        final a = norm(r[0]);
        final b = r.length > 1 ? r[1] : '';
        if (a == 'from') from = b;
        if (a == 'to') to = b;
        // "From 01/01/2026 to 31/12/2026" in one cell
        final m = RegExp(r'^from\s+(.+?)\s+to\s+(.+)$', caseSensitive: false).firstMatch(r[0]);
        if (m != null) {
          from = m.group(1)!;
          to = m.group(2)!;
        }
      }
      period = [from, to].where((x) => x.isNotEmpty).join(' - ');
    }
    {
      // Vyapar repeats each block twice — show it once.
      final seen = <String>{};
      rows = [
        for (final r in rows)
          if (seen.add(r.join('\u0001'))) r,
      ];
    }
    first = false;
    final width = rows.fold<int>(0, (w, r) {
      var last = r.length;
      while (last > 0 && r[last - 1].isEmpty) {
        last--;
      }
      return last > w ? last : w;
    });
    sheets.add(VySheet(e.key, [for (final r in rows) [for (var i = 0; i < width; i++) i < r.length ? r[i] : '']]));
  }
  // No period inside the sheet → take it from the file name
  // (e.g. StockDetailReport_01_01_26_to_15_12_26.xlsx).
  if (period.isEmpty) {
    final m = RegExp(r'(\d{2})_(\d{2})_(\d{2,4})_to_(\d{2})_(\d{2})_(\d{2,4})').firstMatch(fileName);
    if (m != null) {
      String y(String v) => v.length == 2 ? '20$v' : v;
      period = '${m.group(1)}/${m.group(2)}/${y(m.group(3)!)} - ${m.group(4)}/${m.group(5)}/${y(m.group(6)!)}';
    }
  }
  if (sheets.isEmpty || sheets.every((s) => s.rows.isEmpty)) {
    throw FormatException('No data found in this $what Excel.');
  }
  if (headKey != null && !sheets.first.rows.any((r) => r.isNotEmpty && norm(r[0]) == headKey)) {
    throw FormatException('This is not a Vyapar $what Excel (header not found).');
  }
  return _Snap(period, gstin, legal, sheets, fileName, null);
}

Future<void> _save(String id, _Snap s) => _ref(id).set({
  'period': s.period,
  'gstin': s.gstin,
  'legal_name': s.legalName,
  'file_name': s.fileName,
  'sheets': [
    for (final sh in s.sheets)
      {
        'name': sh.name,
        'rows': [
          for (final r in sh.rows) {'c': r},
        ],
      },
  ],
  'imported_at': FieldValue.serverTimestamp(),
});

Future<_Snap?> _load(String id) async {
  final m = (await _ref(id).get()).data();
  if (m == null) return null;
  final at = m['imported_at'];
  return _Snap(
    m['period']?.toString() ?? '',
    m['gstin']?.toString() ?? '',
    m['legal_name']?.toString() ?? '',
    [
      for (final s in (m['sheets'] as List? ?? const []))
        if (s is Map)
          VySheet(s['name']?.toString() ?? '', [
            for (final r in (s['rows'] as List? ?? const []))
              if (r is Map) [for (final c in (r['c'] as List? ?? const [])) c?.toString() ?? ''],
          ]),
    ],
    m['file_name']?.toString() ?? '',
    at is Timestamp ? at.toDate() : null,
  );
}

class VyaparSheetsView extends StatefulWidget {
  /// The app's own table.
  final Widget appChild;

  /// Firestore doc id under `vyapar_reports`.
  final String docId;

  /// Report name, e.g. "Sale Summary By HSN".
  final String title;

  /// Normalised first cell of the header row the first sheet must have
  /// (e.g. 'hsn' for "HSN."). null = accept any Vyapar Excel.
  final String? headKey;

  /// Summary cards from the imported sheets.
  final List<VyCard> Function(List<VySheet> sheets)? cards;

  const VyaparSheetsView({
    super.key,
    required this.appChild,
    required this.docId,
    required this.title,
    this.headKey,
    this.cards,
  });

  @override
  State<VyaparSheetsView> createState() => _VyaparSheetsViewState();
}

class _VyaparSheetsViewState extends State<VyaparSheetsView> {
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF5F7FA);
  static const Color kGreen = Color(0xFF0E9F6E);
  static const Color kRed = Color(0xFFE5484D);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kPill = Color(0xFFE6F0FB);

  _Snap? _vy;
  bool _showVy = false;
  int _tab = 0;
  bool _busy = false;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load(widget.docId).then((v) {
      if (mounted) setState(() => _vy = v);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _vyMode => _showVy && _vy != null;
  static final _numRe = RegExp(r'^-?\d+(\.\d+)?$');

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
    _Snap snap;
    try {
      snap = _parse(res.files.single.bytes!, res.files.single.name, widget.headKey, widget.title);
    } catch (e) {
      _snack(e is FormatException ? e.message : 'Could not read the file: $e', error: true);
      return;
    }
    if (!mounted) return;
    final names = snap.sheets.map((s) => s.name).join(', ');
    final money = [for (final c in widget.cards?.call(snap.sheets) ?? const <VyCard>[]) '${c.$1}: ${c.$2}\n'].join();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('Import Vyapar ${widget.title}?', style: TextStyle(color: kText, fontSize: 17)),
        content: Text(
          'Period ${snap.period}\n'
              '${snap.sheets.length} sheets ($names)\n$money'
              '\nThis replaces the last import. App data is not changed.',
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
      await _save(widget.docId, snap);
      final saved = await _load(widget.docId);
      setState(() {
        _vy = saved ?? snap;
        _showVy = true;
        _tab = 0;
      });
      _snack('Vyapar ${widget.title} imported');
    }, 'Import failed');
  }

  Future<void> _excel() => _run(() async {
    final s = _vy!;
    final book = xl.Excel.createExcel();
    for (final sh in s.sheets) {
      final x = book[sh.name.length > 31 ? sh.name.substring(0, 31) : sh.name];
      for (final r in sh.rows) {
        x.appendRow([
          for (final c in r) _numRe.hasMatch(c) ? xl.DoubleCellValue(double.parse(c)) : xl.TextCellValue(c),
        ]);
      }
    }
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    await ExcelExportService.download(book.encode() ?? <int>[], s.fileName.isEmpty ? '${widget.title.replaceAll(' ', '_')}_Vyapar.xlsx' : s.fileName);
    _snack('Excel exported');
  }, 'Excel export failed');

  Future<void> _print() => _run(() async {
    final s = _vy!;
    final sh = s.sheets[_tab.clamp(0, s.sheets.length - 1)];
    final rows = sh.rows;
    final headIdx = rows.indexWhere((r) => _isHeader(r));
    const navy = PdfColor.fromInt(0xFF0A1628);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(20),
      build: (_) => [
        pw.Text('${widget.title} (Vyapar) — ${sh.name}', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: navy)),
        pw.Text('Period ${s.period}', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: headIdx >= 0 ? rows[headIdx] : null,
          data: headIdx >= 0 ? rows.sublist(headIdx + 1) : rows,
          headerStyle: pw.TextStyle(fontSize: 6.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: navy),
          cellStyle: const pw.TextStyle(fontSize: 6.5),
          oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        ),
      ],
    ));
    final Uint8List bytes = await doc.save();
    await Printing.layoutPdf(name: '${widget.title.replaceAll(' ', '_')}_${sh.name}.pdf', onLayout: (_) async => bytes);
  }, 'Print failed');

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    Widget chip(String label, bool vy) {
      final sel = _vyMode == vy;
      final disabled = vy && _vy == null;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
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

    final bar = Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Wrap(spacing: 4, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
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
        if (_busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      bar,
      const Divider(height: 1, color: kBorder),
      Expanded(child: _vyMode ? _vyView(_vy!) : widget.appChild),
    ]);
  }

  Widget _vyView(_Snap s) {
    final cards = widget.cards?.call(s.sheets) ?? const <VyCard>[];
    final sheet = s.sheets[_tab.clamp(0, s.sheets.length - 1)];
    Widget card(String l, String v, Color c) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: kHead, borderRadius: BorderRadius.circular(8), border: Border.all(color: kBorder)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(l, style: const TextStyle(color: kSub, fontSize: 11.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(v, style: TextStyle(color: c, fontSize: 15, fontWeight: FontWeight.w800)),
      ]),
    );
    return Container(
      color: Colors.white,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${widget.title} (Vyapar)  ·  ${s.period}',
                    style: const TextStyle(color: kText, fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(s.fileName, style: const TextStyle(color: kSub, fontSize: 12.5)),
              ]),
            ),
            IconButton(
                tooltip: 'Excel (all sheets)',
                onPressed: _busy ? null : _excel,
                icon: const Icon(Icons.grid_on_rounded, color: Color(0xFF1E9E48))),
            IconButton(
                tooltip: 'Print this sheet',
                onPressed: _busy ? null : _print,
                icon: const Icon(Icons.print_outlined, color: kText)),
          ]),
        ),
        if (cards.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Wrap(spacing: 10, runSpacing: 8, children: [
              for (final c in cards) card(c.$1, c.$2, c.$3),
            ]),
          ),
        // sheet tabs
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (var i = 0; i < s.sheets.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(s.sheets[i].name,
                        style: TextStyle(color: i == _tab ? Colors.white : kText, fontSize: 12, fontWeight: FontWeight.w600)),
                    selected: i == _tab,
                    selectedColor: const Color(0xFF0A1628),
                    backgroundColor: kHead,
                    side: const BorderSide(color: kBorder),
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      _tab = i;
                      _search.clear();
                    }),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 240,
              height: 34,
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(color: kText, fontSize: 13),
                cursorColor: kBlue,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kSub),
                  hintText: 'Search in ${sheet.name}',
                  hintStyle: const TextStyle(color: kSub, fontSize: 12.5),
                  filled: true,
                  fillColor: Colors.white,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  enabledBorder:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBorder)),
                  focusedBorder:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: kBlue)),
                ),
              ),
            ),
          ),
        ),
        Expanded(child: _sheetTable(sheet)),
      ]),
    );
  }

  /// Rows that look like column headers (mostly text, several cells filled).
  bool _isHeader(List<String> r) {
    final filled = r.where((c) => c.isNotEmpty).toList();
    if (filled.length < 3) return false;
    return filled.where((c) => _numRe.hasMatch(c)).isEmpty;
  }

  Widget _sheetTable(VySheet sh) {
    final q = _search.text.trim().toLowerCase();
    final rows = q.isEmpty ? sh.rows : sh.rows.where((r) => _isHeader(r) || r.join(' ').toLowerCase().contains(q)).toList();
    if (rows.isEmpty) return const Center(child: Text('Empty sheet', style: TextStyle(color: kSub)));
    final width = rows.fold<int>(0, (w, r) => r.length > w ? r.length : w);
    const cw = 150.0;
    return LayoutBuilder(builder: (context, c) {
      final total = width * cw < c.maxWidth ? c.maxWidth : width * cw;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: total,
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (_, i) {
              final r = rows[i];
              final head = _isHeader(r);
              final isTotal = r.isNotEmpty && r[0].toLowerCase() == 'total';
              return Container(
                decoration: BoxDecoration(
                  color: head ? kHead : (i.isOdd ? const Color(0xFFFAFBFD) : Colors.white),
                  border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
                ),
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (var k = 0; k < width; k++)
                    SizedBox(
                      width: total / width,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          k < r.length ? r[k] : '',
                          maxLines: head ? 3 : 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: (!head && k < r.length && _numRe.hasMatch(r[k])) ? TextAlign.right : TextAlign.left,
                          style: TextStyle(
                            color: head ? kSub : kText,
                            fontSize: head ? 11.5 : 12.5,
                            fontWeight: head || isTotal ? FontWeight.w700 : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                ]),
              );
            },
          ),
        ),
      );
    });
  }
}
