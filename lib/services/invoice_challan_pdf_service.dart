// lib/services/invoice_challan_pdf_service.dart
//
// Delivery Challan PDF — same layout as Vyapar's "Preview Delivery Challan":
//
//                       Delivery Challan
//   [logo]                                    SKYLYNK
//                                             address · phone · email · GSTIN · state
//   ┌ Bill To ─────────────────┬ Invoice Details ─────────────┐
//   │ Customer / contact / addr │ Invoice No · Date            │
//   ├ # │ Item name │ HSN/SAC │ Quantity ────────────────────────┤
//   │ … rows …                                    Total  qty  │
//   ├ Description ────────────────────────────────────────────┤
//   ├ Terms and Conditions ────────────────────────────────────┤
//   ├ Received By ───────────┬ Delivered By ──────┬ For: SKYLYNK│
//   │ Name/Comment/Date/Sign  │ Name/Comment/Date…  │ signature   │
//   │                         │                     │ Authorized  │
//   └──────────────────────────────────────────────────────────┘
//
// No prices on a delivery challan (goods only).

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:cda_inventory/constants/signature_data.dart';
import 'package:cda_inventory/models/invoice.dart';
import 'pdf_doc_theme.dart';

class InvoiceChallanPdfService {
  InvoiceChallanPdfService._();

  // Same company details as the tax invoice PDF.
  static const _companyName = 'SKYLYNK';
  static const _companyAddressLine = 'No 63 West Karikalan Street, Adambakkam , Chennai';
  static const _companyPhone = '9566145003';
  static const _companyEmail = 'Info@chennaidroneacademy.com';
  static const _companyGstin = '33FISPK9632P1Z9';
  static const _companyState = '33-Tamil Nadu';

  static const _ink = PdfColor.fromInt(0xFF111827);
  static const _muted = PdfColor.fromInt(0xFF4B5563);
  static const _line = PdfColor.fromInt(0xFF9CA3AF);

  static Uint8List? _logo;

  static Future<Uint8List?> _loadLogo() async {
    if (_logo != null) return _logo;
    try {
      final d = await rootBundle.load('assets/images/skylynk.jpg');
      _logo = d.buffer.asUint8List();
    } catch (_) {
      _logo = null;
    }
    return _logo;
  }

  static String _date(DateTime? d) => d == null
      ? ''
      : '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  static String _qty(num v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  static Future<Uint8List> generate(Invoice inv, {PdfDocTheme theme = const PdfDocTheme()}) async {
    if (theme.isThermal) return _thermal(inv, theme);
    final th = theme;
    final barFill = th.barFill;
    final barText = th.barText;
    final logo = await _loadLogo();
    Uint8List? sign;
    try {
      sign = base64Decode(kSignatureBase64.replaceAll(RegExp(r'\s'), ''));
    } catch (_) {
      sign = null;
    }

    final customer = inv.customer;
    final party = (customer?.name.isNotEmpty == true) ? customer!.name : inv.vendorName;

    // Items: line items, or the old single-product invoice.
    final items = <({String name, String hsn, String qty})>[];
    num totalQty = 0;
    if (inv.usesLineItems) {
      for (final li in inv.lineItems) {
        if (li.description.trim().isEmpty) continue;
        final unit = (li.unit.isEmpty || li.unit == 'NONE') ? '' : ' ${li.unit}';
        items.add((name: li.description.trim(), hsn: li.hsnCode ?? '', qty: '${_qty(li.quantity)}$unit'));
        totalQty += li.quantity;
      }
    } else if (inv.productName.isNotEmpty) {
      items.add((name: inv.productName, hsn: '', qty: _qty(inv.quantity)));
      totalQty += inv.quantity;
    }

    pw.Widget bar(String text, {pw.TextAlign align = pw.TextAlign.left}) => pw.Container(
      decoration: pw.BoxDecoration(
        color: barFill,
        border: barFill == null ? pw.Border(bottom: pw.BorderSide(color: th.accent, width: 1)) : null,
      ),
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      child: pw.Text(text,
          textAlign: align,
          style: pw.TextStyle(color: barText, fontSize: 9, fontWeight: pw.FontWeight.bold)),
    );

    pw.Widget small(String t, {bool bold = false, PdfColor color = _ink}) => pw.Text(t,
        style: pw.TextStyle(fontSize: 8.5, color: color, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal));

    final border = pw.Border.all(color: _line, width: 0.6);

    pw.Widget signBox(String title) => pw.Container(
      decoration: pw.BoxDecoration(border: pw.Border(right: pw.BorderSide(color: _line, width: 0.6))),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        bar(title),
        pw.Padding(
          padding: const pw.EdgeInsets.fromLTRB(5, 6, 5, 6),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            for (final l in ['Name', 'Comment', 'Date', 'Signature'])
              pw.Padding(padding: const pw.EdgeInsets.only(bottom: 7), child: small('$l:')),
          ]),
        ),
      ]),
    );

    final doc = pw.Document(title: 'Delivery Challan ${inv.invoiceNo}');
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Center(
          child: pw.Text('Delivery Challan',
              style: pw.TextStyle(
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold,
                  color: th.kind == PdfThemeKind.classic ? th.accent : _ink)),
        ),
        pw.SizedBox(height: 8),
        pw.Container(
          decoration: pw.BoxDecoration(border: th.boxed ? border : null),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
            // ── Company header ───────────────────────────────────────────
            if (th.kind == PdfThemeKind.modern)
              pw.Container(
                color: th.accent,
                padding: const pw.EdgeInsets.all(10),
                child: pw.Row(children: [
                  if (logo != null)
                    pw.Container(
                      color: PdfColors.white,
                      padding: const pw.EdgeInsets.all(3),
                      child: pw.Image(pw.MemoryImage(logo), width: 60, height: 40, fit: pw.BoxFit.contain),
                    ),
                  pw.Spacer(),
                  pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                    pw.Text(_companyName, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: PdfColors.white)),
                    small(_companyAddressLine, color: PdfColors.white),
                    small('Phone no.: $_companyPhone  Email: $_companyEmail', color: PdfColors.white),
                    small('GSTIN: $_companyGstin, State: $_companyState', color: PdfColors.white),
                  ]),
                ]),
              )
            else
              pw.Padding(
                padding: const pw.EdgeInsets.all(8),
                child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  if (logo != null)
                    pw.Image(pw.MemoryImage(logo), width: 70, height: 46, fit: pw.BoxFit.contain)
                  else
                    pw.SizedBox(width: 70),
                  pw.Spacer(),
                  pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                    pw.Text(_companyName,
                        style: pw.TextStyle(
                            fontSize: 14,
                            fontWeight: pw.FontWeight.bold,
                            color: th.kind == PdfThemeKind.classic ? th.accent : _ink)),
                    pw.SizedBox(height: 2),
                    small(_companyAddressLine, color: _muted),
                    small('Phone no.: $_companyPhone  Email: $_companyEmail', color: _muted),
                    small('GSTIN: $_companyGstin, State: $_companyState', color: _muted),
                  ]),
                ]),
              ),
            // ── Bill To | Invoice Details ────────────────────────────────
            pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Expanded(
                child: pw.Container(
                  decoration: pw.BoxDecoration(border: pw.Border(right: pw.BorderSide(color: _line, width: 0.6))),
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                    bar('Bill To'),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(5),
                      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                        small(party, bold: true),
                        if ((customer?.billingAddress ?? '').isNotEmpty) small(customer!.billingAddress!),
                        if ((customer?.phone ?? '').isNotEmpty) small('Contact No. : ${customer!.phone}'),
                        if ((customer?.gstin ?? '').isNotEmpty) small('GSTIN : ${customer!.gstin!.toUpperCase()}'),
                      ]),
                    ),
                  ]),
                ),
              ),
              pw.Expanded(
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                  bar('Invoice Details', align: pw.TextAlign.right),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(5),
                    child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                      small('Invoice No. : ${inv.invoiceNo}'),
                      small('Date : ${_date(inv.purchaseDateTime ?? inv.addedAt)}'),
                      if ((customer?.placeOfSupply ?? '').isNotEmpty) small('Place of supply : ${customer!.placeOfSupply}'),
                    ]),
                  ),
                ]),
              ),
            ]),
            // ── Items ────────────────────────────────────────────────────
            pw.Table(
              border: pw.TableBorder(
                horizontalInside: pw.BorderSide(color: _line, width: 0.4),
                verticalInside: pw.BorderSide(color: _line, width: 0.4),
                top: pw.BorderSide(color: _line, width: 0.6),
              ),
              columnWidths: const {
                0: pw.FixedColumnWidth(26),
                1: pw.FlexColumnWidth(5),
                2: pw.FlexColumnWidth(2),
                3: pw.FlexColumnWidth(2),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(
                    color: barFill,
                    border: barFill == null ? pw.Border(bottom: pw.BorderSide(color: th.accent, width: 1)) : null,
                  ),
                  children: [
                    for (final h in ['#', 'Item name', 'HSN/ SAC', 'Quantity'])
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(4),
                        child: pw.Text(h,
                            textAlign: h == 'Quantity' ? pw.TextAlign.right : pw.TextAlign.left,
                            style: pw.TextStyle(color: barText, fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
                      ),
                  ],
                ),
                for (var i = 0; i < items.length; i++)
                  pw.TableRow(children: [
                    pw.Padding(padding: const pw.EdgeInsets.all(4), child: small('${i + 1}')),
                    pw.Padding(padding: const pw.EdgeInsets.all(4), child: small(items[i].name, bold: true)),
                    pw.Padding(padding: const pw.EdgeInsets.all(4), child: small(items[i].hsn)),
                    pw.Padding(
                        padding: const pw.EdgeInsets.all(4),
                        child: pw.Text(items[i].qty, textAlign: pw.TextAlign.right, style: const pw.TextStyle(fontSize: 8.5, color: _ink))),
                  ]),
                pw.TableRow(children: [
                  pw.SizedBox(),
                  pw.Padding(padding: const pw.EdgeInsets.all(4), child: small('Total', bold: true)),
                  pw.SizedBox(),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Text(_qty(totalQty),
                        textAlign: pw.TextAlign.right,
                        style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: _ink)),
                  ),
                ]),
              ],
            ),
            // ── Description / Terms ──────────────────────────────────────
            bar('Description'),
            pw.Padding(
              padding: const pw.EdgeInsets.all(5),
              child: small((inv.notes ?? '').trim().isEmpty ? '-' : inv.notes!.trim()),
            ),
            bar('Terms and Conditions'),
            pw.Padding(
              padding: const pw.EdgeInsets.all(5),
              child: small((inv.termsNotes ?? '').trim().isEmpty ? 'Thanks for doing business with us!' : inv.termsNotes!.trim()),
            ),
            // ── Received By | Delivered By | For company ─────────────────
            pw.Container(
              decoration: pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: _line, width: 0.6))),
              child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Expanded(flex: 3, child: signBox('Received By')),
                pw.Expanded(flex: 3, child: signBox('Delivered By')),
                pw.Expanded(
                  flex: 3,
                  child: pw.Padding(
                    padding: const pw.EdgeInsets.all(6),
                    child: pw.Column(children: [
                      small('For : $_companyName'),
                      pw.SizedBox(height: 4),
                      if (sign != null)
                        pw.Image(pw.MemoryImage(sign), height: 34, fit: pw.BoxFit.contain)
                      else
                        pw.SizedBox(height: 34),
                      pw.SizedBox(height: 6),
                      small('Authorized Signatory', bold: true),
                    ]),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ]),
    ));
    return doc.save();
  }

  // ── Thermal delivery slip (roll 80mm / 57mm) ───────────────────────────
  static Future<Uint8List> _thermal(Invoice inv, PdfDocTheme th) async {
    final narrow = th.kind == PdfThemeKind.thermal58;
    final fs = narrow ? 7.0 : 8.0;
    final customer = inv.customer;
    final party = (customer?.name.isNotEmpty == true) ? customer!.name : inv.vendorName;
    pw.Widget t(String s, {bool bold = false, pw.TextAlign align = pw.TextAlign.left, double? size}) => pw.Text(s,
        textAlign: align,
        style: pw.TextStyle(fontSize: size ?? fs, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal));
    pw.Widget dash() => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Text('-' * (narrow ? 34 : 48), style: pw.TextStyle(fontSize: fs, color: PdfColors.grey700)),
    );
    pw.Widget kv(String k, String v, {bool bold = false}) => pw.Row(children: [
      pw.Expanded(child: t(k, bold: bold)),
      t(v, bold: bold, align: pw.TextAlign.right),
    ]);
    final lines = <pw.Widget>[];
    num total = 0;
    if (inv.usesLineItems) {
      for (final li in inv.lineItems) {
        if (li.description.trim().isEmpty) continue;
        total += li.quantity;
        lines.add(kv(li.description.trim(), _qty(li.quantity)));
      }
    } else if (inv.productName.isNotEmpty) {
      total = inv.quantity;
      lines.add(kv(inv.productName, _qty(inv.quantity)));
    }
    final doc = pw.Document(title: 'Delivery Challan ${inv.invoiceNo}');
    doc.addPage(pw.Page(
      pageFormat: th.thermalFormat,
      margin: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        t(_companyName, bold: true, align: pw.TextAlign.center, size: fs + 4),
        t(_companyAddressLine, align: pw.TextAlign.center),
        t('Ph: $_companyPhone', align: pw.TextAlign.center),
        dash(),
        t('DELIVERY CHALLAN', bold: true, align: pw.TextAlign.center),
        kv('Invoice No:', inv.invoiceNo),
        kv('Date:', _date(inv.purchaseDateTime ?? inv.addedAt)),
        t('Deliver To: $party'),
        if ((customer?.phone ?? '').isNotEmpty) t('Ph: ${customer!.phone}'),
        dash(),
        kv('Item', 'Qty', bold: true),
        ...lines,
        dash(),
        kv('Total Qty', _qty(total), bold: true),
        dash(),
        pw.SizedBox(height: 14),
        t('Received By: ____________________'),
        pw.SizedBox(height: 10),
        t('For $_companyName  (Authorized Signatory)', align: pw.TextAlign.center),
      ]),
    ));
    return doc.save();
  }
}