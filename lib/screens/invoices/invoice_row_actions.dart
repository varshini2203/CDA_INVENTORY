// lib/screens/invoices/invoice_row_actions.dart
//
// Vyapar-style "⋮" actions for one sale invoice:
//   View/Edit · Generate e-Invoice · Convert To Return ·
//   Preview Delivery Challan · Payment History · Cancel Invoice · Delete ·
//   Duplicate · Open PDF · Preview · Print · View History
//
// Holds the popups those actions open:
//   • PdfPreviewPopup  — "Preview" box with Open PDF / Print / Save PDF /
//                        Email PDF / Close (used for invoice + challan)
//   • payment history, view history, e-invoice info
//   (Convert To Return opens CreditNoteFromInvoiceScreen)

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/services/excel_export_service.dart' show ExcelExportService;

/// Menu values, in Vyapar's order.
class InvoiceMenu {
  static const viewEdit = 'view_edit';
  static const eInvoice = 'e_invoice';
  static const toReturn = 'to_return';
  static const challan = 'challan';
  static const payments = 'payments';
  static const cancel = 'cancel';
  static const delete = 'delete';
  static const duplicate = 'duplicate';
  static const openPdf = 'open_pdf';
  static const preview = 'preview';
  static const print = 'print';
  static const history = 'history';

  static const List<(String, String, IconData)> items = [
    (viewEdit, 'View/Edit', Icons.edit_note_rounded),
    (eInvoice, 'Generate e-Invoice', Icons.qr_code_2_rounded),
    (toReturn, 'Convert To Return', Icons.assignment_return_rounded),
    (challan, 'Preview Delivery Challan', Icons.local_shipping_outlined),
    (payments, 'Payment History', Icons.payments_outlined),
    (cancel, 'Cancel Invoice', Icons.block_rounded),
    (delete, 'Delete', Icons.delete_outline_rounded),
    (duplicate, 'Duplicate', Icons.copy_all_rounded),
    (openPdf, 'Open PDF', Icons.picture_as_pdf_outlined),
    (preview, 'Preview', Icons.visibility_outlined),
    (print, 'Print', Icons.print_outlined),
    (history, 'View History', Icons.history_rounded),
  ];
}

const Color _kText = Color(0xFF1F2937);
const Color _kSub = Color(0xFF6B7280);
const Color _kRed = Color(0xFFE94D5F);
const Color _kGreen = Color(0xFF00B894);
const Color _kBorder = Color(0xFFE3E7EE);

String _ddmmyyyy(DateTime? d) => d == null
    ? '--'
    : '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

String _rs(double v) => '₹${v.toStringAsFixed(2)}';

// ═══════════════════════════════════════════════════════════════════════════
// PDF "Preview" popup — Open PDF · Print · Save PDF · Email PDF · Close
// ═══════════════════════════════════════════════════════════════════════════
class PdfPreviewPopup extends StatelessWidget {
  final String title;
  final String fileName;
  final String emailSubject;
  final Future<Uint8List> Function() buildPdf;

  const PdfPreviewPopup({
    super.key,
    required this.title,
    required this.fileName,
    required this.emailSubject,
    required this.buildPdf,
  });

  static Future<void> show(
      BuildContext context, {
        required String title,
        required String fileName,
        required String emailSubject,
        required Future<Uint8List> Function() build,
      }) {
    return showDialog<void>(
      context: context,
      routeSettings: const RouteSettings(name: 'PDF Preview'),
      builder: (_) => PdfPreviewPopup(title: title, fileName: fileName, emailSubject: emailSubject, buildPdf: build),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    Future<Uint8List>? cached;
    Future<Uint8List> bytes() => cached ??= buildPdf();

    void snack(String m, {bool error = false}) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m),
        backgroundColor: error ? _kRed : _kGreen,
        behavior: SnackBarBehavior.floating,
      ));
    }

    Widget btn(String label, VoidCallback onTap, {bool filled = false}) => Padding(
      padding: const EdgeInsets.only(left: 8),
      child: filled
          ? ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: _kRed,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
      )
          : OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: _kRed,
          side: const BorderSide(color: _kRed),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
      ),
    );

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: EdgeInsets.symmetric(horizontal: size.width < 700 ? 8 : 40, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 980, maxHeight: size.height * 0.94),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 6, 10),
            child: Row(children: [
              Expanded(
                child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _kText)),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close_rounded, color: _kSub),
                onPressed: () => Navigator.pop(context),
              ),
            ]),
          ),
          const Divider(height: 1, color: _kBorder),
          Flexible(
            child: Container(
              color: const Color(0xFFF1F3F6),
              child: PdfPreview(
                build: (_) => bytes(),
                useActions: false,
                canChangePageFormat: false,
                canChangeOrientation: false,
                canDebug: false,
                pdfFileName: fileName,
                loadingWidget: const Center(child: CircularProgressIndicator()),
              ),
            ),
          ),
          const Divider(height: 1, color: _kBorder),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 16, 12),
            child: Wrap(alignment: WrapAlignment.end, runSpacing: 8, children: [
              btn('Open PDF', () async {
                try {
                  await Printing.sharePdf(bytes: await bytes(), filename: fileName);
                } catch (e) {
                  snack('Could not open PDF: $e', error: true);
                }
              }),
              btn('Print', () async {
                try {
                  final b = await bytes();
                  await Printing.layoutPdf(name: fileName, onLayout: (_) async => b);
                } catch (e) {
                  snack('Could not print: $e', error: true);
                }
              }),
              btn('Save PDF', () async {
                try {
                  await ExcelExportService.download(await bytes(), fileName);
                  snack('Saved $fileName');
                } catch (e) {
                  snack('Could not save: $e', error: true);
                }
              }),
              btn('Email PDF', () async {
                try {
                  await SharePlus.instance.share(ShareParams(
                    files: [XFile.fromData(await bytes(), name: fileName, mimeType: 'application/pdf')],
                    subject: emailSubject,
                    text: emailSubject,
                  ));
                } catch (e) {
                  snack('Could not share: $e', error: true);
                }
              }),
              btn('Close', () => Navigator.pop(context), filled: true),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Payment History — Vyapar style table
// ═══════════════════════════════════════════════════════════════════════════
Widget _tableHead(List<String> cols, List<int> flex, {Set<int> right = const {}}) => Container(
  color: const Color(0xFFF7F9FC),
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  child: Row(children: [
    for (var i = 0; i < cols.length; i++)
      Expanded(
        flex: flex[i],
        child: Text(cols[i],
            textAlign: right.contains(i) ? TextAlign.right : TextAlign.left,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _kSub, letterSpacing: 0.3)),
      ),
  ]),
);

Widget _tableRow(List<String> cells, List<int> flex, {Set<int> right = const {}, bool bold = false}) => Container(
  decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder))),
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    for (var i = 0; i < cells.length; i++)
      Expanded(
        flex: flex[i],
        child: Text(cells[i],
            textAlign: right.contains(i) ? TextAlign.right : TextAlign.left,
            style: TextStyle(fontSize: 12.5, color: _kText, fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
      ),
  ]),
);

Widget _vyaparDialog(BuildContext ctx, {required String title, required Widget child, double width = 620}) => Dialog(
  backgroundColor: Colors.white,
  surfaceTintColor: Colors.white,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  child: ConstrainedBox(
    constraints: BoxConstraints(maxWidth: width, maxHeight: MediaQuery.of(ctx).size.height * 0.85),
    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 6, 10),
        child: Row(children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _kText))),
          IconButton(icon: const Icon(Icons.close_rounded, color: _kSub), onPressed: () => Navigator.pop(ctx)),
        ]),
      ),
      const Divider(height: 1, color: _kBorder),
      Flexible(child: child),
    ]),
  ),
);

Future<void> showPaymentHistoryDialog(BuildContext context, Invoice inv) {
  final pays = [...inv.payments]..sort((a, b) => a.date.compareTo(b.date));
  final invDate = inv.purchaseDateTime ?? inv.addedAt;
  bool sameDay(DateTime a, DateTime? b) => b != null && a.year == b.year && a.month == b.month && a.day == b.day;
  final received = inv.status == 'Paid' && pays.isEmpty ? inv.displayAmount : inv.amountPaid;
  final balance = inv.status == 'Paid' && pays.isEmpty ? 0.0 : inv.balanceDue;
  const flex = [3, 3, 3, 3];
  const right = {3};
  final party = (inv.customer?.name.isNotEmpty == true) ? inv.customer!.name : inv.vendorName;

  return showDialog<void>(
    context: context,
    builder: (ctx) => _vyaparDialog(
      ctx,
      title: 'Payment History',
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 28, runSpacing: 8, children: [
            _info('Invoice No.', inv.invoiceNo),
            _info('Party', party),
            _info('Invoice Date', _ddmmyyyy(invDate)),
            _info('Total Amount', _rs(inv.displayAmount)),
          ]),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(border: Border.all(color: _kBorder), borderRadius: BorderRadius.circular(6)),
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _tableHead(const ['DATE', 'TYPE', 'PAYMENT TYPE', 'AMOUNT'], flex, right: right),
              if (pays.isEmpty && inv.status == 'Paid')
                _tableRow([_ddmmyyyy(invDate), 'Sale (Received)', inv.paymentMode, _rs(inv.displayAmount)], flex, right: right)
              else if (pays.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No payment received yet', textAlign: TextAlign.center, style: TextStyle(color: _kSub)),
                )
              else
                for (var i = 0; i < pays.length; i++)
                  _tableRow([
                    _ddmmyyyy(pays[i].date),
                    i == 0 && sameDay(pays[i].date, invDate) ? 'Sale (Received)' : 'Payment-In',
                    pays[i].method,
                    _rs(pays[i].amount),
                  ], flex, right: right),
            ]),
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 280,
              child: Column(children: [
                _kv('Total Amount', _rs(inv.displayAmount)),
                _kv('Total Received', _rs(received), color: _kGreen),
                _kv('Balance Due', _rs(balance), color: balance > 0.01 ? _kRed : _kGreen),
              ]),
            ),
          ),
        ]),
      ),
    ),
  );
}

Widget _info(String k, String v) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
  Text(k, style: const TextStyle(fontSize: 11, color: _kSub)),
  const SizedBox(height: 2),
  Text(v, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: _kText)),
]);

Widget _kv(String k, String v, {Color color = _kText}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 3),
  child: Row(children: [
    Expanded(child: Text(k, style: const TextStyle(color: _kSub))),
    Text(v, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
  ]),
);

// ═══════════════════════════════════════════════════════════════════════════
// Generate e-Invoice (needs IRP access — explained honestly)
// ═══════════════════════════════════════════════════════════════════════════
Future<void> showEInvoiceInfo(BuildContext context, Invoice inv) {
  final party = (inv.customer?.name.isNotEmpty == true) ? inv.customer!.name : inv.vendorName;
  return showDialog<void>(
    context: context,
    builder: (ctx) => _vyaparDialog(
      ctx,
      title: 'Generate e-Invoice',
      width: 560,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 28, runSpacing: 10, children: [
            _info('Invoice No.', inv.invoiceNo),
            _info('Party', party),
            _info('Party GSTIN', (inv.customer?.gstin ?? '').isEmpty ? 'Not entered' : inv.customer!.gstin!.toUpperCase()),
            _info('Amount', _rs(inv.displayAmount)),
          ]),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF4E5),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFFFFD8A8)),
            ),
            child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline_rounded, color: Color(0xFFB7791F), size: 18),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'IRN status: Not generated.\n\n'
                      'An e-Invoice (IRN + signed QR) is issued by the government Invoice Registration Portal (IRP). '
                      'This app is not connected to the IRP yet. To turn it on, the business needs e-Invoice API access '
                      '(GSP / IRP API user ID and password). After that, this button can send the invoice and save the IRN.',
                  style: TextStyle(color: Color(0xFF8A5A00), height: 1.4, fontSize: 12.5),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(backgroundColor: _kRed, foregroundColor: Colors.white, shape: const StadiumBorder()),
              child: const Text('Close'),
            ),
          ),
        ]),
      ),
    ),
  );
}

// ═══════════════════════════════════════════════════════════════════════════
// View History — Vyapar "Transaction History" table (from activity logs)
// ═══════════════════════════════════════════════════════════════════════════
Future<void> showInvoiceHistoryDialog(BuildContext context, Invoice inv) {
  Future<List<Map<String, dynamic>>> load() async {
    final col = FirebaseFirestore.instance.collection('activity_logs');
    final names = [inv.invoiceNo, '${inv.invoiceNo} — Payment'];
    final out = <Map<String, dynamic>>[];
    for (final n in names) {
      final snap = await col.where('module', isEqualTo: 'Invoices').where('itemName', isEqualTo: n).get();
      out.addAll(snap.docs.map((d) => d.data()));
    }
    out.sort((a, b) {
      final ta = a['timestamp'], tb = b['timestamp'];
      final da = ta is Timestamp ? ta.toDate() : DateTime(2000);
      final db = tb is Timestamp ? tb.toDate() : DateTime(2000);
      return db.compareTo(da);
    });
    return out;
  }

  String when(dynamic t) {
    if (t is! Timestamp) return '--';
    final d = t.toDate();
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${_ddmmyyyy(d)}\n${h.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} ${d.hour >= 12 ? 'PM' : 'AM'}';
  }

  String actionLabel(Map<String, dynamic> m) {
    final a = (m['action'] ?? '').toString();
    final item = (m['itemName'] ?? '').toString();
    if (item.endsWith('— Payment')) return 'Payment added';
    switch (a) {
      case 'added':
        return 'Created';
      case 'edited':
        return 'Edited';
      case 'deleted':
        return 'Deleted';
      default:
        return (m['label'] ?? a).toString();
    }
  }

  String changes(Map<String, dynamic> m) {
    final c = m['changes'];
    if (c is! Map || c.isEmpty) return (m['details'] ?? '').toString().isEmpty ? '--' : m['details'].toString();
    final parts = <String>[];
    c.forEach((k, v) {
      if (v is Map && v.containsKey('old') && v.containsKey('new')) {
        final o = v['old'], n = v['new'];
        parts.add(o == null ? '$k: $n' : '$k: $o → $n');
      } else {
        parts.add('$k: $v');
      }
    });
    return parts.take(6).join('\n');
  }

  const flex = [3, 2, 3, 6];

  return showDialog<void>(
    context: context,
    builder: (ctx) => _vyaparDialog(
      ctx,
      title: 'Transaction History · ${inv.invoiceNo}',
      width: 760,
      child: SizedBox(
        height: 440,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: load(),
          builder: (c, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Center(child: Text('Could not load history: ${snap.error}', style: const TextStyle(color: _kRed)));
            }
            final list = snap.data ?? const [];
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Container(
                decoration: BoxDecoration(border: Border.all(color: _kBorder), borderRadius: BorderRadius.circular(6)),
                clipBehavior: Clip.antiAlias,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _tableHead(const ['DATE & TIME', 'ACTION', 'DONE BY', 'DETAILS'], flex),
                  Expanded(
                    child: list.isEmpty
                        ? Center(
                      child: Text(
                        inv.addedBy == null
                            ? 'No history saved for this invoice.'
                            : 'Created by ${inv.addedBy}${inv.addedAt != null ? ' on ${_ddmmyyyy(inv.addedAt)}' : ''}.\nNo other history saved.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _kSub),
                      ),
                    )
                        : ListView(children: [
                      for (final m in list)
                        _tableRow([when(m['timestamp']), actionLabel(m), (m['userName'] ?? '--').toString(), changes(m)], flex),
                    ]),
                  ),
                ]),
              ),
            );
          },
        ),
      ),
    ),
  );
}