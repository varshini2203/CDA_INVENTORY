// lib/screens/invoices/invoice_pdf_preview_screen.dart
//
// Vyapar-style full "Preview" page for the invoice / delivery challan PDF:
//
//   top bar:  ← Preview ........................... [Save & Close]
//   left:     Select Theme  (GST Themes / Classic Themes / Thermal Themes)
//             Select Color  (Selected swatch + palette)
//   centre:   live PDF preview (rebuilds on every theme / colour change)
//   right:    Share Invoice (WhatsApp · Gmail · Message)
//             Download PDF · Print Invoice (Thermal) · Print Invoice (Normal)
//
// "Save & Close" keeps the theme + colour as the default on this device
// (used by Open PDF / Print in the ⋮ menu too).

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'package:cda_inventory/services/excel_export_service.dart' show ExcelExportService;
import 'package:cda_inventory/services/pdf_doc_theme.dart';

class InvoicePdfPreviewScreen extends StatefulWidget {
  final String title; // e.g. "Delivery Challan" / "Tax Invoice"
  final String fileBase; // file name without .pdf
  final String shareText;
  final Future<Uint8List> Function(PdfDocTheme theme) buildPdf;

  const InvoicePdfPreviewScreen({
    super.key,
    required this.title,
    required this.fileBase,
    required this.shareText,
    required this.buildPdf,
  });

  static Future<void> open(
      BuildContext context, {
        required String title,
        required String fileBase,
        required String shareText,
        required Future<Uint8List> Function(PdfDocTheme theme) buildPdf,
      }) {
    return Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'PDF Preview'),
        builder: (_) => InvoicePdfPreviewScreen(title: title, fileBase: fileBase, shareText: shareText, buildPdf: buildPdf),
      ),
    );
  }

  @override
  State<InvoicePdfPreviewScreen> createState() => _InvoicePdfPreviewScreenState();
}

class _InvoicePdfPreviewScreenState extends State<InvoicePdfPreviewScreen> {
  static const Color kBg = Color(0xFFF1F3F6);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kGreen = Color(0xFF00B894);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kSelBg = Color(0xFFE8F1FD);

  PdfDocTheme _theme = const PdfDocTheme();
  bool _loaded = false;
  final Set<String> _openGroups = {PdfDocTheme.groupGst, PdfDocTheme.groupClassic};

  // Cache per theme+colour so buttons reuse what the preview just built.
  final Map<String, Future<Uint8List>> _cache = {};

  String _key(PdfDocTheme t) => '${t.id}-${t.colorValue}';
  Future<Uint8List> _bytes([PdfDocTheme? t]) {
    final th = t ?? _theme;
    return _cache.putIfAbsent(_key(th), () => widget.buildPdf(th));
  }

  String get _fileName => '${widget.fileBase}.pdf';

  @override
  void initState() {
    super.initState();
    PdfDocTheme.loadSaved().then((t) {
      if (!mounted) return;
      setState(() {
        _theme = t;
        _loaded = true;
        _openGroups.add(PdfDocTheme.options.firstWhere((o) => o.kind == t.kind).group);
      });
    });
  }

  void _snack(String m, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating),
  );

  Future<void> _share(String via) async {
    try {
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(await _bytes(), name: _fileName, mimeType: 'application/pdf')],
        subject: widget.shareText,
        text: widget.shareText,
      ));
    } catch (e) {
      _snack('Could not share via $via: $e', error: true);
    }
  }

  Future<void> _download() async {
    try {
      await ExcelExportService.download(await _bytes(), _fileName);
      _snack('Downloaded $_fileName');
    } catch (e) {
      _snack('Could not download: $e', error: true);
    }
  }

  Future<void> _print({required bool thermal}) async {
    try {
      PdfDocTheme th = _theme;
      if (thermal && !th.isThermal) th = th.copyWith(kind: PdfThemeKind.thermal80);
      if (!thermal && th.isThermal) th = th.copyWith(kind: PdfThemeKind.gstSolid);
      final b = await _bytes(th);
      await Printing.layoutPdf(name: _fileName, format: th.isThermal ? th.thermalFormat : PdfPageFormat.a4, onLayout: (_) async => b);
    } catch (e) {
      _snack('Could not print: $e', error: true);
    }
  }

  Future<void> _saveAndClose() async {
    await _theme.save();
    if (!mounted) return;
    _snack('Theme saved as default');
    Navigator.pop(context);
  }

  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 1000;
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(children: [
          _topBar(),
          const Divider(height: 1, color: kBorder),
          Expanded(
            child: !_loaded
                ? const Center(child: CircularProgressIndicator())
                : wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(width: 250, child: _leftPanel()),
              const VerticalDivider(width: 1, color: kBorder),
              Expanded(child: _preview()),
              const VerticalDivider(width: 1, color: kBorder),
              SizedBox(width: 290, child: _rightPanel()),
            ])
                : Column(children: [
              _narrowPickers(),
              const Divider(height: 1, color: kBorder),
              Expanded(child: _preview()),
              const Divider(height: 1, color: kBorder),
              _narrowActions(),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _topBar() => Padding(
    padding: const EdgeInsets.fromLTRB(4, 6, 12, 6),
    child: Row(children: [
      IconButton(
        tooltip: 'Back',
        icon: const Icon(Icons.arrow_back_rounded, color: kSub),
        onPressed: () => Navigator.pop(context),
      ),
      Text('Preview · ${widget.title}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kText)),
      const Spacer(),
      TextButton(
        onPressed: _saveAndClose,
        child: const Text('Save & Close', style: TextStyle(color: kBlue, fontWeight: FontWeight.w700)),
      ),
    ]),
  );

  // ── Left: themes + colours ─────────────────────────────────────────────
  Widget _leftPanel() {
    final groups = <String, List<PdfThemeOption>>{};
    for (final o in PdfDocTheme.options) {
      groups.putIfAbsent(o.group, () => []).add(o);
    }
    return Container(
      color: Colors.white,
      child: ListView(children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Text('Select Theme', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kSub)),
        ),
        for (final g in groups.entries) ...[
          InkWell(
            onTap: () => setState(() => _openGroups.contains(g.key) ? _openGroups.remove(g.key) : _openGroups.add(g.key)),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
              child: Row(children: [
                Expanded(child: Text(g.key, style: const TextStyle(fontSize: 13, color: kText))),
                Icon(_openGroups.contains(g.key) ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    color: kSub),
              ]),
            ),
          ),
          if (_openGroups.contains(g.key))
            for (final o in g.value)
              InkWell(
                onTap: () => setState(() => _theme = _theme.copyWith(kind: o.kind)),
                child: Container(
                  width: double.infinity,
                  color: _theme.kind == o.kind ? kSelBg : null,
                  padding: const EdgeInsets.fromLTRB(26, 11, 16, 11),
                  child: Text(o.name,
                      style: TextStyle(
                          fontSize: 12.5,
                          color: _theme.kind == o.kind ? kBlue : kText,
                          fontWeight: _theme.kind == o.kind ? FontWeight.w700 : FontWeight.w400)),
                ),
              ),
        ],
        const Divider(height: 24, color: kBorder),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Text('Select Color', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kSub)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Row(children: [
            Container(width: 24, height: 24, color: Color(_theme.colorValue)),
            const SizedBox(width: 10),
            const Text('Selected', style: TextStyle(fontSize: 12.5, color: kText)),
          ]),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), child: _swatches()),
      ]),
    );
  }

  Widget _swatches() => Wrap(spacing: 6, runSpacing: 6, children: [
    for (final c in PdfDocTheme.palette)
      InkWell(
        onTap: () => setState(() => _theme = _theme.copyWith(accent: PdfColor.fromInt(c))),
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: Color(c),
            border: Border.all(color: _theme.colorValue == c ? kText : Colors.transparent, width: 2),
          ),
          child: _theme.colorValue == c ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
        ),
      ),
  ]);

  // ── Centre: live preview ───────────────────────────────────────────────
  Widget _preview() => Container(
    color: kBg,
    child: PdfPreview(
      key: ValueKey(_key(_theme)),
      build: (_) => _bytes(),
      useActions: false,
      canChangePageFormat: false,
      canChangeOrientation: false,
      canDebug: false,
      pdfFileName: _fileName,
      maxPageWidth: _theme.isThermal ? 360 : 760,
      loadingWidget: const Center(child: CircularProgressIndicator()),
    ),
  );

  // ── Right: share / download / print ────────────────────────────────────
  Widget _shareIcon(IconData icon, Color color, String label, VoidCallback onTap) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: color.withOpacity(0.12), shape: BoxShape.circle),
          child: Icon(icon, color: color, size: 22),
        ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 11.5, color: kText)),
      ]),
    ),
  );

  Widget _actionTile(IconData icon, String label, VoidCallback onTap, {bool filled = false}) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: filled ? kBlue : Colors.white,
            border: Border.all(color: kBlue),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: filled ? Colors.white : kBlue, size: 20),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: 76,
          child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: kText)),
        ),
      ]),
    ),
  );

  Widget _rightPanel() => ListView(padding: const EdgeInsets.all(16), children: [
    const Text('Share Invoice', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kSub)),
    const SizedBox(height: 10),
    Wrap(spacing: 6, children: [
      _shareIcon(Icons.chat_rounded, const Color(0xFF25D366), 'WhatsApp', () => _share('WhatsApp')),
      _shareIcon(Icons.mail_rounded, const Color(0xFFEA4335), 'Gmail', () => _share('Gmail')),
      _shareIcon(Icons.sms_rounded, const Color(0xFF34A853), 'Message', () => _share('Message')),
    ]),
    const Divider(height: 32, color: kBorder),
    Wrap(spacing: 4, runSpacing: 8, children: [
      _actionTile(Icons.download_rounded, 'Download PDF', _download),
      _actionTile(Icons.receipt_long_rounded, 'Print Invoice (Thermal)', () => _print(thermal: true)),
      _actionTile(Icons.print_rounded, 'Print Invoice (Normal)', () => _print(thermal: false), filled: true),
    ]),
    const SizedBox(height: 18),
    Text(
      'WhatsApp / Gmail / Message open your device share menu with the PDF attached. '
          'On a computer browser the PDF may download instead.',
      style: TextStyle(fontSize: 11, color: Colors.grey.shade500, height: 1.4),
    ),
  ]);

  // ── Phone layout ───────────────────────────────────────────────────────
  Widget _narrowPickers() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 36,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final o in PdfDocTheme.options)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text(o.name, style: const TextStyle(fontSize: 12)),
                selected: _theme.kind == o.kind,
                onSelected: (_) => setState(() => _theme = _theme.copyWith(kind: o.kind)),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 8),
      _swatches(),
    ]),
  );

  Widget _narrowActions() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    child: Row(children: [
      _shareIcon(Icons.chat_rounded, const Color(0xFF25D366), 'WhatsApp', () => _share('WhatsApp')),
      _shareIcon(Icons.mail_rounded, const Color(0xFFEA4335), 'Gmail', () => _share('Gmail')),
      _actionTile(Icons.download_rounded, 'Download', _download),
      _actionTile(Icons.receipt_long_rounded, 'Thermal', () => _print(thermal: true)),
      _actionTile(Icons.print_rounded, 'Print', () => _print(thermal: false), filled: true),
    ]),
  );
}