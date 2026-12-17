// lib/services/course_estimate_pdf_service.dart
//
// Course Quotation PDF (SkyLynk / Chennai Drone Academy letterhead):
//   letterhead → Student + Quotation details → Course details →
//   Fee details (fee, discount, GST, total, advance, balance) →
//   installment plan → what the course includes → notes / terms → signature.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:cda_inventory/constants/signature_data.dart';
import 'package:cda_inventory/models/course_estimate.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

class CourseEstimatePdfService {
  CourseEstimatePdfService._();

  static const _blue = PdfColor.fromInt(0xFF1F6FB2);
  static const _blueDark = PdfColor.fromInt(0xFF1760AA);
  static const _sky = PdfColor.fromInt(0xFF4FB3F6);
  static const _tint = PdfColor.fromInt(0xFFEFF7FE);
  static const _line = PdfColor.fromInt(0xFFBBD8F2);
  static const _onBlue = PdfColor.fromInt(0xFFEAF4FD);
  static const _ink = PdfColor.fromInt(0xFF1F2937);
  static const _mute = PdfColor.fromInt(0xFF475569);
  static const _green = PdfColor.fromInt(0xFF00A383);

  static const _companyName = 'SKYLYNK';
  static const _academy = 'Chennai Drone Academy';
  static const _address = 'No 63 West Karikalan Street, Adambakkam , Chennai';
  static const _phone = '9566145003';
  static const _email = 'Info@chennaidroneacademy.com';
  static const _gstin = '33FISPK9632P1Z9';

  static const _bankName = 'INDIAN BANK, NANDHIVARAM';
  static const _bankAccountNo = '7192409057';
  static const _bankIfsc = 'IDIB000N144';

  static Uint8List? _logo;

  static Future<Uint8List?> _loadLogo() async {
    if (_logo != null) return _logo;
    try {
      final d = await rootBundle.load('assets/images/skylynk.jpg');
      _logo = d.buffer.asUint8List();
    } catch (_) {}
    return _logo;
  }

  static final _df = DateFormat('dd MMM yyyy');
  static String _money(double v) => 'Rs. ${NumberFormat('#,##,##0.00', 'en_IN').format(v)}';
  static String _pct(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  /// Latin-1 only (the built-in PDF font cannot draw other characters).
  static String _c(String s) {
    final b = StringBuffer();
    for (final r in s.runes) {
      if (r == 0x2013 || r == 0x2014) {
        b.write('-');
      } else if (r == 0x2018 || r == 0x2019) {
        b.write("'");
      } else if (r == 0x201C || r == 0x201D) {
        b.write('"');
      } else if (r == 0x20B9) {
        b.write('Rs.');
      } else if (r == 10 || r == 13 || (r >= 0x20 && r <= 0x7E) || (r >= 0xA0 && r <= 0xFF)) {
        b.writeCharCode(r);
      } else {
        b.write('?');
      }
    }
    return b.toString();
  }

  // ── Amount in words (Indian system) ────────────────────────────────────
  static const _ones = [
    '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve',
    'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'
  ];
  static const _tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];
  static String _two(int n) => n < 20 ? _ones[n] : '${_tens[n ~/ 10]}${n % 10 == 0 ? '' : ' ${_ones[n % 10]}'}';
  static String _three(int n) {
    final p = <String>[];
    if (n ~/ 100 > 0) p.add('${_ones[n ~/ 100]} Hundred');
    if (n % 100 > 0) p.add(_two(n % 100));
    return p.join(' ');
  }

  static String _words(double amount) {
    var n = amount.round();
    if (n == 0) return 'Zero Rupees only';
    final p = <String>[];
    final cr = n ~/ 10000000; n %= 10000000;
    final lk = n ~/ 100000; n %= 100000;
    final th = n ~/ 1000; n %= 1000;
    if (cr > 0) p.add('${_three(cr)} Crore');
    if (lk > 0) p.add('${_three(lk)} Lakh');
    if (th > 0) p.add('${_three(th)} Thousand');
    if (n > 0) p.add(_three(n));
    return '${p.join(' ')} Rupees only';
  }

  static Future<Uint8List> generate(CourseEstimate e) async {
    final logoBytes = await _loadLogo();
    final logo = logoBytes == null ? null : pw.MemoryImage(logoBytes);
    pw.MemoryImage? sign;
    try {
      sign = pw.MemoryImage(base64Decode(kSignatureBase64));
    } catch (_) {}

    final doc = pw.Document(title: 'Course Quotation ${e.refNo}', author: _academy);
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(28, 26, 28, 26),
      build: (ctx) => [
        _letterhead(logo, e),
        pw.SizedBox(height: 14),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(flex: 3, child: _studentCard(e)),
          pw.SizedBox(width: 12),
          pw.Expanded(flex: 2, child: _detailsCard(e)),
        ]),
        pw.SizedBox(height: 14),
        _sectionTitle('COURSE DETAILS'),
        _courseTable(e),
        pw.SizedBox(height: 14),
        _sectionTitle('FEE DETAILS'),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(flex: 3, child: _feeTable(e)),
          pw.SizedBox(width: 12),
          pw.Expanded(flex: 2, child: _installments(e)),
        ]),
        pw.SizedBox(height: 6),
        pw.Text('Amount in words: ${_words(e.total)}',
            style: pw.TextStyle(fontSize: 9.5, fontStyle: pw.FontStyle.italic, color: _mute)),
        if (e.includes.isNotEmpty) ...[
          pw.SizedBox(height: 14),
          _sectionTitle('COURSE INCLUDES'),
          pw.Wrap(spacing: 8, runSpacing: 6, children: [
            for (final i in e.includes)
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: pw.BoxDecoration(
                  color: _tint,
                  border: pw.Border.all(color: _line),
                  borderRadius: pw.BorderRadius.circular(10),
                ),
                child: pw.Text('+ ${_c(i)}', style: const pw.TextStyle(fontSize: 9.5, color: _ink)),
              ),
          ]),
        ],
        pw.SizedBox(height: 14),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(child: _notesAndTerms(e)),
          pw.SizedBox(width: 12),
          pw.SizedBox(width: 170, child: _bankAndSign(sign)),
        ]),
      ],
      footer: (ctx) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(top: 8),
        child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: _mute)),
      ),
    ));
    return doc.save();
  }

  static pw.Widget _letterhead(pw.MemoryImage? logo, CourseEstimate e) => pw.Container(
    padding: const pw.EdgeInsets.all(16),
    decoration: pw.BoxDecoration(
      gradient: const pw.LinearGradient(colors: [_blueDark, _sky]),
      borderRadius: pw.BorderRadius.circular(12),
    ),
    child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
      if (logo != null) ...[
        pw.Container(
          width: 62,
          height: 62,
          padding: const pw.EdgeInsets.all(5),
          decoration: pw.BoxDecoration(color: PdfColors.white, borderRadius: pw.BorderRadius.circular(10)),
          child: pw.Image(logo, fit: pw.BoxFit.contain),
        ),
        pw.SizedBox(width: 12),
      ],
      pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(_companyName,
              style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold, color: PdfColors.white, letterSpacing: 1.4)),
          pw.Text(_academy, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: _onBlue)),
          pw.SizedBox(height: 3),
          pw.Text(_address, style: const pw.TextStyle(fontSize: 9, color: _onBlue)),
          pw.Text('Phone: $_phone   |   $_email', style: const pw.TextStyle(fontSize: 9, color: _onBlue)),
          pw.Text('GSTIN: $_gstin', style: const pw.TextStyle(fontSize: 9, color: _onBlue)),
        ]),
      ),
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: pw.BoxDecoration(color: _blue, borderRadius: pw.BorderRadius.circular(12)),
        child: pw.Text('COURSE QUOTATION',
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfColors.white, letterSpacing: 1)),
      ),
    ]),
  );

  static pw.Widget _card(String title, List<pw.Widget> children) => pw.Container(
    padding: const pw.EdgeInsets.all(10),
    constraints: const pw.BoxConstraints(minHeight: 92),
    decoration: pw.BoxDecoration(
      color: _tint,
      border: pw.Border.all(color: _line),
      borderRadius: pw.BorderRadius.circular(8),
    ),
    child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text(title, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: _blue, letterSpacing: 0.8)),
      pw.SizedBox(height: 5),
      ...children,
    ]),
  );

  static pw.Widget _line2(String t) =>
      pw.Padding(padding: const pw.EdgeInsets.only(top: 2), child: pw.Text(t, style: const pw.TextStyle(fontSize: 10, color: _ink)));

  static pw.Widget _kv(String k, String v) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 2),
    child: pw.Row(children: [
      pw.SizedBox(width: 72, child: pw.Text(k, style: const pw.TextStyle(fontSize: 9.5, color: _mute))),
      pw.Expanded(child: pw.Text(v, style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: _ink))),
    ]),
  );

  static pw.Widget _studentCard(CourseEstimate e) => _card('QUOTATION FOR', [
    pw.Text(_c(e.studentName), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: _ink)),
    if (e.address.trim().isNotEmpty) _line2(_c(e.address)),
    if (e.phone.trim().isNotEmpty) _line2('Contact No. : ${_c(e.phone)}'),
    if (e.email.trim().isNotEmpty) _line2('Email : ${_c(e.email)}'),
  ]);

  static pw.Widget _detailsCard(CourseEstimate e) => _card('QUOTATION DETAILS', [
    _kv('Ref No.', _c(e.refNo)),
    _kv('Date', _df.format(e.date)),
    if (e.validTill != null) _kv('Valid Till', _df.format(e.validTill!)),
    _kv('Branch', _c(branchDisplayName(e.branch))),
  ]);

  static pw.Widget _sectionTitle(String t) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 5),
    child: pw.Text(t, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: _blue, letterSpacing: 0.8)),
  );

  static pw.Widget _courseTable(CourseEstimate e) => pw.TableHelper.fromTextArray(
    headers: const ['Course Name', 'Duration', 'Mode', 'Batch Start'],
    data: [
      [
        _c(e.courseName),
        e.durationLabel,
        e.mode,
        e.batchStart == null ? 'To be confirmed' : _df.format(e.batchStart!),
      ]
    ],
    headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
    headerDecoration: const pw.BoxDecoration(color: _blue),
    cellStyle: const pw.TextStyle(fontSize: 10, color: _ink),
    cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
    columnWidths: const {
      0: pw.FlexColumnWidth(4),
      1: pw.FlexColumnWidth(1.4),
      2: pw.FlexColumnWidth(1.2),
      3: pw.FlexColumnWidth(1.6),
    },
    border: pw.TableBorder.all(color: _line, width: 0.6),
  );

  static pw.Widget _feeRow(String k, String v, {bool bold = false, PdfColor? color, PdfColor? bg}) => pw.Container(
    color: bg,
    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: bg == null ? const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _line, width: 0.5))) : null,
    child: pw.Row(children: [
      pw.Expanded(
        child: pw.Text(k,
            style: pw.TextStyle(fontSize: 10, fontWeight: bold ? pw.FontWeight.bold : null, color: color ?? _ink)),
      ),
      pw.Text(v, style: pw.TextStyle(fontSize: 10, fontWeight: bold ? pw.FontWeight.bold : null, color: color ?? _ink)),
    ]),
  );

  static pw.Widget _feeTable(CourseEstimate e) => pw.Container(
    decoration: pw.BoxDecoration(border: pw.Border.all(color: _line), borderRadius: pw.BorderRadius.circular(6)),
    child: pw.Column(children: [
      _feeRow('Course Fee', _money(e.courseFee)),
      if (e.discountPercent > 0) _feeRow('Discount (${_pct(e.discountPercent)}%)', '- ${_money(e.discountAmount)}'),
      if (e.gstPercent > 0) ...[
        _feeRow('Taxable Amount', _money(e.taxable)),
        _feeRow('CGST (${_pct(e.gstPercent / 2)}%)', _money(e.gstAmount / 2)),
        _feeRow('SGST (${_pct(e.gstPercent / 2)}%)', _money(e.gstAmount / 2)),
      ],
      _feeRow('Total Course Fee', _money(e.total), bold: true, color: PdfColors.white, bg: _blue),
      if (e.advancePaid > 0) _feeRow('Advance Paid', _money(e.advancePaid), color: _green),
      if (e.advancePaid > 0) _feeRow('Balance', _money(e.balance), bold: true),
    ]),
  );

  static pw.Widget _installments(CourseEstimate e) {
    final n = e.installmentCount;
    final due = e.balance;
    final each = n == 0 ? 0.0 : due / n;
    return _card('PAYMENT PLAN', [
      pw.Text(e.paymentPlan, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: _ink)),
      pw.SizedBox(height: 4),
      if (n == 1)
        _line2('Pay ${_money(due)} before the batch starts.')
      else
        for (var i = 1; i <= n; i++) _kv('Installment $i', _money(each)),
    ]);
  }

  static pw.Widget _notesAndTerms(CourseEstimate e) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    if (e.notes.trim().isNotEmpty) ...[
      _sectionTitle('NOTES'),
      pw.Text(_c(e.notes), style: const pw.TextStyle(fontSize: 9.5, color: _ink)),
      pw.SizedBox(height: 10),
    ],
    _sectionTitle('TERMS & CONDITIONS'),
    for (final t in [
      if (e.validTill != null) 'This quotation is valid till ${_df.format(e.validTill!)}.',
      'Seat is confirmed only after the advance payment.',
      'Fees once paid are not refundable or transferable.',
      'Batch dates may change; students will be informed in advance.',
    ])
      pw.Padding(
        padding: const pw.EdgeInsets.only(top: 2),
        child: pw.Text('- $t', style: const pw.TextStyle(fontSize: 9, color: _mute)),
      ),
  ]);

  static pw.Widget _bankAndSign(pw.MemoryImage? sign) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    _sectionTitle('BANK DETAILS'),
    pw.Text('Bank: $_bankName', style: const pw.TextStyle(fontSize: 8.5, color: _ink)),
    pw.Text('A/c No: $_bankAccountNo', style: const pw.TextStyle(fontSize: 8.5, color: _ink)),
    pw.Text('IFSC: $_bankIfsc', style: const pw.TextStyle(fontSize: 8.5, color: _ink)),
    pw.SizedBox(height: 14),
    pw.Container(
      width: double.infinity,
      alignment: pw.Alignment.center,
      child: pw.Column(children: [
        pw.Text('For $_companyName', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: _ink)),
        pw.SizedBox(height: 4),
        if (sign != null) pw.SizedBox(height: 40, child: pw.Image(sign, fit: pw.BoxFit.contain)) else pw.SizedBox(height: 40),
        pw.Container(width: 130, height: 0.6, color: _mute),
        pw.SizedBox(height: 3),
        pw.Text('Authorized Signatory', style: const pw.TextStyle(fontSize: 8.5, color: _mute)),
      ]),
    ),
  ]);
}