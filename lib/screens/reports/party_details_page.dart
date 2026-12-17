// lib/screens/reports/party_details_page.dart
//
// Vyapar-style "Parties" page — opened by clicking a party name in a report.
//
//   ┌ Parties ─────────────┬──────────────────────────────────────────────┐
//   │ [Search Party Name]  │ RASAPPAN                         Receivable … │
//   │ Party Name   Amount  │ Phone Number   Email   Billing Address  GSTIN │
//   │ Mohan        199.00  ├──────────────────────────────────────────────┤
//   │ RASAPPAN ▌     0.00  │ Transactions (5)          🔍   🖨   xls        │
//   │ …                    │ Type | Number | Date | Total | Balance | Status│
//   └──────────────────────┴──────────────────────────────────────────────┘
//
// Use PartyDetailsPage.open(context, parties: …, txns: …, party: 'RASAPPAN').

import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:cda_inventory/screens/reports/all_parties_view.dart' show PartyListRow;
import 'package:cda_inventory/screens/reports/all_transactions_view.dart' show TxnRow;
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/invoice_pdf_service.dart';
import 'package:cda_inventory/services/purchase_pdf_service.dart';

class PartyDetailsPage extends StatefulWidget {
  final List<PartyListRow> parties;
  final List<TxnRow> txns;
  final String initialParty;

  const PartyDetailsPage({super.key, required this.parties, required this.txns, required this.initialParty});

  static Future<void> open(
      BuildContext context, {
        required List<PartyListRow> parties,
        required List<TxnRow> txns,
        required String party,
      }) =>
      Navigator.push(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: 'Party Details'),
          builder: (_) => PartyDetailsPage(parties: parties, txns: txns, initialParty: party),
        ),
      );

  @override
  State<PartyDetailsPage> createState() => _PartyDetailsPageState();
}

class _PartyDetailsPageState extends State<PartyDetailsPage> {
  static const Color kBg = Color(0xFFE9EEF4);
  static const Color kNavy = Color(0xFF0A1628);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF5F7FA);
  static const Color kGreen = Color(0xFF0E9F6E);
  static const Color kRed = Color(0xFFE5484D);
  static const Color kBlue = Color(0xFF2F6FE4);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 2);
  final _d = DateFormat('dd/MM/yyyy');
  late String _selected = widget.initialParty;
  final _partySearch = TextEditingController();
  final _txSearch = TextEditingController();
  bool _showTxSearch = false;
  bool _busy = false;
  final _listCtrl = ScrollController();

  static String _k(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Party list: every given party + any party that only has transactions.
  late final List<PartyListRow> _all = () {
    final m = <String, PartyListRow>{for (final p in widget.parties) _k(p.name): p};
    for (final t in widget.txns) {
      if (t.party.trim().isEmpty || t.party.trim() == '-') continue;
      m.putIfAbsent(_k(t.party), () => PartyListRow(name: t.party.trim()));
    }
    return m.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }();

  @override
  void initState() {
    super.initState();
    // Scroll the list to the opened party.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final i = _all.indexWhere((p) => _k(p.name) == _k(_selected));
      if (i > 3 && _listCtrl.hasClients) {
        _listCtrl.jumpTo(((i - 3) * 46.0).clamp(0, _listCtrl.position.maxScrollExtent));
      }
    });
  }

  @override
  void dispose() {
    _partySearch.dispose();
    _txSearch.dispose();
    _listCtrl.dispose();
    super.dispose();
  }

  PartyListRow get _party =>
      _all.where((p) => _k(p.name) == _k(_selected)).firstOrNull ?? PartyListRow(name: _selected);

  List<TxnRow> get _tx {
    final q = _txSearch.text.trim().toLowerCase();
    return widget.txns
        .where((t) => _k(t.party) == _k(_selected) && t.type != 'Estimate')
        .where((t) =>
    q.isEmpty ||
        '${t.type} ${t.ref} ${t.paymentType} ${t.status} ${t.total.toStringAsFixed(2)}'.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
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

  Future<void> _excel(PartyListRow p, List<TxnRow> tx) => _run(() async {
    final book = xl.Excel.createExcel();
    final sh = book['Transactions'];
    xl.CellValue t(String s) => xl.TextCellValue(s);
    xl.CellValue n(double v) => xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
    sh.appendRow([t(p.name)]);
    sh.appendRow([t('Phone: ${p.phone}'), t('Address: ${p.address}')]);
    sh.appendRow([t('')]);
    sh.appendRow([for (final h in ['Type', 'Number', 'Date', 'Total', 'Balance', 'Status', 'Payment Type']) t(h)]);
    for (final r in tx) {
      sh.appendRow([t(r.type), t(r.ref), t(_d.format(r.date)), n(r.total), n(r.balance), t(r.status), t(r.paymentType)]);
    }
    for (var c = 0; c < 7; c++) {
      sh.setColumnWidth(c, c == 0 ? 22 : 15);
    }
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    await ExcelExportService.download(
        book.encode() ?? <int>[], 'Party_${p.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}_Transactions.xlsx');
    _snack('Excel exported (${tx.length} transactions)');
  }, 'Excel export failed');

  Future<void> _print(PartyListRow p, List<TxnRow> tx) => _run(() async {
    final nf = NumberFormat('#,##,##0.00', 'en_IN');
    const navy = PdfColor.fromInt(0xFF0A1628);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(26),
      build: (_) => [
        pw.Text('Chennai Drone Academy', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
        pw.Text(p.name, style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: navy)),
        pw.Text([if (p.phone.isNotEmpty) p.phone, if (p.address.isNotEmpty) p.address, if (p.gstin.isNotEmpty) 'GSTIN ${p.gstin}'].join('  ·  '),
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: ['Type', 'Number', 'Date', 'Total', 'Balance', 'Status'],
          data: [
            for (final r in tx) [r.type, r.ref, _d.format(r.date), nf.format(r.total), nf.format(r.balance), r.status],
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

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kNavy,
        foregroundColor: Colors.white,
        title: const Text('Parties', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 320, child: _card(_list())),
          const SizedBox(width: 8),
          Expanded(child: _details()),
        ]),
      ),
    );
  }

  Widget _card(Widget child) => Container(
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), border: Border.all(color: kBorder)),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  Widget _list() {
    final q = _partySearch.text.trim().toLowerCase();
    final list = _all.where((p) => q.isEmpty || p.name.toLowerCase().contains(q) || p.phone.contains(q)).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          height: 38,
          child: TextField(
            controller: _partySearch,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: kText, fontSize: 13),
            cursorColor: kBlue,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kSub),
              hintText: 'Search Party Name',
              hintStyle: const TextStyle(color: kSub, fontSize: 12.5),
              filled: true,
              fillColor: Colors.white,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 9),
              enabledBorder:
              OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: kBorder)),
              focusedBorder:
              OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: kBlue)),
            ),
          ),
        ),
      ),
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
          controller: _listCtrl,
          itemCount: list.length,
          itemExtent: 46,
          itemBuilder: (_, i) {
            final p = list[i];
            final on = _k(p.name) == _k(_selected);
            final pay = p.payable > 0.005 && p.receivable <= 0.005;
            return InkWell(
              onTap: () => setState(() {
                _selected = p.name;
                _txSearch.clear();
              }),
              child: Container(
                color: on ? const Color(0xFFCFE3F6) : (i.isOdd ? const Color(0xFFFAFBFD) : Colors.white),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.centerLeft,
                child: Row(children: [
                  Expanded(
                    child: Text(p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: kText, fontSize: 13, fontWeight: on ? FontWeight.w700 : FontWeight.w400)),
                  ),
                  Text((pay ? p.payable : p.receivable).toStringAsFixed(2),
                      style: TextStyle(color: pay ? kRed : kGreen, fontSize: 13)),
                ]),
              ),
            );
          },
        ),
      ),
    ]);
  }

  Widget _details() {
    final p = _party;
    final tx = _tx;
    Widget info(String label, String value) => Padding(
      padding: const EdgeInsets.only(right: 30, top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: const TextStyle(color: kSub, fontSize: 11.5)),
        const SizedBox(height: 2),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(value.isEmpty ? '---' : value,
              maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kText, fontSize: 13)),
        ),
      ]),
    );
    final pay = p.payable > 0.005 && p.receivable <= 0.005;
    final bal = pay ? p.payable : p.receivable;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _card(Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Flexible(
              child: Text(p.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: kText, fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.edit_note_rounded, size: 20, color: kBlue),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                  color: (pay ? kRed : kGreen).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)),
              child: Text('${pay ? 'Payable' : 'Receivable'}: ${_money.format(bal)}',
                  style: TextStyle(color: pay ? kRed : kGreen, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
          ]),
          Wrap(children: [
            info('Phone Number', p.phone),
            if (p.email.isNotEmpty) info('Email', p.email),
            info('Billing Address', p.address),
            if (p.gstin.isNotEmpty) info('GSTIN', p.gstin),
          ]),
        ]),
      )),
      const SizedBox(height: 8),
      Expanded(
        child: _card(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(children: [
              Text('Transactions (${tx.length})',
                  style: const TextStyle(color: kText, fontSize: 15, fontWeight: FontWeight.w600)),
              const Spacer(),
              if (_showTxSearch)
                SizedBox(
                  width: 200,
                  height: 32,
                  child: TextField(
                    controller: _txSearch,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(color: kText, fontSize: 12.5),
                    cursorColor: kBlue,
                    decoration: InputDecoration(
                      hintText: 'Search',
                      hintStyle: const TextStyle(color: kSub, fontSize: 12),
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: kBorder)),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: kBlue)),
                    ),
                  ),
                ),
              IconButton(
                tooltip: 'Search',
                icon: Icon(_showTxSearch ? Icons.close_rounded : Icons.search_rounded, size: 21, color: kSub),
                onPressed: () => setState(() {
                  _showTxSearch = !_showTxSearch;
                  if (!_showTxSearch) _txSearch.clear();
                }),
              ),
              IconButton(
                tooltip: 'Print',
                icon: const Icon(Icons.print_outlined, size: 21, color: kSub),
                onPressed: _busy ? null : () => _print(p, tx),
              ),
              IconButton(
                tooltip: 'Excel',
                icon: const Icon(Icons.grid_on_rounded, size: 21, color: Color(0xFF1E9E48)),
                onPressed: _busy ? null : () => _excel(p, tx),
              ),
            ]),
          ),
          Container(
            color: kHead,
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              for (final h in _cols)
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
        ])),
      ),
    ]);
  }

  static const _cols = [
    ('Type', 14, false),
    ('Number', 11, true),
    ('Date', 12, false),
    ('Total', 14, true),
    ('Balance/ Unused', 14, true),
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
    final hasDoc = t.invoice != null || t.purchase != null;
    final file = '${t.type.replaceAll(' ', '_')}_${t.ref.isEmpty ? DateFormat('dd-MM-yyyy').format(t.date) : t.ref}.pdf';
    Future<Uint8List> pdf() =>
        t.invoice != null ? InvoicePdfService.generate(t.invoice!) : PurchasePdfService.generate(t.purchase!);
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: i.isOdd ? const Color(0xFFFAFBFD) : Colors.white,
        border: const Border(bottom: BorderSide(color: Color(0xFFEEF1F5))),
      ),
      child: Row(children: [
        cell(0, t.type),
        cell(1, t.ref),
        cell(2, _d.format(t.date)),
        cell(3, _money.format(t.total)),
        cell(4, _money.format(t.balance), color: t.balance > 0.01 ? kRed : kText),
        cell(5, t.status, color: _stColor(t.status)),
        Expanded(
          flex: _cols[6].$2,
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
}
