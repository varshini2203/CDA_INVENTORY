// lib/services/invoice_vyapar_pdf_service.dart
//
// Vyapar-style "Tax Invoice" PDF — same theme as the Delivery Challan
// (cyan-blue bars, boxed layout). Used by the Sale Invoices ⋮ menu:
// Preview · Open PDF · Print.
//
//                         Tax Invoice
//   [logo]                                  SKYLYNK + address/phone/GSTIN
//   Bill To                        | Invoice Details
//   # | Item name | HSN/SAC | Qty | Price/unit | Discount | GST | Amount
//   Total
//   Invoice Amount In Words        | Amounts (Sub Total, GST, Shipping,
//   Terms and Conditions           |  Round off, Total, Received, Balance)
//   Bank Details                   | For: SKYLYNK · signature · Authorized Signatory

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:cda_inventory/constants/signature_data.dart';
import 'package:cda_inventory/models/invoice.dart';
import 'pdf_doc_theme.dart';

class InvoiceVyaparPdfService {
  InvoiceVyaparPdfService._();

  static const _companyName = 'SKYLYNK';
  static const _companyAddressLine = 'No 63 West Karikalan Street, Adambakkam , Chennai';
  static const _companyPhone = '9566145003';
  static const _companyEmail = 'Info@chennaidroneacademy.com';
  static const _companyGstin = '33FISPK9632P1Z9';
  static const _companyState = '33-Tamil Nadu';

  static const _bankName = 'INDIAN BANK, NANDHIVARAM';
  static const _bankAccountNo = '7192409057';
  static const _bankIfsc = 'IDIB000N144';
  static const _bankAccountHolder = 'INDIAN BANK';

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

  // ── Amount in words (Indian: Crore / Lakh / Thousand) ──────────────────
  static const _ones = [
    '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven',
    'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen',
  ];
  static const _tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];

  static String _two(int n) => n < 20 ? _ones[n] : '${_tens[n ~/ 10]}${n % 10 == 0 ? '' : ' ${_ones[n % 10]}'}';

  static String _three(int n) {
    final h = n ~/ 100, r = n % 100;
    return [if (h > 0) '${_ones[h]} Hundred', if (r > 0) _two(r)].join(' ');
  }

  static String _words(int n) {
    if (n == 0) return 'Zero';
    final cr = n ~/ 10000000;
    n %= 10000000;
    final la = n ~/ 100000;
    n %= 100000;
    final th = n ~/ 1000;
    n %= 1000;
    return [
      if (cr > 0) '${_three(cr)} Crore',
      if (la > 0) '${_three(la)} Lakh',
      if (th > 0) '${_three(th)} Thousand',
      if (n > 0) _three(n),
    ].join(' ');
  }

  static String _amountInWords(double v) {
    final r = v.floor();
    final p = ((v - r) * 100).round();
    return '${_words(r)} Rupees${p > 0 ? ' and ${_words(p)} Paise' : ''} only';
  }

  static String _rs(double v) => 'Rs. ${v.toStringAsFixed(2)}';
  static String _qty(num v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  static String _date(DateTime? d) => d == null
      ? ''
      : '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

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
    final inter = inv.isInterState ||
        ((customer?.placeOfSupply ?? '').isNotEmpty && customer!.placeOfSupply.toLowerCase() != 'tamil nadu');

    // Rows
    final rows = <List<String>>[];
    num totalQty = 0;
    double totalDisc = 0, totalTax = 0, totalAmt = 0;
    final taxByRate = <double, double>{};
    if (inv.usesLineItems) {
      var n = 0;
      for (final li in inv.lineItems) {
        if (li.description.trim().isEmpty) continue;
        n++;
        totalQty += li.quantity;
        totalDisc += li.discountAmount;
        totalTax += li.taxAmount;
        totalAmt += li.lineTotal;
        if (li.taxAmount > 0) taxByRate[li.taxPercent] = (taxByRate[li.taxPercent] ?? 0) + li.taxAmount;
        final unit = (li.unit.isEmpty || li.unit == 'NONE') ? '' : ' ${li.unit}';
        rows.add([
          '$n',
          li.description.trim(),
          li.hsnCode ?? '',
          '${_qty(li.quantity)}$unit',
          _rs(li.unitPrice),
          li.discountAmount > 0 ? '${_rs(li.discountAmount)}\n(${_qty(li.discountPercent)}%)' : '',
          li.taxAmount > 0 ? '${_rs(li.taxAmount)}\n(${_qty(li.taxPercent)}%)' : '',
          _rs(li.lineTotal),
        ]);
      }
    } else if (inv.productName.isNotEmpty) {
      totalQty = inv.quantity;
      totalAmt = inv.displayAmount;
      rows.add(['1', inv.productName, '', _qty(inv.quantity), _rs(inv.amount), '', '', _rs(inv.displayAmount)]);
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

    pw.Widget t(String s, {bool bold = false, PdfColor color = _ink, pw.TextAlign align = pw.TextAlign.left, double size = 8.5}) =>
        pw.Text(s,
            textAlign: align,
            style: pw.TextStyle(fontSize: size, color: color, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal));

    pw.Widget amtRow(String k, String v, {bool bold = false}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      child: pw.Row(children: [
        pw.Expanded(child: t(k, bold: bold)),
        t(v, bold: bold, align: pw.TextAlign.right),
      ]),
    );

    final border = pw.Border.all(color: _line, width: 0.6);
    const numCols = {3, 4, 5, 6, 7};

    final amounts = <pw.Widget>[
      amtRow('Sub Total', _rs(totalAmt)),
      if (totalDisc > 0) amtRow('Discount', _rs(totalDisc)),
      for (final e in taxByRate.entries) ...(inter
          ? [amtRow('IGST@${_qty(e.key)}%', _rs(e.value))]
          : [
        amtRow('SGST@${_qty(e.key / 2)}%', _rs(e.value / 2)),
        amtRow('CGST@${_qty(e.key / 2)}%', _rs(e.value / 2)),
      ]),
      if (!inv.usesLineItems && inv.totalTax > 0) amtRow('Tax', _rs(inv.totalTax)),
      if (inv.shipping > 0) amtRow('Shipping', _rs(inv.shipping + inv.shippingTaxAmount)),
      if (inv.usesLineItems && inv.roundOffAmount.abs() > 0.004) amtRow('Round off', _rs(inv.roundOffAmount)),
      pw.Container(height: 0.6, color: _line, margin: const pw.EdgeInsets.symmetric(vertical: 2)),
      amtRow('Total', _rs(inv.displayAmount), bold: true),
      amtRow('Received', _rs(inv.status == 'Paid' && inv.payments.isEmpty ? inv.displayAmount : inv.amountPaid)),
      amtRow('Balance', _rs(inv.status == 'Paid' && inv.payments.isEmpty ? 0 : inv.balanceDue)),
    ];

    final doc = pw.Document(title: 'Invoice ${inv.invoiceNo}');
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (_) => [
        pw.Center(
            child: t(inv.status == 'Cancelled' ? 'Tax Invoice (CANCELLED)' : 'Tax Invoice',
                bold: true, size: 13, color: th.kind == PdfThemeKind.classic ? th.accent : _ink)),
        pw.SizedBox(height: 8),
        pw.Container(
          decoration: pw.BoxDecoration(border: th.boxed ? border : null),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
            // Company
            if (th.kind == PdfThemeKind.modern)
              pw.Container(
                color: th.accent,
                padding: const pw.EdgeInsets.all(10),
                child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
                  if (logo != null)
                    pw.Container(
                      color: PdfColors.white,
                      padding: const pw.EdgeInsets.all(3),
                      child: pw.Image(pw.MemoryImage(logo), width: 60, height: 40, fit: pw.BoxFit.contain),
                    ),
                  pw.Spacer(),
                  pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                    t(_companyName, bold: true, size: 15, color: PdfColors.white),
                    t(_companyAddressLine, color: PdfColors.white),
                    t('Phone no.: $_companyPhone  Email: $_companyEmail', color: PdfColors.white),
                    t('GSTIN: $_companyGstin, State: $_companyState', color: PdfColors.white),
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
                    t(_companyName, bold: true, size: 14, color: th.kind == PdfThemeKind.classic ? th.accent : _ink),
                    pw.SizedBox(height: 2),
                    t(_companyAddressLine, color: _muted),
                    t('Phone no.: $_companyPhone  Email: $_companyEmail', color: _muted),
                    t('GSTIN: $_companyGstin, State: $_companyState', color: _muted),
                  ]),
                ]),
              ),
            // Bill To | Invoice Details
            pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Expanded(
                child: pw.Container(
                  decoration: pw.BoxDecoration(border: pw.Border(right: pw.BorderSide(color: _line, width: 0.6))),
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                    bar('Bill To'),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(5),
                      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                        t(party, bold: true),
                        if ((customer?.billingAddress ?? '').isNotEmpty) t(customer!.billingAddress!),
                        if ((customer?.phone ?? '').isNotEmpty) t('Contact No. : ${customer!.phone}'),
                        if ((customer?.gstin ?? '').isNotEmpty) t('GSTIN : ${customer!.gstin!.toUpperCase()}'),
                        if ((customer?.placeOfSupply ?? '').isNotEmpty) t('State : ${customer!.placeOfSupply}'),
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
                      t('Invoice No. : ${inv.invoiceNo}'),
                      t('Date : ${_date(inv.purchaseDateTime ?? inv.addedAt)}'),
                      if ((customer?.placeOfSupply ?? '').isNotEmpty) t('Place of supply : ${customer!.placeOfSupply}'),
                    ]),
                  ),
                ]),
              ),
            ]),
            // Items
            pw.Table(
              border: pw.TableBorder(
                horizontalInside: pw.BorderSide(color: _line, width: 0.4),
                verticalInside: pw.BorderSide(color: _line, width: 0.4),
                top: pw.BorderSide(color: _line, width: 0.6),
                bottom: pw.BorderSide(color: _line, width: 0.6),
              ),
              columnWidths: const {
                0: pw.FixedColumnWidth(20),
                1: pw.FlexColumnWidth(4),
                2: pw.FlexColumnWidth(1.6),
                3: pw.FlexColumnWidth(1.4),
                4: pw.FlexColumnWidth(1.8),
                5: pw.FlexColumnWidth(1.7),
                6: pw.FlexColumnWidth(1.7),
                7: pw.FlexColumnWidth(2),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(
                    color: barFill,
                    border: barFill == null ? pw.Border(bottom: pw.BorderSide(color: th.accent, width: 1)) : null,
                  ),
                  children: [
                    for (var i = 0; i < 8; i++)
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(4),
                        child: pw.Text(
                          const ['#', 'Item name', 'HSN/ SAC', 'Quantity', 'Price/ unit', 'Discount', 'GST', 'Amount'][i],
                          textAlign: numCols.contains(i) ? pw.TextAlign.right : pw.TextAlign.left,
                          style: pw.TextStyle(color: barText, fontSize: 8, fontWeight: pw.FontWeight.bold),
                        ),
                      ),
                  ],
                ),
                for (final r in rows)
                  pw.TableRow(children: [
                    for (var i = 0; i < 8; i++)
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(4),
                        child: t(r[i], bold: i == 1, align: numCols.contains(i) ? pw.TextAlign.right : pw.TextAlign.left, size: 8),
                      ),
                  ]),
                pw.TableRow(children: [
                  pw.SizedBox(),
                  pw.Padding(padding: const pw.EdgeInsets.all(4), child: t('Total', bold: true, size: 8)),
                  pw.SizedBox(),
                  pw.Padding(padding: const pw.EdgeInsets.all(4), child: t(_qty(totalQty), bold: true, align: pw.TextAlign.right, size: 8)),
                  pw.SizedBox(),
                  pw.Padding(padding: const pw.EdgeInsets.all(4), child: t(totalDisc > 0 ? _rs(totalDisc) : '', bold: true, align: pw.TextAlign.right, size: 8)),
                  pw.Padding(padding: const pw.EdgeInsets.all(4), child: t(totalTax > 0 ? _rs(totalTax) : '', bold: true, align: pw.TextAlign.right, size: 8)),
                  pw.Padding(padding: const pw.EdgeInsets.all(4), child: t(_rs(totalAmt), bold: true, align: pw.TextAlign.right, size: 8)),
                ]),
              ],
            ),
            // Words / terms / bank  |  amounts / signature
            pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Expanded(
                flex: 5,
                child: pw.Container(
                  decoration: pw.BoxDecoration(border: pw.Border(right: pw.BorderSide(color: _line, width: 0.6))),
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                    bar('Invoice Amount In Words'),
                    pw.Padding(padding: const pw.EdgeInsets.all(5), child: t(_amountInWords(inv.displayAmount))),
                    if ((inv.notes ?? '').trim().isNotEmpty) ...[
                      bar('Description'),
                      pw.Padding(padding: const pw.EdgeInsets.all(5), child: t(inv.notes!.trim())),
                    ],
                    bar('Terms and Conditions'),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(5),
                      child: t((inv.termsNotes ?? '').trim().isEmpty ? 'Thanks for doing business with us!' : inv.termsNotes!.trim()),
                    ),
                    bar('Bank Details'),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(5),
                      child: (inv.bankDetails ?? '').trim().isNotEmpty
                          ? t(inv.bankDetails!.trim())
                          : pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                        t('Name : $_bankName'),
                        t('Account No. : $_bankAccountNo'),
                        t('IFSC code : $_bankIfsc'),
                        t("Account holder's name : $_bankAccountHolder"),
                      ]),
                    ),
                  ]),
                ),
              ),
              pw.Expanded(
                flex: 4,
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                  bar('Amounts', align: pw.TextAlign.right),
                  pw.SizedBox(height: 3),
                  ...amounts,
                  pw.SizedBox(height: 10),
                  pw.Center(child: t('For : $_companyName')),
                  pw.SizedBox(height: 4),
                  if (sign != null)
                    pw.Center(child: pw.Image(pw.MemoryImage(sign), height: 34, fit: pw.BoxFit.contain))
                  else
                    pw.SizedBox(height: 34),
                  pw.SizedBox(height: 4),
                  pw.Center(child: t('Authorized Signatory', bold: true)),
                  pw.SizedBox(height: 6),
                ]),
              ),
            ]),
          ]),
        ),
      ],
    ));
    return doc.save();
  }

  // ── Thermal receipt (roll 80mm / 57mm) ─────────────────────────────────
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

    final items = <pw.Widget>[];
    if (inv.usesLineItems) {
      for (final li in inv.lineItems) {
        if (li.description.trim().isEmpty) continue;
        items.add(t(li.description.trim(), bold: true));
        items.add(kv('  ${_qty(li.quantity)} x ${li.unitPrice.toStringAsFixed(2)}'
            '${li.taxPercent > 0 ? ' +${_qty(li.taxPercent)}% GST' : ''}', li.lineTotal.toStringAsFixed(2)));
      }
    } else if (inv.productName.isNotEmpty) {
      items.add(t(inv.productName, bold: true));
      items.add(kv('  ${_qty(inv.quantity)}', inv.displayAmount.toStringAsFixed(2)));
    }
    final paidNoRecords = inv.status == 'Paid' && inv.payments.isEmpty;

    final doc = pw.Document(title: 'Invoice ${inv.invoiceNo}');
    doc.addPage(pw.Page(
      pageFormat: th.thermalFormat,
      margin: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        t(_companyName, bold: true, align: pw.TextAlign.center, size: fs + 4),
        t(_companyAddressLine, align: pw.TextAlign.center),
        t('Ph: $_companyPhone', align: pw.TextAlign.center),
        t('GSTIN: $_companyGstin', align: pw.TextAlign.center),
        dash(),
        t(inv.status == 'Cancelled' ? 'TAX INVOICE (CANCELLED)' : 'TAX INVOICE', bold: true, align: pw.TextAlign.center),
        kv('Invoice No:', inv.invoiceNo),
        kv('Date:', _date(inv.purchaseDateTime ?? inv.addedAt)),
        t('Bill To: $party'),
        if ((customer?.phone ?? '').isNotEmpty) t('Ph: ${customer!.phone}'),
        dash(),
        ...items,
        dash(),
        if (inv.shipping > 0) kv('Shipping', (inv.shipping + inv.shippingTaxAmount).toStringAsFixed(2)),
        if (inv.usesLineItems && inv.roundOffAmount.abs() > 0.004) kv('Round off', inv.roundOffAmount.toStringAsFixed(2)),
        kv('TOTAL', 'Rs. ${inv.displayAmount.toStringAsFixed(2)}', bold: true),
        kv('Received', (paidNoRecords ? inv.displayAmount : inv.amountPaid).toStringAsFixed(2)),
        kv('Balance', (paidNoRecords ? 0.0 : inv.balanceDue).toStringAsFixed(2)),
        dash(),
        t((inv.termsNotes ?? '').trim().isEmpty ? 'Thanks for doing business with us!' : inv.termsNotes!.trim(),
            align: pw.TextAlign.center),
      ]),
    ));
    return doc.save();
  }
}