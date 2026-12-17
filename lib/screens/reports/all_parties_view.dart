// lib/screens/reports/all_parties_view.dart
//
// Reports → Details → "All parties" — Vyapar-style.
//
//   [All parties ⌄] [All Firms ⌄]  (App data | Vyapar (imported)) [Import from Vyapar]   [Excel Report] [Print]
//   [search]
//   # | PARTY NAME | EMAIL | PHONE NO. | RECEIVABLE BALANCE | PAYABLE BALANCE | CREDIT LIMIT
//   Total Receivable: ₹ …                                         Total Payable: ₹ …
//
// App data   = balances from this app's sales / payments / returns
//              (purchases are paid when saved, like Vyapar).
// Vyapar     = the last imported Vyapar PartyReport.xlsx, shown as it is.

import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/screens/reports/all_transactions_view.dart' show TxnRow;
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/invoice_pdf_service.dart';
import 'package:cda_inventory/services/purchase_pdf_service.dart';
import 'package:cda_inventory/services/vyapar_party_list_service.dart';

/// One party line for the app data view.
class PartyListRow {
  final String name, email, phone, address, gstin;
  final double receivable, payable;
  const PartyListRow({
    required this.name,
    this.email = '',
    this.phone = '',
    this.address = '',
    this.gstin = '',
    this.receivable = 0,
    this.payable = 0,
  });
}

class AllPartiesView extends StatefulWidget {
  final List<PartyListRow> rows;

  /// Every transaction (All Transactions lines) — for the party details panel.
  final List<TxnRow> txns;

  /// Firm picker of the screen (balances depend on it) — shown as is.
  final Widget? firmPicker;

  /// Called after parties were added to Customers (reload).
  final Future<void> Function()? onCustomersChanged;

  const AllPartiesView({
    super.key,
    required this.rows,
    this.txns = const [],
    this.firmPicker,
    this.onCustomersChanged,
  });

  @override
  State<AllPartiesView> createState() => _AllPartiesViewState();
}

enum _Show { all, receivable, payable }

class _AllPartiesViewState extends State<AllPartiesView> {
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
  final _search = TextEditingController();
  _Show _show = _Show.all;
  String _sort = 'name';
  bool _asc = true;
  bool _busy = false;
  String _busyText = '';

  VyPartyListSnapshot? _vy;
  bool _showVy = false;

  // Party details panel (Vyapar "Parties" page)
  String? _selected; // party name
  final _txSearch = TextEditingController();

  @override
  void initState() {
    super.initState();
    VyaparPartyListService.load().then((v) {
      if (mounted) setState(() => _vy = v);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _search.dispose();
    _txSearch.dispose();
    super.dispose();
  }

  bool get _vyMode => _showVy && _vy != null;

  List<(PartyListRow, double?)> get _all => _vyMode
      ? [
    for (final p in _vy!.parties)
      (
      PartyListRow(
          name: p.name,
          email: p.email,
          phone: p.phone,
          address: p.address,
          gstin: p.gstin,
          receivable: p.receivable,
          payable: p.payable),
      p.creditLimit,
      ),
  ]
      : [for (final r in widget.rows) (r, null)];

  List<(PartyListRow, double?)> get _rows {
    final q = _search.text.trim().toLowerCase();
    final l = _all.where((x) {
      final r = x.$1;
      if (_show == _Show.receivable && r.receivable <= 0.005) return false;
      if (_show == _Show.payable && r.payable <= 0.005) return false;
      return q.isEmpty ||
          '${r.name} ${r.phone} ${r.email} ${r.address} ${r.gstin}'.toLowerCase().contains(q);
    }).toList();
    int cmp((PartyListRow, double?) a, (PartyListRow, double?) b) => switch (_sort) {
      'rec' => a.$1.receivable.compareTo(b.$1.receivable),
      'pay' => a.$1.payable.compareTo(b.$1.payable),
      _ => a.$1.name.toLowerCase().compareTo(b.$1.name.toLowerCase()),
    };
    l.sort((a, b) => _asc ? cmp(a, b) : cmp(b, a));
    return l;
  }

  void _snack(String m, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));
  }

  Future<void> _run(Future<void> Function() f, String err, {String text = ''}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyText = text;
    });
    try {
      await f();
    } catch (e) {
      _snack('$err: $e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyText = '';
        });
      }
    }
  }

  // ── Import from Vyapar ──────────────────────────────────────────────────
  Future<void> _import() async {
    final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    if (res == null || res.files.isEmpty || res.files.single.bytes == null) return;
    VyPartyListSnapshot snap;
    try {
      snap = VyaparPartyListService.parse(res.files.single.bytes!, fileName: res.files.single.name);
    } catch (e) {
      _snack(e is FormatException ? e.message : 'Could not read the file: $e', error: true);
      return;
    }
    if (!mounted) return;
    var toCustomers = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Import Vyapar All parties?', style: TextStyle(color: kText, fontSize: 17)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              '${snap.parties.length} parties\n'
                  'Total Receivable: ${_money.format(snap.totalReceivable)}\n'
                  'Total Payable: ${_money.format(snap.totalPayable)}\n\n'
                  'The Vyapar balances are kept as a snapshot (App data is not changed).',
              style: const TextStyle(color: kText, height: 1.5),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: toCustomers,
              activeColor: kBlue,
              checkColor: Colors.white,
              side: const BorderSide(color: kBlue, width: 2),
              onChanged: (v) => setD(() => toCustomers = v ?? true),
              title: const Text('Also add / update these parties in Customers (phone, email, address, GSTIN)',
                  style: TextStyle(color: kText, fontSize: 13)),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Import')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await VyaparPartyListService.save(snap);
      final saved = await VyaparPartyListService.load();
      setState(() {
        _vy = saved ?? snap;
        _showVy = true;
      });
      var n = 0;
      if (toCustomers) {
        n = await VyaparPartyListService.saveToCustomers(snap.parties, onProgress: (d, t) {
          if (mounted) setState(() => _busyText = 'Saving customers $d / $t …');
        });
        await widget.onCustomersChanged?.call();
      }
      _snack('Imported ${snap.parties.length} parties${toCustomers ? ' · $n saved to Customers' : ''}');
    }, 'Import failed', text: 'Importing …');
  }

  String get _stem => 'PartyReport_${DateFormat('dd_MM_yy').format(DateTime.now())}';

  Future<void> _excel() => _run(() async {
    final rows = _rows;
    final book = xl.Excel.createExcel();
    final sh = book['Party Report'];
    final bold = xl.CellStyle(bold: true);
    xl.CellValue t(String s) => xl.TextCellValue(s);
    xl.CellValue n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
    const h = ['Name', 'Email', 'Phone No.', 'Address', 'GSTIN', 'Receivable Balance', 'Payable Balance', 'Credit Limit'];
    sh.appendRow([for (final c in h) t(c)]);
    for (var c = 0; c < h.length; c++) {
      sh.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = bold;
    }
    sh.appendRow([t('')]);
    double tr = 0, tp = 0;
    for (final x in rows) {
      final r = x.$1;
      tr += r.receivable;
      tp += r.payable;
      sh.appendRow([t(r.name), t(r.email), t(r.phone), t(r.address), t(r.gstin), n(r.receivable), n(r.payable),
        x.$2 == null ? null : n(x.$2!)]);
    }
    sh.appendRow([t('')]);
    sh.appendRow([null, null, null, null, t('Total'), n(tr), n(tp), n(0)]);
    const w = [28.0, 22, 16, 40, 18, 18, 18, 14];
    for (var c = 0; c < w.length; c++) {
      sh.setColumnWidth(c, w[c].toDouble());
    }
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    await ExcelExportService.download(book.encode() ?? <int>[], '$_stem.xlsx');
    _snack('Excel exported (${rows.length} parties)');
  }, 'Excel export failed');

  Future<void> _print() => _run(() async {
    final rows = _rows;
    final nf = NumberFormat('#,##,##0.00', 'en_IN');
    String rs(double v) => v.abs() < 0.005 ? '' : 'Rs. ${nf.format(v)}';
    double tr = 0, tp = 0;
    for (final x in rows) {
      tr += x.$1.receivable;
      tp += x.$1.payable;
    }
    const navy = PdfColor.fromInt(0xFF0A1628);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      build: (_) => [
        pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
        pw.Text('All Parties', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
        pw.Text('${_vyMode ? 'Vyapar (imported)' : 'App data'}  ·  ${rows.length} parties',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: ['#', 'Party Name', 'Phone No.', 'Receivable', 'Payable'],
          data: [
            for (var i = 0; i < rows.length; i++)
              ['${i + 1}', rows[i].$1.name, rows[i].$1.phone, rs(rows[i].$1.receivable), rs(rows[i].$1.payable)],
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
          pw.Text('Total Receivable: Rs. ${nf.format(tr)}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.green700)),
          pw.Text('Total Payable: Rs. ${nf.format(tp)}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.red700)),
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
    double tr = 0, tp = 0;
    for (final x in rows) {
      tr += x.$1.receivable;
      tp += x.$1.payable;
    }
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
          child: Row(children: [
            Expanded(
              child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<_Show>(
                      value: _show,
                      dropdownColor: Colors.white,
                      style: const TextStyle(color: kText, fontSize: 13),
                      iconEnabledColor: kText,
                      items: const [
                        DropdownMenuItem(value: _Show.all, child: Text('All parties', style: TextStyle(color: kText))),
                        DropdownMenuItem(value: _Show.receivable, child: Text('Receivable', style: TextStyle(color: kText))),
                        DropdownMenuItem(value: _Show.payable, child: Text('Payable', style: TextStyle(color: kText))),
                      ],
                      onChanged: (v) => setState(() => _show = v ?? _Show.all),
                    ),
                  ),
                ),
                if (!_vyMode && widget.firmPicker != null) widget.firmPicker!,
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
                if (_busy && _busyText.isNotEmpty)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 8),
                    Text(_busyText, style: const TextStyle(color: kSub, fontSize: 12)),
                  ]),
              ]),
            ),
            iconLabel(Icons.grid_on_rounded, 'Excel Report', const Color(0xFF1E9E48), _excel),
            iconLabel(Icons.print_outlined, 'Print', kText, _print),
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
                    width: 240,
                    height: 34,
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(color: kText, fontSize: 13),
                      cursorColor: kBlue,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kSub),
                        hintText: 'Search party, phone, GSTIN…',
                        hintStyle: const TextStyle(color: kSub, fontSize: 12.5),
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
              if (_selected != null)
                Expanded(child: _partyPage(rows))
              else
                Expanded(
                  child: LayoutBuilder(builder: (context, c) {
                    final w = c.maxWidth < 900 ? 900.0 : c.maxWidth;
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: w,
                        child: Column(children: [
                          _header(),
                          Expanded(
                            child: rows.isEmpty
                                ? const Center(child: Text('No parties', style: TextStyle(color: kSub)))
                                : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => _row(rows[i], i)),
                          ),
                        ]),
                      ),
                    );
                  }),
                ),
              Container(
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(children: [
                  const Text('Total Receivable: ', style: TextStyle(color: kText, fontSize: 13.5)),
                  Text(_money.format(tr), style: const TextStyle(color: kGreen, fontSize: 13.5, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  const Text('Total Payable: ', style: TextStyle(color: kText, fontSize: 13.5)),
                  Text(_money.format(tp), style: const TextStyle(color: kRed, fontSize: 13.5, fontWeight: FontWeight.w700)),
                ]),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  // ═════════════════════════════════════════════════════════════════════
  //  Party details (click a party) — list on the left, details on the right
  // ═════════════════════════════════════════════════════════════════════
  static String _k(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  List<TxnRow> _txFor(String party) {
    final q = _txSearch.text.trim().toLowerCase();
    return widget.txns
        .where((t) => _k(t.party) == _k(party))
        .where((t) =>
    q.isEmpty ||
        '${t.type} ${t.ref} ${t.paymentType} ${t.status} ${t.total.toStringAsFixed(2)}'.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  Widget _partyPage(List<(PartyListRow, double?)> rows) {
    final sel = rows.where((x) => _k(x.$1.name) == _k(_selected!)).map((x) => x.$1).firstOrNull ??
        _all.where((x) => _k(x.$1.name) == _k(_selected!)).map((x) => x.$1).firstOrNull ??
        PartyListRow(name: _selected!);
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: 300,
        child: Column(children: [
          Container(
            color: kHead,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: const Row(children: [
              Expanded(child: Text('Party Name', style: TextStyle(color: kSub, fontSize: 12, fontWeight: FontWeight.w700))),
              Text('Amount', style: TextStyle(color: kSub, fontSize: 12, fontWeight: FontWeight.w700)),
            ]),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: rows.length,
              itemBuilder: (_, i) {
                final r = rows[i].$1;
                final on = _k(r.name) == _k(_selected!);
                final amt = r.receivable > 0.005 ? r.receivable : r.payable;
                return InkWell(
                  onTap: () => setState(() {
                    _selected = r.name;
                    _txSearch.clear();
                  }),
                  child: Container(
                    color: on ? const Color(0xFFD4E6F7) : (i.isOdd ? const Color(0xFFFAFBFD) : Colors.white),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                    child: Row(children: [
                      Expanded(
                        child: Text(r.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: kText, fontSize: 13, fontWeight: on ? FontWeight.w700 : FontWeight.w400)),
                      ),
                      Text(amt.toStringAsFixed(2),
                          style: TextStyle(color: r.payable > 0.005 && r.receivable <= 0.005 ? kRed : kGreen, fontSize: 13)),
                    ]),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
      const VerticalDivider(width: 1, color: kBorder),
      Expanded(child: _partyDetails(sel)),
    ]);
  }

  Widget _partyDetails(PartyListRow p) {
    final tx = _txFor(p.name);
    Widget info(String label, String value) => Padding(
      padding: const EdgeInsets.only(right: 28, top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: const TextStyle(color: kSub, fontSize: 11.5)),
        const SizedBox(height: 2),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Text(value.isEmpty ? '---' : value, style: const TextStyle(color: kText, fontSize: 13)),
        ),
      ]),
    );
    final bal = p.receivable > 0.005 ? p.receivable : p.payable;
    final balLabel = p.receivable > 0.005 ? 'Receivable' : (p.payable > 0.005 ? 'Payable' : 'Balance');
    final balColor = p.payable > 0.005 && p.receivable <= 0.005 ? kRed : kGreen;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kBorder, width: 4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(p.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: kText, fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: balColor.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)),
              child: Text('$balLabel: ${_money.format(bal)}',
                  style: TextStyle(color: balColor, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
            IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close_rounded, color: kSub, size: 20),
              onPressed: () => setState(() => _selected = null),
            ),
          ]),
          Wrap(children: [
            info('Phone Number', p.phone),
            info('Email', p.email),
            info('Billing Address', p.address),
            info('GSTIN', p.gstin),
          ]),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
        child: Row(children: [
          const Text('Transactions', style: TextStyle(color: kText, fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(width: 6),
          Text('(${tx.length})', style: const TextStyle(color: kSub, fontSize: 12.5)),
          const Spacer(),
          SizedBox(
            width: 200,
            height: 32,
            child: TextField(
              controller: _txSearch,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: kText, fontSize: 12.5),
              cursorColor: kBlue,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 17, color: kSub),
                hintText: 'Search',
                hintStyle: const TextStyle(color: kSub, fontSize: 12),
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 7),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: kBorder)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: kBlue)),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Print transactions',
            icon: const Icon(Icons.print_outlined, size: 20, color: kSub),
            onPressed: _busy ? null : () => _printParty(p, tx),
          ),
          IconButton(
            tooltip: 'Export to Excel',
            icon: const Icon(Icons.grid_on_rounded, size: 20, color: Color(0xFF1E9E48)),
            onPressed: _busy ? null : () => _excelParty(p, tx),
          ),
        ]),
      ),
      Container(
        color: kHead,
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          for (final h in _txCols)
            Expanded(
              flex: h.$2,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(h.$1,
                    textAlign: h.$3 ? TextAlign.right : TextAlign.left,
                    style: const TextStyle(color: kSub, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
        ]),
      ),
      Expanded(
        child: tx.isEmpty
            ? const Center(child: Text('No transactions for this party', style: TextStyle(color: kSub)))
            : ListView.builder(itemCount: tx.length, itemBuilder: (_, i) => _txRow(tx[i], i)),
      ),
    ]);
  }

  static const _txCols = [
    ('Type', 14, false),
    ('Number', 11, false),
    ('Date', 12, false),
    ('Total', 13, true),
    ('Balance/ Unused', 13, true),
    ('Status', 10, false),
    ('', 5, false),
  ];

  Color _stColor(String s) => switch (s) {
    'Paid' => kGreen,
    'Partial' => const Color(0xFFE08E00),
    'Unpaid' || 'Overdue' => kRed,
    _ => kSub,
  };

  Widget _txRow(TxnRow t, int i) {
    Widget cell(int k, String s, {Color color = kText}) => Expanded(
      flex: _txCols[k].$2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Text(s,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: _txCols[k].$3 ? TextAlign.right : TextAlign.left,
            style: TextStyle(color: color, fontSize: 13)),
      ),
    );
    final hasDoc = t.invoice != null || t.purchase != null;
    final file = '${t.type.replaceAll(' ', '_')}_${t.ref.isEmpty ? DateFormat('dd-MM-yyyy').format(t.date) : t.ref}.pdf';
    Future<Uint8List> pdf() =>
        t.invoice != null ? InvoicePdfService.generate(t.invoice!) : PurchasePdfService.generate(t.purchase!);
    return Container(
      height: 42,
      decoration: BoxDecoration(
        color: i.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
        border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
      ),
      child: Row(children: [
        cell(0, t.type),
        cell(1, t.ref),
        cell(2, DateFormat('dd/MM/yyyy').format(t.date)),
        cell(3, _money.format(t.total).replaceAll('.00', '')),
        cell(4, _money.format(t.balance).replaceAll('.00', ''), color: t.balance > 0.01 ? kRed : kText),
        cell(5, t.status, color: _stColor(t.status)),
        Expanded(
          flex: _txCols[6].$2,
          child: !hasDoc
              ? const SizedBox()
              : PopupMenuButton<String>(
            color: Colors.white,
            icon: const Icon(Icons.more_vert_rounded, size: 18, color: kSub),
            onSelected: (v) => _run(() async {
              final b = await pdf();
              if (v == 'print') {
                await Printing.layoutPdf(name: file, onLayout: (_) async => b);
              } else {
                await Printing.sharePdf(bytes: b, filename: file);
              }
            }, v == 'print' ? 'Print failed' : 'Share failed'),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'print', child: Text('Print', style: TextStyle(color: kText))),
              PopupMenuItem(value: 'share', child: Text('Share', style: TextStyle(color: kText))),
            ],
          ),
        ),
      ]),
    );
  }

  Future<void> _excelParty(PartyListRow p, List<TxnRow> tx) => _run(() async {
    final book = xl.Excel.createExcel();
    final sh = book['Transactions'];
    xl.CellValue t(String s) => xl.TextCellValue(s);
    xl.CellValue n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
    sh.appendRow([t(p.name)]);
    sh.appendRow([t('Phone: ${p.phone}'), t('Address: ${p.address}')]);
    sh.appendRow([t('')]);
    sh.appendRow([for (final h in ['Type', 'Number', 'Date', 'Total', 'Balance', 'Status', 'Payment Type']) t(h)]);
    for (final r in tx) {
      sh.appendRow([t(r.type), t(r.ref), t(DateFormat('dd/MM/yyyy').format(r.date)), n(r.total), n(r.balance),
        t(r.status), t(r.paymentType)]);
    }
    for (var c = 0; c < 7; c++) {
      sh.setColumnWidth(c, c == 0 ? 22 : 15);
    }
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    await ExcelExportService.download(
        book.encode() ?? <int>[], 'Party_${p.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}_Transactions.xlsx');
    _snack('Excel exported (${tx.length} transactions)');
  }, 'Excel export failed');

  Future<void> _printParty(PartyListRow p, List<TxnRow> tx) => _run(() async {
    final nf = NumberFormat('#,##,##0.00', 'en_IN');
    const navy = PdfColor.fromInt(0xFF0A1628);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(26),
      build: (_) => [
        pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
        pw.Text(p.name, style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
        pw.Text(
            [if (p.phone.isNotEmpty) p.phone, if (p.address.isNotEmpty) p.address, if (p.gstin.isNotEmpty) 'GSTIN ${p.gstin}']
                .join('  ·  '),
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 4),
        pw.Text('Receivable: Rs. ${nf.format(p.receivable)}    Payable: Rs. ${nf.format(p.payable)}',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: ['Type', 'Number', 'Date', 'Total', 'Balance', 'Status'],
          data: [
            for (final r in tx)
              [r.type, r.ref, DateFormat('dd/MM/yyyy').format(r.date), nf.format(r.total), nf.format(r.balance), r.status],
          ],
          headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: navy),
          cellStyle: const pw.TextStyle(fontSize: 8.5),
          oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
          cellAlignments: {3: pw.Alignment.centerRight, 4: pw.Alignment.centerRight},
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        ),
      ],
    ));
    final Uint8List bytes = await doc.save();
    await Printing.layoutPdf(name: 'Party_${p.name}.pdf', onLayout: (_) async => bytes);
  }, 'Print failed');


  static const _cols = [
    ('#', 5, false, ''),
    ('PARTY NAME', 26, false, 'name'),
    ('EMAIL', 18, false, ''),
    ('PHONE NO.', 15, true, ''),
    ('RECEIVABLE BALANCE', 16, true, 'rec'),
    ('PAYABLE BALANCE', 15, true, 'pay'),
    ('CREDIT LIMIT', 11, true, ''),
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
                _asc = c.$4 == 'name';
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

  Widget _row((PartyListRow, double?) x, int i) {
    final r = x.$1;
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
    final tip = [
      if (r.address.isNotEmpty) r.address,
      if (r.gstin.isNotEmpty) 'GSTIN: ${r.gstin}',
    ].join('\n');
    final row = InkWell(
      onTap: () => setState(() {
        _selected = r.name;
        _txSearch.clear();
      }),
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: i.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
          border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
        ),
        child: Row(children: [
          cell(0, '${i + 1}', color: kSub),
          cell(1, r.name),
          cell(2, r.email.isEmpty ? '---' : r.email, color: r.email.isEmpty ? kSub : kText),
          cell(3, r.phone.isEmpty ? '---' : r.phone, color: r.phone.isEmpty ? kSub : kText),
          cell(4, _money.format(r.receivable), color: kGreen),
          cell(5, r.payable.abs() < 0.005 ? '---' : _money.format(r.payable), color: r.payable > 0.005 ? kRed : kSub),
          cell(6, x.$2 == null ? '---' : _money.format(x.$2!), color: kSub),
        ]),
      ),
    );
    return tip.isEmpty ? row : Tooltip(message: tip, waitDuration: const Duration(milliseconds: 600), child: row);
  }
}