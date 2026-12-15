// lib/widgets/common/serial_numbers_dialog.dart
//
// One serial number per unit — used by New Products, Sales (New Sale)
// and Purchase / Purchase Order.
//
//   SerialNumbersButton  -> small button "Serial Nos 2/4". Tap opens the
//                           dialog. Fits inside table cells and forms.
//   showSerialNumbersDialog
//                        -> one box per unit (qty 4 -> 4 boxes), a "Paste
//                           all" option, duplicate check, and (for sales)
//                           tap-to-fill chips of the serials in stock.
//
// Serials are optional: Save works with some boxes empty (e.g. screws).

import 'package:flutter/material.dart';

import 'package:cda_inventory/models/new_product.dart' show parseSerialList;

const Color _kNavy = Color(0xFF0D1B4B);
const Color _kGreen = Color(0xFF00A884);
const Color _kBorder = Color(0xFFCBD5E1);

/// Joins serials for a single text field / PDF cell.
String joinSerials(List<String> serials) => serials.join(', ');

/// Splits "A1, A2\nA3" into ['A1','A2','A3'].
List<String> splitSerials(String text) => parseSerialList(text);

/// Small dialog to paste many serials at once. Returns the list or null.
Future<List<String>?> showPasteSerialsDialog(BuildContext context) async {
  final ctrl = TextEditingController();
  final text = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      title: const Text('Paste serial numbers',
          style: TextStyle(color: _kNavy, fontSize: 17, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 8,
          style: const TextStyle(color: Colors.black87),
          decoration: const InputDecoration(
            hintText: 'One per line, or separated by commas\nSN001\nSN002\nSN003',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: _kGreen, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(ctx, ctrl.text),
          child: const Text('Fill'),
        ),
      ],
    ),
  );
  ctrl.dispose();
  return text == null ? null : splitSerials(text);
}

/// Opens the dialog. Returns the new list, or null when cancelled.
Future<List<String>?> showSerialNumbersDialog(
    BuildContext context, {
      required int quantity,
      required List<String> initial,
      String itemName = '',
      List<String> pickFrom = const [],
    }) {
  return showDialog<List<String>>(
    context: context,
    builder: (_) => _SerialNumbersDialog(
      quantity: quantity,
      initial: initial,
      itemName: itemName,
      pickFrom: pickFrom,
    ),
  );
}

class _SerialNumbersDialog extends StatefulWidget {
  const _SerialNumbersDialog({
    required this.quantity,
    required this.initial,
    required this.itemName,
    required this.pickFrom,
  });

  final int quantity;
  final List<String> initial;
  final String itemName;
  final List<String> pickFrom;

  @override
  State<_SerialNumbersDialog> createState() => _SerialNumbersDialogState();
}

class _SerialNumbersDialogState extends State<_SerialNumbersDialog> {
  late final List<TextEditingController> _ctrls;
  String? _error;

  int get _count => widget.quantity < 1 ? 1 : widget.quantity;

  @override
  void initState() {
    super.initState();
    _ctrls = List.generate(
      _count,
          (i) => TextEditingController(
          text: i < widget.initial.length ? widget.initial[i] : ''),
    );
  }

  @override
  void dispose() {
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  Set<String> get _usedLower =>
      _ctrls.map((c) => c.text.trim().toLowerCase()).where((t) => t.isNotEmpty).toSet();

  int get _filled => _ctrls.where((c) => c.text.trim().isNotEmpty).length;

  void _fillNextEmpty(String serial) {
    for (final c in _ctrls) {
      if (c.text.trim().isEmpty) {
        setState(() {
          c.text = serial;
          _error = null;
        });
        return;
      }
    }
    setState(() => _error = 'All $_count boxes are filled. Clear one first.');
  }

  void _removeSerial(String serial) {
    for (final c in _ctrls) {
      if (c.text.trim().toLowerCase() == serial.toLowerCase()) {
        setState(() => c.text = '');
        return;
      }
    }
  }

  Future<void> _pasteAll() async {
    final list = await showPasteSerialsDialog(context);
    if (list == null || !mounted) return;
    setState(() {
      for (var i = 0; i < _ctrls.length; i++) {
        _ctrls[i].text = i < list.length ? list[i] : '';
      }
      _error = list.length > _count
          ? '${list.length} pasted, only the first $_count kept (qty is $_count).'
          : null;
    });
  }

  void _save() {
    final values = _ctrls.map((c) => c.text.trim()).toList();
    final seen = <String>{};
    for (final v in values) {
      if (v.isEmpty) continue;
      if (!seen.add(v.toLowerCase())) {
        setState(() => _error = 'Serial "$v" is entered twice.');
        return;
      }
    }
    Navigator.pop(context, values.where((v) => v.isNotEmpty).toList());
  }

  Widget _tableRow(int i) {
    final c = _ctrls[i];
    return Container(
      decoration: BoxDecoration(
        color: i.isEven ? Colors.white : const Color(0xFFF8FAFC),
        border: const Border(bottom: BorderSide(color: _kBorder)),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 64,
              child: Center(
                child: Text('${i + 1}',
                    style: const TextStyle(
                        color: _kNavy,
                        fontSize: 14,
                        fontWeight: FontWeight.w700)),
              ),
            ),
            Container(width: 1, color: _kBorder),
            Expanded(
              child: TextField(
                controller: c,
                autofocus: i == 0 && widget.initial.isEmpty,
                textInputAction: i == _ctrls.length - 1
                    ? TextInputAction.done
                    : TextInputAction.next,
                onChanged: (_) => setState(() => _error = null),
                style: const TextStyle(color: Colors.black87, fontSize: 14),
                cursorColor: _kNavy,
                decoration: InputDecoration(
                  hintText: 'Enter serial no.',
                  hintStyle:
                  TextStyle(color: Colors.grey.shade400, fontSize: 13.5),
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: const UnderlineInputBorder(
                      borderSide: BorderSide(color: _kGreen, width: 2)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 13),
                  suffixIcon: c.text.isEmpty
                      ? null
                      : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close,
                        size: 16, color: Colors.black45),
                    onPressed: () => setState(() => c.text = ''),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final used = _usedLower;
    final title = widget.itemName.trim().isEmpty
        ? 'Serial Numbers'
        : 'Serial Numbers - ${widget.itemName.trim()}';

    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 12, 0),
      title: Row(
        children: [
          Expanded(
            child: Text(title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: _kNavy, fontSize: 17, fontWeight: FontWeight.w700)),
          ),
          TextButton.icon(
            onPressed: _pasteAll,
            icon: const Icon(Icons.content_paste_rounded, size: 18),
            label: const Text('Paste all'),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Qty $_count  •  $_filled of $_count entered',
                style: TextStyle(color: Colors.grey.shade700, fontSize: 12.5)),
            if (widget.pickFrom.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text('In stock - tap to add',
                  style: TextStyle(
                      color: _kNavy, fontSize: 12.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 110),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final sn in widget.pickFrom)
                        FilterChip(
                          label: Text(sn, style: const TextStyle(fontSize: 12)),
                          selected: used.contains(sn.toLowerCase()),
                          selectedColor: _kGreen.withValues(alpha: 0.18),
                          checkmarkColor: _kGreen,
                          onSelected: (on) =>
                          on ? _fillNextEmpty(sn) : _removeSerial(sn),
                        ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 18),
            ] else
              const SizedBox(height: 10),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!,
                    style: TextStyle(color: Colors.red.shade700, fontSize: 12.5)),
              ),
            // ── Table: Qty no. | Serial No. ─────────────────────────
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: _kBorder),
                  borderRadius: BorderRadius.circular(8),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    // Header
                    Container(
                      color: _kNavy,
                      child: const Row(
                        children: [
                          SizedBox(
                            width: 64,
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 10),
                              child: Text('Qty',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700)),
                            ),
                          ),
                          _HeaderDivider(),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              child: Text('Serial No.',
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Rows
                    Expanded(
                      child: ListView.builder(
                        itemCount: _ctrls.length,
                        itemBuilder: (_, i) => _tableRow(i),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: _kGreen,
            foregroundColor: Colors.white,
          ),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Compact button showing "Serial Nos 2/4". Tap -> dialog.
class SerialNumbersButton extends StatelessWidget {
  const SerialNumbersButton({
    super.key,
    required this.quantity,
    required this.serials,
    required this.onChanged,
    this.itemName = '',
    this.pickFrom = const [],
    this.dense = false,
    this.label = 'Serial Nos',
  });

  final int quantity;
  final List<String> serials;
  final ValueChanged<List<String>> onChanged;
  final String itemName;
  final List<String> pickFrom;

  /// true = small, for table cells.
  final bool dense;
  final String label;

  Future<void> _open(BuildContext context) async {
    final res = await showSerialNumbersDialog(
      context,
      quantity: quantity,
      initial: serials,
      itemName: itemName,
      pickFrom: pickFrom,
    );
    if (res != null) onChanged(res);
  }

  @override
  Widget build(BuildContext context) {
    final q = quantity < 1 ? 1 : quantity;
    final n = serials.length;
    final full = n >= q && n > 0;
    final over = n > q;
    final color = over
        ? Colors.red.shade700
        : full
        ? _kGreen
        : (n > 0 ? Colors.orange.shade800 : Colors.grey.shade700);
    final text = dense ? '$n/$q' : '$label  $n/$q';

    return Tooltip(
      message: n == 0 ? 'Add serial numbers' : joinSerials(serials),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          side: BorderSide(color: color.withValues(alpha: 0.6)),
          padding: dense
              ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4)
              : const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          minimumSize: dense ? const Size(0, 30) : const Size(0, 44),
          tapTargetSize:
          dense ? MaterialTapTargetSize.shrinkWrap : MaterialTapTargetSize.padded,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(dense ? 6 : 10)),
        ),
        onPressed: () => _open(context),
        icon: Icon(Icons.qr_code_2_rounded, size: dense ? 14 : 18),
        label: Text(text,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: dense ? 11.5 : 13.5, fontWeight: FontWeight.w700)),
      ),
    );
  }
}

class _HeaderDivider extends StatelessWidget {
  const _HeaderDivider();

  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 38, color: Colors.white24);
}

// ═══════════════════════════════════════════════════════════════════════════
//  SerialNumbersTable — the same Qty | Serial No. table, shown INLINE on a
//  page (no popup). Rows follow [quantity]: qty 5 -> 5 rows. Values typed
//  stay in their rows when qty changes. [onChanged] gets the filled serials.
// ═══════════════════════════════════════════════════════════════════════════

/// true when the list has the same serial twice (case ignored).
bool serialsHaveDuplicates(List<String> serials) {
  final seen = <String>{};
  for (final s in serials) {
    if (!seen.add(s.trim().toLowerCase())) return true;
  }
  return false;
}

class SerialNumbersTable extends StatefulWidget {
  const SerialNumbersTable({
    super.key,
    required this.quantity,
    required this.initial,
    required this.onChanged,
    this.title = 'Serial Numbers',
    this.maxTableHeight = 360,
    this.pickFrom = const [],
    this.compact = false,
  });

  final int quantity;
  final List<String> initial;
  final ValueChanged<List<String>> onChanged;
  final String title;

  /// Serials in stock (sales). Shown as chips; tap fills the next empty row.
  final List<String> pickFrom;

  /// Smaller rows for item lines inside Sales / Purchase.
  final bool compact;

  /// Table scrolls inside this height when there are many rows.
  final double maxTableHeight;

  @override
  State<SerialNumbersTable> createState() => _SerialNumbersTableState();
}

class _SerialNumbersTableState extends State<SerialNumbersTable> {
  // Holds every row ever shown. Only the first [_count] are visible, so
  // values are kept while qty is being retyped (5 -> '' -> 6).
  final List<TextEditingController> _all = [];

  int get _count => widget.quantity < 0 ? 0 : widget.quantity;

  List<TextEditingController> get _ctrls => _all.take(_count).toList();

  @override
  void initState() {
    super.initState();
    _sync(initial: widget.initial);
  }

  @override
  void didUpdateWidget(covariant SerialNumbersTable old) {
    super.didUpdateWidget(old);
    if (old.quantity != widget.quantity) {
      _sync();
      // Report after build so the parent drops serials beyond the new qty.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _emit();
      });
    }
  }

  /// Adds rows when quantity grows. Rows are never thrown away here.
  void _sync({List<String>? initial}) {
    while (_all.length < _count) {
      final i = _all.length;
      _all.add(TextEditingController(
          text: initial != null && i < initial.length ? initial[i] : ''));
    }
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  void _emit() {
    widget.onChanged(_ctrls
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .toList());
  }

  Future<void> _paste() async {
    final list = await showPasteSerialsDialog(context);
    if (list == null || !mounted) return;
    setState(() {
      for (var i = 0; i < _ctrls.length; i++) {
        _ctrls[i].text = i < list.length ? list[i] : '';
      }
    });
    _emit();
    if (list.length > _count) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            '${list.length} pasted, only the first $_count kept (qty is $_count).'),
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  void _toggleStock(String sn) {
    final low = sn.toLowerCase();
    for (final c in _ctrls) {
      if (c.text.trim().toLowerCase() == low) {
        setState(() => c.clear());
        _emit();
        return;
      }
    }
    for (final c in _ctrls) {
      if (c.text.trim().isEmpty) {
        setState(() => c.text = sn);
        _emit();
        return;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('All $_count rows are filled. Clear one first.'),
      behavior: SnackBarBehavior.floating,
    ));
  }

  void _clearAll() {
    setState(() {
      for (final c in _ctrls) {
        c.clear();
      }
    });
    _emit();
  }

  /// Lower-case values that appear more than once.
  Set<String> get _dupes {
    final seen = <String>{};
    final d = <String>{};
    for (final c in _ctrls) {
      final v = c.text.trim().toLowerCase();
      if (v.isEmpty) continue;
      if (!seen.add(v)) d.add(v);
    }
    return d;
  }

  @override
  Widget build(BuildContext context) {
    _sync(); // safety: rows for the current qty always exist
    final filled = _ctrls.where((c) => c.text.trim().isNotEmpty).length;
    final dupes = _dupes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.qr_code_2_rounded, size: 18, color: _kNavy),
            const SizedBox(width: 6),
            Flexible(
              child: Text(widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: _kNavy, fontSize: 14, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 8),
            Text(_count == 0 ? '' : '$filled/$_count',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12.5)),
            const Spacer(),
            if (_count > 0) ...[
              TextButton.icon(
                onPressed: _paste,
                icon: const Icon(Icons.content_paste_rounded, size: 17),
                label: const Text('Paste all'),
              ),
              if (filled > 0)
                TextButton(
                  onPressed: _clearAll,
                  child: Text('Clear',
                      style: TextStyle(color: Colors.red.shade700)),
                ),
            ],
          ],
        ),
        if (widget.pickFrom.isNotEmpty && _count > 0) ...[
          const SizedBox(height: 4),
          Text('In stock - tap to add',
              style: TextStyle(
                  color: Colors.grey.shade700,
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 96),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final sn in widget.pickFrom)
                    FilterChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(sn, style: const TextStyle(fontSize: 12)),
                      selected: _ctrls.any((c) =>
                      c.text.trim().toLowerCase() == sn.toLowerCase()),
                      selectedColor: _kGreen.withValues(alpha: 0.18),
                      checkmarkColor: _kGreen,
                      onSelected: (_) => _toggleStock(sn),
                    ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 6),
        if (_count == 0)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border.all(color: _kBorder),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text('Enter quantity to add serial numbers',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
          )
        else
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: _kBorder),
              borderRadius: BorderRadius.circular(8),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Container(
                  color: _kNavy,
                  child: const Row(
                    children: [
                      SizedBox(
                        width: 64,
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 10),
                          child: Text('Qty',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700)),
                        ),
                      ),
                      _HeaderDivider(),
                      Expanded(
                        child: Padding(
                          padding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          child: Text('Serial No.',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: widget.maxTableHeight),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _ctrls.length,
                    itemBuilder: (_, i) => _row(i, dupes),
                  ),
                ),
              ],
            ),
          ),
        if (dupes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Same serial number entered twice - fix the red rows.',
                style: TextStyle(color: Colors.red.shade700, fontSize: 12.5)),
          ),
      ],
    );
  }

  Widget _row(int i, Set<String> dupes) {
    final c = _ctrls[i];
    final isDupe = dupes.contains(c.text.trim().toLowerCase());
    return Container(
      decoration: BoxDecoration(
        color: isDupe
            ? Colors.red.shade50
            : (i.isEven ? Colors.white : const Color(0xFFF8FAFC)),
        border: Border(
            bottom: i == _ctrls.length - 1
                ? BorderSide.none
                : const BorderSide(color: _kBorder)),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 64,
              child: Center(
                child: Text('${i + 1}',
                    style: const TextStyle(
                        color: _kNavy, fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ),
            Container(width: 1, color: _kBorder),
            Expanded(
              child: TextField(
                controller: c,
                textInputAction: TextInputAction.next,
                onChanged: (_) {
                  setState(() {});
                  _emit();
                },
                style: TextStyle(
                    color: isDupe ? Colors.red.shade800 : Colors.black87,
                    fontSize: 14),
                cursorColor: _kNavy,
                decoration: InputDecoration(
                  hintText: 'Enter serial no.',
                  hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 13.5),
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: const UnderlineInputBorder(
                      borderSide: BorderSide(color: _kGreen, width: 2)),
                  contentPadding: EdgeInsets.symmetric(
                      horizontal: 12, vertical: widget.compact ? 9 : 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
