// lib/screens/drone_service/service_visit_dialogs.dart
//
// Shared by the Add/Edit Service screen and the Drone Service dashboard:
//   • showVisitInDialog   — drone comes IN: pick which service, date/time
//                           (default = now, can be changed manually)
//   • showVisitOutDialog  — drone goes OUT: Complete/Handover or
//                           Return/Handover, date/time (default now / manual)
//   • pickServiceDateTime — date + time picker used everywhere
//   • ServiceWhenCard     — "default / manual" date-time display

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../constants/drone_service_options.dart';

const Color _kNavy = Color(0xFF0A1628);
const Color _kTeal = Color(0xFF00D4AA);
const Color _kGreen = Color(0xFF00B894);
const Color _kCoral = Color(0xFFFF6B6B);
const Color _kSurface = Color(0xFFF0F4F8);

Widget _tealTheme(BuildContext ctx, Widget? child) => Theme(
  data: Theme.of(ctx).copyWith(
    colorScheme: Theme.of(ctx).colorScheme.copyWith(primary: _kTeal),
  ),
  child: child!,
);

/// Date picker followed by time picker. Returns null if cancelled.
Future<DateTime?> pickServiceDateTime(
    BuildContext context,
    DateTime initial, {
      DateTime? notBefore,
    }) async {
  final now = DateTime.now();
  final first = notBefore != null
      ? DateTime(notBefore.year, notBefore.month, notBefore.day)
      : now.subtract(const Duration(days: 365 * 2));
  final last = now.add(const Duration(days: 30));
  var init = initial;
  if (init.isBefore(first)) init = first;
  if (init.isAfter(last)) init = last;

  final date = await showDatePicker(
    context: context,
    initialDate: init,
    firstDate: first,
    lastDate: last,
    builder: _tealTheme,
  );
  if (date == null || !context.mounted) return null;

  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(initial),
    builder: _tealTheme,
  );
  if (time == null) return null;
  return DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

InputDecoration _dec(String label, IconData icon) => InputDecoration(
  labelText: label,
  labelStyle: TextStyle(color: Colors.grey.shade600, fontSize: 13),
  floatingLabelStyle: const TextStyle(color: _kTeal, fontSize: 13),
  prefixIcon: Icon(icon, color: _kTeal, size: 20),
  filled: true,
  fillColor: Colors.white,
  border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
  enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: Colors.grey.shade300)),
  focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: _kTeal, width: 1.5)),
  errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: _kCoral, width: 1.5)),
  focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: _kCoral, width: 1.5)),
);

/// Shows a date-time with "Default (now)" / "Set manually" and the buttons
/// to change it or reset it back to now.
class ServiceWhenCard extends StatelessWidget {
  final String label;
  final DateTime when;
  final bool manual;
  final VoidCallback onNow;
  final VoidCallback onChange;

  const ServiceWhenCard({
    super.key,
    required this.label,
    required this.when,
    required this.manual,
    required this.onNow,
    required this.onChange,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: _kSurface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        const Icon(Icons.event_rounded, size: 18, color: _kTeal),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
              const SizedBox(height: 2),
              Text(DateFormat('EEE, d MMM yyyy · h:mm a').format(when),
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: _kNavy)),
              const SizedBox(height: 2),
              Text(manual ? 'Set manually' : 'Default: current date & time',
                  style: TextStyle(
                      fontSize: 10.5,
                      color: manual ? Colors.orange.shade700 : _kGreen,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        if (manual)
          TextButton(
            onPressed: onNow,
            child: const Text('Now',
                style: TextStyle(color: _kNavy, fontWeight: FontWeight.w700)),
          ),
        IconButton(
          tooltip: 'Change date & time',
          onPressed: onChange,
          icon: const Icon(Icons.edit_calendar_rounded, color: _kTeal, size: 20),
        ),
      ]),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════
// CHECK-IN DIALOG
// ═════════════════════════════════════════════════════════════════════════

class VisitInResult {
  final String serviceType;
  final DateTime at;
  final String by;
  const VisitInResult(
      {required this.serviceType, required this.at, required this.by});
}

Future<VisitInResult?> showVisitInDialog(
    BuildContext context, {
      required String droneName,
      required String defaultName,
      String? initialServiceType,
      DateTime? initialAt,
    }) =>
    showDialog<VisitInResult>(
      context: context,
      builder: (_) => _VisitInDialog(
        droneName: droneName,
        defaultName: defaultName,
        initialServiceType: initialServiceType,
        initialAt: initialAt,
      ),
    );

class _VisitInDialog extends StatefulWidget {
  final String droneName;
  final String defaultName;
  final String? initialServiceType;
  final DateTime? initialAt;
  const _VisitInDialog({
    required this.droneName,
    required this.defaultName,
    this.initialServiceType,
    this.initialAt,
  });

  @override
  State<_VisitInDialog> createState() => _VisitInDialogState();
}

class _VisitInDialogState extends State<_VisitInDialog> {
  final _formKey = GlobalKey<FormState>();
  final _customCtrl = TextEditingController();
  late String _type;
  late DateTime _when;
  bool _manual = false;

  @override
  void initState() {
    super.initState();
    _when = widget.initialAt ?? DateTime.now();
    _manual = widget.initialAt != null;
    final t = widget.initialServiceType;
    if (t == null || t.isEmpty) {
      _type = kServiceTypes.first;
    } else if (kServiceTypes.contains(t)) {
      _type = t;
    } else {
      _type = 'Other';
      _customCtrl.text = t;
    }
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _change() async {
    final picked = await pickServiceDateTime(context, _when);
    if (picked == null || !mounted) return;
    setState(() {
      _when = picked;
      _manual = true;
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final type = _type == 'Other' ? _customCtrl.text.trim() : _type;
    Navigator.pop(
        context, VisitInResult(serviceType: type, at: _when, by: widget.defaultName));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
              color: _kTeal.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10)),
          child: const Icon(Icons.login_rounded, color: _kTeal, size: 20),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Check In Drone',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800, color: _kNavy)),
            Text(widget.droneName,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
          ]),
        ),
      ]),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              value: _type,
              isExpanded: true,
              dropdownColor: Colors.white,
              style: const TextStyle(color: _kNavy, fontSize: 15),
              decoration:
              _dec('Service for this visit', Icons.miscellaneous_services_rounded),
              items: kServiceTypes
                  .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                  .toList(),
              onChanged: (v) => setState(() => _type = v ?? _type),
            ),
            if (_type == 'Other') ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _customCtrl,
                cursorColor: _kTeal,
                decoration: _dec('Enter service detail', Icons.edit_note_rounded),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Please type the service'
                    : null,
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              initialValue: widget.defaultName,
              readOnly: true,
              decoration: _dec('Received by (auto)', Icons.person_outline_rounded),
            ),
            const SizedBox(height: 12),
            ServiceWhenCard(
              label: 'Check-in date & time',
              when: _when,
              manual: _manual,
              onNow: () => setState(() {
                _when = DateTime.now();
                _manual = false;
              }),
              onChange: _change,
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: Colors.grey.shade600)),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: _kTeal,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: const Text('Check In',
              style: TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════
// CHECK-OUT / HANDOVER DIALOG
// ═════════════════════════════════════════════════════════════════════════

class VisitOutResult {
  final String handoverType;
  final DateTime at;
  final String by;
  final String? parts;
  final String? note;
  const VisitOutResult({
    required this.handoverType,
    required this.at,
    required this.by,
    this.parts,
    this.note,
  });
}

Future<VisitOutResult?> showVisitOutDialog(
    BuildContext context, {
      required String droneName,
      required String defaultName,
      required DateTime inAt,
      String? initialHandover,
      String? initialParts,
    }) =>
    showDialog<VisitOutResult>(
      context: context,
      builder: (_) => _VisitOutDialog(
        droneName: droneName,
        defaultName: defaultName,
        inAt: inAt,
        initialHandover: initialHandover,
        initialParts: initialParts,
      ),
    );

class _VisitOutDialog extends StatefulWidget {
  final String droneName;
  final String defaultName;
  final DateTime inAt;
  final String? initialHandover;
  final String? initialParts;
  const _VisitOutDialog({
    required this.droneName,
    required this.defaultName,
    required this.inAt,
    this.initialHandover,
    this.initialParts,
  });

  @override
  State<_VisitOutDialog> createState() => _VisitOutDialogState();
}

class _VisitOutDialogState extends State<_VisitOutDialog> {
  late String _handover;
  late DateTime _when;
  bool _manual = false;
  String? _error;
  final _partsCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _handover = kHandoverTypes.contains(widget.initialHandover)
        ? widget.initialHandover!
        : kHandoverCompleted;
    _when = DateTime.now();
    if (_when.isBefore(widget.inAt)) _when = widget.inAt;
    _partsCtrl.text = widget.initialParts ?? '';
  }

  @override
  void dispose() {
    _partsCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _change() async {
    final picked =
    await pickServiceDateTime(context, _when, notBefore: widget.inAt);
    if (picked == null || !mounted) return;
    setState(() {
      _when = picked;
      _manual = true;
      _error = null;
    });
  }

  void _submit() {
    if (_when.isBefore(widget.inAt)) {
      setState(() => _error = 'Out time cannot be before the check-in time.');
      return;
    }
    Navigator.pop(
      context,
      VisitOutResult(
        handoverType: _handover,
        at: _when,
        by: widget.defaultName,
        parts: _partsCtrl.text.trim().isEmpty ? null : _partsCtrl.text.trim(),
        note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
      ),
    );
  }

  Widget _handoverTile(String type) {
    final selected = _handover == type;
    final color = type == kHandoverCompleted ? _kGreen : Colors.orange.shade700;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => setState(() => _handover = type),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.10) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: selected ? color : Colors.grey.shade300,
              width: selected ? 1.6 : 1),
        ),
        child: Row(children: [
          Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: selected ? color : Colors.grey.shade400,
              size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(kHandoverLabels[type]!,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: selected ? color : _kNavy)),
              const SizedBox(height: 2),
              Text(kHandoverHints[type]!,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
            ]),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
              color: _kGreen.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10)),
          child: const Icon(Icons.logout_rounded, color: _kGreen, size: 20),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Handover Drone',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800, color: _kNavy)),
            Text(widget.droneName,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
          ]),
        ),
      ]),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _handoverTile(kHandoverCompleted),
          _handoverTile(kHandoverReturned),
          const SizedBox(height: 4),
          TextFormField(
            controller: _partsCtrl,
            maxLines: 2,
            cursorColor: _kTeal,
            decoration: _dec('Parts replaced / used (optional)', Icons.settings_suggest_outlined),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _noteCtrl,
            maxLines: 2,
            cursorColor: _kTeal,
            decoration: _dec('Note (optional)', Icons.notes_rounded),
          ),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: widget.defaultName,
            readOnly: true,
            decoration: _dec('Handed over by (auto)', Icons.person_outline_rounded),
          ),
          const SizedBox(height: 12),
          ServiceWhenCard(
            label: 'Check-out date & time',
            when: _when,
            manual: _manual,
            onNow: () => setState(() {
              final n = DateTime.now();
              _when = n.isBefore(widget.inAt) ? widget.inAt : n;
              _manual = false;
              _error = null;
            }),
            onChange: _change,
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!,
                  style: const TextStyle(color: _kCoral, fontSize: 12)),
            ),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: Colors.grey.shade600)),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: _kGreen,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: Text(kHandoverLabels[_handover]!,
              style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    );
  }
}