// lib/widgets/reports/vyapar_purchase_import_dialog.dart
//
// "Import from Vyapar" popup for the Purchase report.
//   choose file → preview (new / already in app / in app but not in Vyapar)
//   → optional "Clear app purchases first" → import → result
// Returns true when something changed (the caller reloads).

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/models/purchase.dart';
import 'package:cda_inventory/services/vyapar_purchase_import_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

class VyaparPurchaseImportDialog extends StatefulWidget {
  final String? defaultBranch;
  const VyaparPurchaseImportDialog({super.key, this.defaultBranch});

  static Future<bool> show(BuildContext context, {String? defaultBranch}) async {
    final r = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      routeSettings: const RouteSettings(name: 'Import Purchases from Vyapar'),
      builder: (_) => VyaparPurchaseImportDialog(defaultBranch: defaultBranch),
    );
    return r ?? false;
  }

  @override
  State<VyaparPurchaseImportDialog> createState() => _State();
}

enum _Step { pick, reading, preview, working, done }

class _State extends State<VyaparPurchaseImportDialog> {
  static const Color kNavy = Color(0xFF0A1628);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kGreen = Color(0xFF00B894);
  static const Color kAmber = Color(0xFFE08E00);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF6B7280);
  static const Color kBorder = Color(0xFFE3E7EE);

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  final _d = DateFormat('dd-MM-yyyy');

  _Step _step = _Step.pick;
  String _fileName = '';
  String? _error;
  VyPParseResult? _p;
  late String _branch = normalizeBranch(widget.defaultBranch) ?? kBranch1;
  bool _replace = false;
  String _busyText = '';
  int _done = 0, _total = 0, _imported = 0, _deleted = 0;

  Future<void> _pick() async {
    setState(() => _error = null);
    final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    if (res == null || res.files.isEmpty) return;
    final f = res.files.single;
    if (f.bytes == null) {
      setState(() => _error = 'Could not read that file — please try again.');
      return;
    }
    setState(() {
      _fileName = f.name;
      _step = _Step.reading;
    });
    try {
      final p = VyaparPurchaseImportService.parse(f.bytes!);
      if (p.bills.isEmpty) throw const FormatException('No purchase rows found in this file.');
      await VyaparPurchaseImportService.analyze(p);
      if (!mounted) return;
      setState(() {
        _p = p;
        _step = _Step.preview;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is FormatException ? e.message : 'Could not read the file: $e';
        _step = _Step.pick;
      });
    }
  }

  Future<bool> _confirmReplace() async {
    final p = _p!;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Row(children: [
          Icon(Icons.warning_amber_rounded, color: kRed),
          SizedBox(width: 8),
          Text('Clear app purchases and import again?', style: TextStyle(color: kText, fontSize: 17)),
        ]),
        content: Text(
          'From ${_d.format(p.firstDate)} to ${_d.format(p.lastDate)} this will DELETE ${p.appInRange} purchases '
              'from the app, then import all ${p.bills.length} bills from this Vyapar file.\n\n'
              '• A backup file (.json) downloads first.\n'
              '• Purchases after ${_d.format(p.lastDate)} are kept.\n'
              '• New Products stock does not change.\n\n'
              'This cannot be undone from the app.',
          style: const TextStyle(color: kText, fontSize: 13.5, height: 1.45),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Yes, clear & import'),
          ),
        ],
      ),
    );
    return r ?? false;
  }

  Future<void> _import() async {
    final p = _p!;
    try {
      if (_replace) {
        if (!await _confirmReplace()) return;
        setState(() {
          _step = _Step.working;
          _busyText = 'Downloading backup and clearing app purchases …';
          _total = 0;
        });
        _deleted = await VyaparPurchaseImportService.clearPeriod(p);
        await VyaparPurchaseImportService.analyze(p);
      }
      final bills = p.toImport;
      setState(() {
        _step = _Step.working;
        _busyText = '';
        _done = 0;
        _total = bills.length;
      });
      _imported = await VyaparPurchaseImportService.importBills(
        bills,
        branch: _branch,
        onProgress: (d, t) {
          if (mounted) setState(() => _done = d);
        },
      );
      if (mounted) setState(() => _step = _Step.done);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Stopped: $e';
        _step = _Step.preview;
      });
    }
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 760, maxHeight: size.height * 0.88),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 8, 14),
            decoration: const BoxDecoration(color: kNavy, borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
            child: Row(children: [
              const Icon(Icons.upload_file_rounded, color: Colors.white),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Import Purchases from Vyapar',
                    style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              if (_step != _Step.working)
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.pop(context, _step == _Step.done),
                ),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: switch (_step) {
                _Step.pick => _pickView(),
                _Step.reading => _busy('Reading $_fileName …', null),
                _Step.preview => _previewView(),
                _Step.working => _busy(
                    _busyText.isNotEmpty ? _busyText : 'Importing $_done of $_total …',
                    _busyText.isNotEmpty || _total == 0 ? null : _done / _total),
                _Step.done => _doneView(),
              },
            ),
          ),
          if (_step == _Step.preview || _step == _Step.done) ...[
            const Divider(height: 1, color: kBorder),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                if (_step == _Step.preview) ...[
                  TextButton(
                    onPressed: () => setState(() {
                      _step = _Step.pick;
                      _p = null;
                    }),
                    child: const Text('Choose another file', style: TextStyle(color: kSub)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _replace ? kRed : kBlue,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFD1D5DB),
                      disabledForegroundColor: const Color(0xFF4B5563),
                    ),
                    onPressed: (_replace || _p!.toImport.isNotEmpty) ? _import : null,
                    icon: Icon(_replace ? Icons.delete_sweep_rounded : Icons.download_done_rounded, size: 18),
                    label: Text(_replace
                        ? 'Clear & Import all ${_p!.bills.length} bills'
                        : (_p!.toImport.isEmpty
                        ? 'Nothing new — tick "Clear app purchases" to re-import'
                        : 'Import ${_p!.toImport.length} bills')),
                  ),
                ] else
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: kGreen),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Done'),
                  ),
              ]),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _busy(String text, double? value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 36),
    child: Column(children: [
      Text(text, style: const TextStyle(color: kText, fontWeight: FontWeight.w600)),
      const SizedBox(height: 14),
      LinearProgressIndicator(
          value: value, minHeight: 8, color: kBlue, backgroundColor: kBlue.withValues(alpha: 0.15)),
      const SizedBox(height: 10),
      const Text('Please keep this window open', style: TextStyle(color: kSub, fontSize: 12)),
    ]),
  );

  Widget _errorBox() => _error == null
      ? const SizedBox.shrink()
      : Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: kRed.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: kRed.withValues(alpha: 0.3)),
    ),
    child: Text(_error!, style: const TextStyle(color: kRed, fontSize: 13)),
  );

  Widget _pickView() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    _errorBox(),
    const Text('In Vyapar: Reports → Purchase → choose the dates → Excel. Then choose that file here.',
        style: TextStyle(color: kText, fontSize: 13.5)),
    const SizedBox(height: 10),
    const Text(
      '• "Purchase Report" sheet → purchase bills (party, payment type, amount)\n'
          '• "Item Details" sheet → the items of each bill (linked by date + party)\n'
          '• Purchases already in the app are skipped, so it is safe to import again\n'
          '• New Products stock is NOT changed',
      style: TextStyle(color: kSub, fontSize: 12.5, height: 1.6),
    ),
    const SizedBox(height: 22),
    Center(
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
            backgroundColor: kBlue, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16)),
        onPressed: _pick,
        icon: const Icon(Icons.folder_open_rounded),
        label: const Text('Choose Vyapar Purchase Report (.xlsx)'),
      ),
    ),
  ]);

  Widget _count(String label, String value, Color c, {String? sub}) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.withValues(alpha: 0.3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: kSub, fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: TextStyle(color: c, fontSize: 19, fontWeight: FontWeight.w800))),
        if (sub != null) Text(sub, style: const TextStyle(color: kSub, fontSize: 11)),
      ]),
    ),
  );

  Widget _list(String title, Color color, List<(DateTime, String, String, double, String)> rows,
      {String? subtitle}) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(8)),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          iconColor: kText,
          collapsedIconColor: kText,
          title: Text('$title (${rows.length})',
              style: TextStyle(color: color, fontSize: 13.5, fontWeight: FontWeight.w700)),
          subtitle: subtitle == null ? null : Text(subtitle, style: const TextStyle(color: kSub, fontSize: 11.5)),
          children: [
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Row(children: [
                  SizedBox(width: 84, child: Text(_d.format(r.$1), style: const TextStyle(fontSize: 12, color: kText))),
                  SizedBox(width: 70, child: Text(r.$2, style: const TextStyle(fontSize: 12, color: kText))),
                  Expanded(
                      child: Text(r.$3,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: kText))),
                  SizedBox(
                      width: 110,
                      child: Text(_money.format(r.$4),
                          textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: kText))),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(r.$5,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: kSub))),
                ]),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  List<(DateTime, String, String, double, String)> _billRows(List<VyPBill> l) =>
      [for (final b in l) (b.date, b.billNo, b.party, b.total, b.note.isEmpty ? '${b.lines.length} items' : b.note)];

  List<(DateTime, String, String, double, String)> _appRows(List<Purchase> l) => [
    for (final p in l)
      (
      _dateOf(p) ?? DateTime(2000),
      p.invoiceNumber,
      p.displayVendorName,
      p.displayAmount,
      'added by ${p.addedBy ?? '-'}',
      ),
  ];

  static DateTime? _dateOf(Purchase p) {
    final s = p.purchaseDate.split(RegExp(r'[-/. ]'));
    if (s.length >= 3) {
      final a = int.tryParse(s[0]), b = int.tryParse(s[1]), c = int.tryParse(s[2]);
      if (a != null && b != null && c != null) return s[0].length == 4 ? DateTime(a, b, c) : DateTime(c, b, a);
    }
    return p.createdAt;
  }

  Widget _previewView() {
    final p = _p!;
    final total = p.bills.fold<double>(0, (s, b) => s + b.total);
    final newValue = p.toImport.fold<double>(0, (s, b) => s + b.total);
    final appOnlyValue = p.appOnly.fold<double>(0, (s, x) => s + x.displayAmount);
    final lines = p.bills.fold<int>(0, (s, b) => s + b.lines.length);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _errorBox(),
      Text(_fileName, style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 14)),
      Text('${_d.format(p.firstDate)}  to  ${_d.format(p.lastDate)}  ·  ${p.bills.length} bills  ·  $lines items',
          style: const TextStyle(color: kSub, fontSize: 12.5)),
      const SizedBox(height: 14),
      Row(children: [
        _count('Purchases in file', '${p.bills.length}', kNavy, sub: _money.format(total)),
        const SizedBox(width: 8),
        _count('Will be imported', '${p.toImport.length}', kGreen, sub: _money.format(newValue)),
        const SizedBox(width: 8),
        _count('Already in app (skip)', '${p.duplicates.length}', kBlue),
      ]),
      _list('Will be imported', kGreen, _billRows(p.toImport)),
      _list('Already in app — skipped', kBlue, _billRows(p.duplicates)),
      _list('In app but NOT in this Vyapar file — ${_money.format(appOnlyValue)}', kAmber, _appRows(p.appOnly),
          subtitle: 'These make the app total higher than Vyapar.'),
      for (final w in p.warnings) Text('⚠ $w', style: const TextStyle(color: kAmber, fontSize: 12)),
      const SizedBox(height: 16),
      Row(children: [
        const Text('Save to firm:', style: TextStyle(color: kText, fontWeight: FontWeight.w600)),
        const SizedBox(width: 12),
        DropdownButton<String>(
          value: _branch,
          dropdownColor: Colors.white,
          style: const TextStyle(color: kText, fontSize: 14),
          items: [
            for (final e in kBranchOptions.entries)
              if (e.key != null)
                DropdownMenuItem(value: e.key, child: Text(e.value, style: const TextStyle(color: kText))),
          ],
          onChanged: (v) => setState(() => _branch = v ?? _branch),
        ),
      ]),
      Container(
        margin: const EdgeInsets.only(top: 6),
        decoration: BoxDecoration(
          color: _replace ? kRed.withValues(alpha: 0.06) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _replace ? kRed.withValues(alpha: 0.4) : kBorder),
        ),
        child: CheckboxListTile(
          controlAffinity: ListTileControlAffinity.leading,
          value: _replace,
          activeColor: kRed,
          checkColor: Colors.white,
          side: const BorderSide(color: kRed, width: 2),
          onChanged: (v) => setState(() => _replace = v ?? false),
          title: const Text('Clear app purchases first, then import everything (fresh copy of Vyapar)',
              style: TextStyle(color: kText, fontSize: 13.5, fontWeight: FontWeight.w600)),
          subtitle: Text(
            'Deletes ${p.appInRange} purchases dated ${_d.format(p.firstDate)} to ${_d.format(p.lastDate)} '
                '(backup downloads first), then imports all ${p.bills.length} bills.',
            style: const TextStyle(color: kSub, fontSize: 12),
          ),
        ),
      ),
      const SizedBox(height: 8),
      const Text(
        'Payment type INDIAN BANK → Indian Bank, Cash → Cash. Round off / other charges are kept so every bill '
            'total matches Vyapar.',
        style: TextStyle(color: kSub, fontSize: 11.5, height: 1.5),
      ),
    ]);
  }

  Widget _doneView() => Column(children: [
    const Icon(Icons.check_circle_rounded, color: kGreen, size: 56),
    const SizedBox(height: 10),
    const Text('Import finished', style: TextStyle(color: kText, fontSize: 18, fontWeight: FontWeight.w700)),
    const SizedBox(height: 14),
    Row(children: [
      _count('Purchases imported', '$_imported', kGreen),
      if (_deleted > 0) ...[
        const SizedBox(width: 8),
        _count('Old app purchases cleared', '$_deleted', kRed),
      ],
    ]),
    const SizedBox(height: 12),
    Text('Saved under ${branchDisplayName(_branch)}. New Products stock was not changed.',
        style: const TextStyle(color: kSub, fontSize: 12.5)),
  ]);
}
