// lib/widgets/reports/vyapar_import_dialog.dart
//
// "Import from Vyapar" popup for the Sale report.
//   1. Choose the Vyapar Sale Report .xlsx
//   2. Preview: how many sales / cancelled / credit notes are new, which are
//      already in the app (skipped) and which invoice numbers clash
//   3. Choose the firm → Import → progress → result
//
// Returns true when something was imported (the caller reloads).

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/models/invoice.dart';

import 'package:cda_inventory/services/vyapar_sale_import_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

class VyaparImportDialog extends StatefulWidget {
  final String? defaultBranch;
  const VyaparImportDialog({super.key, this.defaultBranch});

  static Future<bool> show(BuildContext context, {String? defaultBranch}) async {
    final r = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      routeSettings: const RouteSettings(name: 'Import from Vyapar'),
      builder: (_) => VyaparImportDialog(defaultBranch: defaultBranch),
    );
    return r ?? false;
  }

  @override
  State<VyaparImportDialog> createState() => _VyaparImportDialogState();
}

enum _Step { pick, reading, preview, importing, done }

class _VyaparImportDialogState extends State<VyaparImportDialog> {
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
  VyParseResult? _parsed;
  late String _branch = normalizeBranch(widget.defaultBranch) ?? kBranch1;
  bool _saveCustomers = true;
  bool _replace = false; // "Clear & Import"
  String _busyText = '';
  int _done = 0, _total = 0;
  VyImportResult? _result;

  Future<void> _pick() async {
    setState(() => _error = null);
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
      withData: true,
    );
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
      final parsed = VyaparSaleImportService.parse(f.bytes!);
      if (parsed.bills.isEmpty) {
        throw const FormatException('No sale rows found in this file.');
      }
      await VyaparSaleImportService.analyze(parsed);
      if (!mounted) return;
      setState(() {
        _parsed = parsed;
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
    final p = _parsed!;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Row(children: [
          Icon(Icons.warning_amber_rounded, color: kRed),
          SizedBox(width: 8),
          Text('Clear app sales and import again?', style: TextStyle(color: kText, fontSize: 17)),
        ]),
        content: Text(
          'From ${_d.format(p.firstDate)} to ${_d.format(p.lastDate)} this will DELETE '
              '${p.appInvoicesInRange} sale invoices and ${p.appReturnsInRange} sale returns from the app, '
              'then import all ${p.bills.length} bills from this Vyapar file.\n\n'
              '• A backup file (.json) of everything deleted downloads first.\n'
              '• Sales after ${_d.format(p.lastDate)} are kept.\n'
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
    if (_replace) {
      if (!await _confirmReplace()) return;
      setState(() {
        _step = _Step.importing;
        _busyText = 'Downloading backup and clearing app sales …';
        _done = 0;
        _total = 0;
      });
      try {
        await VyaparSaleImportService.clearPeriod(_parsed!);
        await VyaparSaleImportService.analyze(_parsed!); // now everything is new
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _error = 'Clear stopped: $e';
          _step = _Step.preview;
        });
        return;
      }
    }
    final bills = _parsed!.toImport;
    setState(() {
      _step = _Step.importing;
      _busyText = '';
      _done = 0;
      _total = bills.length;
    });
    try {
      final r = await VyaparSaleImportService.importBills(
        bills,
        branch: _branch,
        saveCustomers: _saveCustomers,
        onProgress: (d, t) {
          if (mounted) setState(() => _done = d);
        },
      );
      if (!mounted) return;
      setState(() {
        _result = r;
        _step = _Step.done;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Import stopped: $e';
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
            decoration: const BoxDecoration(
              color: kNavy,
              borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
            ),
            child: Row(children: [
              const Icon(Icons.upload_file_rounded, color: Colors.white),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Import Sales from Vyapar',
                    style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              if (_step != _Step.importing)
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
                _Step.reading => _busy('Reading $_fileName …'),
                _Step.preview => _previewView(),
                _Step.importing => _importingView(),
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
                      _parsed = null;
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
                    onPressed: (_replace || _parsed!.toImport.isNotEmpty) ? _import : null,
                    icon: Icon(_replace ? Icons.delete_sweep_rounded : Icons.download_done_rounded, size: 18),
                    label: Text(_replace
                        ? 'Clear & Import all ${_parsed!.bills.length} bills'
                        : (_parsed!.toImport.isEmpty
                        ? 'Nothing new — tick "Clear app sales" to re-import'
                        : 'Import ${_parsed!.toImport.length} bills')),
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

  Widget _busy(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 40),
    child: Column(children: [
      const CircularProgressIndicator(color: kBlue),
      const SizedBox(height: 16),
      Text(text, style: const TextStyle(color: kSub)),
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
    child: Row(children: [
      const Icon(Icons.error_outline_rounded, color: kRed, size: 18),
      const SizedBox(width: 8),
      Expanded(child: Text(_error!, style: const TextStyle(color: kRed, fontSize: 13))),
    ]),
  );

  Widget _pickView() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    _errorBox(),
    const Text('In Vyapar: Reports → Sale → choose the dates → Excel icon. Then choose that file here.',
        style: TextStyle(color: kText, fontSize: 13.5)),
    const SizedBox(height: 10),
    const Text(
      '• "Sale Report" sheet → sale invoices (party, payment type, received, balance, status)\n'
          '• "Item Details" sheet → the items of each invoice\n'
          '• Credit Notes → Sale Returns\n'
          '• Sales already in the app are skipped, so it is safe to import again\n'
          '• New Products stock is NOT changed',
      style: TextStyle(color: kSub, fontSize: 12.5, height: 1.6),
    ),
    const SizedBox(height: 22),
    Center(
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: kBlue,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        ),
        onPressed: _pick,
        icon: const Icon(Icons.folder_open_rounded),
        label: const Text('Choose Vyapar Sale Report (.xlsx)'),
      ),
    ),
    const SizedBox(height: 10),
  ]);

  Widget _count(String label, int n, Color c, {String? sub}) => Expanded(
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
        Text('$n', style: TextStyle(color: c, fontSize: 20, fontWeight: FontWeight.w800)),
        if (sub != null) Text(sub, style: const TextStyle(color: kSub, fontSize: 11)),
      ]),
    ),
  );

  Widget _billList(String title, List<VyBill> list, Color color) {
    if (list.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(8)),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          iconColor: kText,
          collapsedIconColor: kText,
          title: Text('$title (${list.length})',
              style: TextStyle(color: color, fontSize: 13.5, fontWeight: FontWeight.w700)),
          children: [
            for (final b in list)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Row(children: [
                  SizedBox(width: 82, child: Text(_d.format(b.date), style: const TextStyle(fontSize: 12, color: kText))),
                  SizedBox(width: 60, child: Text('#${b.invoiceNo}', style: const TextStyle(fontSize: 12, color: kText))),
                  Expanded(
                    child: Text(b.party, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: kText)),
                  ),
                  SizedBox(
                    width: 100,
                    child: Text(_money.format(b.total), textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 12, color: kText)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Text(b.checkNote, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: kSub)),
                  ),
                ]),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// Sales in the app (same dates) that are not in the Vyapar file —
  /// why the app total can be higher than Vyapar's.
  Widget _appOnlyList(List<Invoice> list) {
    if (list.isEmpty) return const SizedBox.shrink();
    String party(Invoice i) =>
        (i.customer?.name.trim().isNotEmpty ?? false) ? i.customer!.name.trim() : i.vendorName.trim();
    final total = list.fold<double>(0, (s, i) => s + i.displayAmount);
    return Container(
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        color: kAmber.withValues(alpha: 0.05),
        border: Border.all(color: kAmber.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          iconColor: kText,
          collapsedIconColor: kText,
          title: Text('In app but NOT in this Vyapar file (${list.length}) — ${_money.format(total)}',
              style: const TextStyle(color: kAmber, fontSize: 13.5, fontWeight: FontWeight.w700)),
          subtitle: const Text(
              'These make the app total higher than Vyapar. Delete the ones that are wrong or double entries.',
              style: TextStyle(color: kSub, fontSize: 11.5)),
          children: [
            for (final i in list)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Row(children: [
                  SizedBox(
                      width: 82,
                      child: Text(i.purchaseDateTime == null ? i.purchaseDate : _d.format(i.purchaseDateTime!),
                          style: const TextStyle(fontSize: 12, color: kText))),
                  SizedBox(width: 70, child: Text('#${i.invoiceNo}', style: const TextStyle(fontSize: 12, color: kText))),
                  Expanded(
                    child: Text(party(i),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: kText)),
                  ),
                  SizedBox(
                    width: 110,
                    child: Text(_money.format(i.displayAmount),
                        textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: kText)),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 110,
                    child: Text(i.addedBy ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: kSub)),
                  ),
                ]),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _previewView() {
    final p = _parsed!;
    final imp = p.toImport;
    final newSales = imp.where((b) => b.type == VyBillType.sale).toList();
    final newCancelled = imp.where((b) => b.type == VyBillType.cancelled).length;
    final newCredit = imp.where((b) => b.type == VyBillType.creditNote).length;
    final value = newSales.fold<double>(0, (s, b) => s + b.total);
    final first = p.bills.first.date, last = p.bills.last.date;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _errorBox(),
      Text(_fileName, style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 14)),
      Text('${_d.format(first)}  to  ${_d.format(last)}  ·  ${p.bills.length} bills in the file',
          style: const TextStyle(color: kSub, fontSize: 12.5)),
      const SizedBox(height: 14),
      Row(children: [
        _count('Sales', p.count(VyBillType.sale), kNavy),
        const SizedBox(width: 8),
        _count('Cancelled', p.count(VyBillType.cancelled), kSub),
        const SizedBox(width: 8),
        _count('Credit Notes', p.count(VyBillType.creditNote), kAmber),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        _count('Will be imported', imp.length, kGreen,
            sub: '${newSales.length} sales · $newCancelled cancelled · $newCredit credit notes'),
        const SizedBox(width: 8),
        _count('Already in app (skip)', p.duplicates.length, kBlue),
        const SizedBox(width: 8),
        _count('Invoice no. clash (skip)', p.numberUsed.length, kRed),
      ]),
      const SizedBox(height: 8),
      Text('New sales value: ${_money.format(value)}',
          style: const TextStyle(color: kText, fontWeight: FontWeight.w600, fontSize: 13)),
      _billList('Will be imported', imp, kGreen),
      _billList('Already in app — skipped', p.duplicates, kBlue),
      _billList('Invoice number already used — skipped', p.numberUsed, kRed),
      _appOnlyList(p.appOnly),
      if (p.warnings.isNotEmpty) ...[
        const SizedBox(height: 10),
        for (final w in p.warnings) Text('⚠ $w', style: const TextStyle(color: kAmber, fontSize: 12)),
      ],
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
          title: const Text('Clear app sales first, then import everything (fresh copy of Vyapar)',
              style: TextStyle(color: kText, fontSize: 13.5, fontWeight: FontWeight.w600)),
          subtitle: Text(
            'Deletes ${p.appInvoicesInRange} invoices + ${p.appReturnsInRange} sale returns dated '
                '${_d.format(p.firstDate)} to ${_d.format(p.lastDate)} (backup downloads first), '
                'then imports all ${p.bills.length} bills.',
            style: const TextStyle(color: kSub, fontSize: 12),
          ),
        ),
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: _saveCustomers,
        activeColor: kBlue,
        checkColor: Colors.white,
        side: const BorderSide(color: kBlue, width: 2),
        onChanged: (v) => setState(() => _saveCustomers = v ?? true),
        title: const Text('Also add the parties to Customers', style: TextStyle(color: kText, fontSize: 13.5)),
      ),
      const Text(
        'Payment types are matched to this app: Indian bank - Razorpay / Razorpay Account → Indian Razor Pay, '
            'axis bank card machine → Axis Card Machine, JP indian → Indian Bank (original name kept in Notes). '
            'Shipping / other charges are kept so every bill total matches Vyapar.',
        style: TextStyle(color: kSub, fontSize: 11.5, height: 1.5),
      ),
    ]);
  }

  Widget _importingView() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 30),
    child: Column(children: [
      Text(_busyText.isNotEmpty ? _busyText : 'Importing $_done of $_total …',
          style: const TextStyle(color: kText, fontWeight: FontWeight.w600)),
      const SizedBox(height: 14),
      LinearProgressIndicator(
        value: _total == 0 ? null : _done / _total,
        minHeight: 8,
        color: kBlue,
        backgroundColor: kBlue.withValues(alpha: 0.15),
      ),
      const SizedBox(height: 10),
      Text(_busyText.isEmpty && _done >= _total ? 'Saving customers …' : 'Please keep this window open',
          style: const TextStyle(color: kSub, fontSize: 12)),
    ]),
  );

  Widget _doneView() {
    final r = _result!;
    return Column(children: [
      const Icon(Icons.check_circle_rounded, color: kGreen, size: 56),
      const SizedBox(height: 10),
      const Text('Import finished', style: TextStyle(color: kText, fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: 14),
      Row(children: [
        _count('Sales', r.sales, kNavy),
        const SizedBox(width: 8),
        _count('Cancelled', r.cancelled, kSub),
        const SizedBox(width: 8),
        _count('Credit Notes', r.creditNotes, kAmber),
        const SizedBox(width: 8),
        _count('Customers', r.customers, kBlue),
      ]),
      const SizedBox(height: 12),
      Text('Saved under ${branchDisplayName(_branch)}. New Products stock was not changed.',
          style: const TextStyle(color: kSub, fontSize: 12.5)),
    ]);
  }
}
