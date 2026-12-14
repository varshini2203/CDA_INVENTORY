// lib/screens/drone_service/add_service_screen.dart
//
// Add (or edit, when `existing` is passed) a Drone Service booking.
//
// NEW in this version:
//   • Service location (At Shop / manual text)
//   • Parts description
//   • Drone In / Out as VISITS — the same drone can come in many times and
//     each visit has its own service, default-or-manual date/time and a
//     Complete/Handover or Return/Handover
//   • Payment details (total, paid, balance, mode, date)
//   • Status / completedAt / "by" fields are derived from the visits on
//     save, so editing never wipes who received or handed over the drone.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../models/drone.dart';
import '../../models/drone_service_record.dart';
import '../../services/drone_service.dart';
import '../../services/current_user_service.dart';
import '../../services/drone_service_booking_service.dart';
import '../../constants/drone_categories.dart';
import '../../constants/drone_service_options.dart';
import '../../constants/payment_modes.dart';
import '../../core/access/access_scope.dart';
import 'service_visit_dialogs.dart';

class AddServiceScreen extends StatefulWidget {
  final DroneServiceRecord? existing;
  const AddServiceScreen({super.key, this.existing});

  @override
  State<AddServiceScreen> createState() => _AddServiceScreenState();
}

class _AddServiceScreenState extends State<AddServiceScreen> {
  final _formKey = GlobalKey<FormState>();
  final _droneNameCtrl = TextEditingController();
  final _technicianCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _customerNameCtrl = TextEditingController();
  final _customerPhoneCtrl = TextEditingController();
  final _customerAddressCtrl = TextEditingController();
  final _issueCtrl = TextEditingController();
  final _costCtrl = TextEditingController();
  final _customServiceTypeCtrl = TextEditingController();
  final _locationCtrl = TextEditingController();
  final _partsCtrl = TextEditingController();
  final _totalCtrl = TextEditingController();
  final _paidCtrl = TextEditingController();

  final _bookingService = DroneServiceBookingService();
  final _droneService = DroneService();

  String _serviceType = kServiceTypes.first;
  String _locationType = kLocationShop;
  String _branch = kBranchOptions.first;
  String _priority = 'Normal';
  String? _linkedDroneId;
  bool _saving = false;

  // Payment
  String _paymentMode = kDefaultPaymentMode;
  DateTime _paymentDate = DateTime.now();
  bool _paymentDateManual = false;

  String _handledBy = CurrentUserService.nameSync;
  DateTime _now = DateTime.now();
  Timer? _clock;

  // All trips of the drone to the shop for this booking.
  List<ServiceVisit> _visits = [];

  // Handover — common to EVERY service; it does not need a check-in.
  // null = not handed over yet.
  String? _handoverType;
  DateTime _handoverAt = DateTime.now();
  bool _handoverManual = false;
  String _handoverBy = CurrentUserService.nameSync;

  DateTime _scheduledAt = DateTime.now().add(const Duration(days: 1));

  List<Drone> _fleet = [];
  bool _fleetLoading = true;

  static const Color kNavy = Color(0xFF0A1628);
  static const Color kTeal = Color(0xFF00D4AA);
  static const Color kCoral = Color(0xFFFF6B6B);
  static const Color kSurface = Color(0xFFF0F4F8);
  static const Color kGreen = Color(0xFF00B894);

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _droneNameCtrl.text = e.droneName;
      _technicianCtrl.text = e.technician;
      _notesCtrl.text = e.notes ?? '';
      _customerNameCtrl.text = e.customerName ?? '';
      _customerPhoneCtrl.text = e.customerPhone ?? '';
      _customerAddressCtrl.text = e.customerAddress ?? '';
      _issueCtrl.text = e.issueDescription ?? '';
      _costCtrl.text = e.cost?.toString() ?? '';
      _partsCtrl.text = e.partsDescription ?? '';
      if (kServiceTypes.contains(e.serviceType)) {
        _serviceType = e.serviceType;
      } else {
        _serviceType = 'Other';
        _customServiceTypeCtrl.text = e.serviceType;
      }
      final loc = (e.serviceLocation ?? '').trim();
      if (loc.isEmpty || loc == kLocationShop) {
        _locationType = kLocationShop;
      } else {
        _locationType = kLocationOther;
        _locationCtrl.text = loc;
      }
      _branch = e.branch;
      _priority = e.priority;
      _linkedDroneId = e.droneId;
      _scheduledAt = e.scheduledAt;
      _visits = List<ServiceVisit>.from(e.effectiveVisits);
      final lastV = _visits.isEmpty ? null : _visits.last;
      final savedOutAt = lastV?.outAt ?? e.checkedOutAt;
      if (savedOutAt != null) {
        _handoverType =
            lastV?.handoverType ?? e.handoverType ?? kHandoverCompleted;
        _handoverAt = savedOutAt;
        _handoverManual = true;
        _handoverBy = lastV?.outBy ?? e.checkedOutBy ?? _handoverBy;
      }
      _totalCtrl.text = e.totalAmount?.toString() ?? '';
      _paidCtrl.text = e.paidAmount?.toString() ?? '';
      _paymentMode = resolvePaymentMode(e.paymentMode);
      if (e.paymentDate != null) {
        _paymentDate = e.paymentDate!;
        _paymentDateManual = true;
      }
    }
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    if (e != null && (e.createdBy ?? '').trim().isNotEmpty) {
      _handledBy = e.createdBy!.trim();
    } else {
      CurrentUserService.getName().then((n) {
        if (mounted) setState(() => _handledBy = n);
      });
    }
    if (_handoverType == null) {
      CurrentUserService.getName().then((n) {
        if (mounted) setState(() => _handoverBy = n);
      });
    }
    _loadFleet();
  }

  Future<void> _loadFleet() async {
    final result = await _droneService.getDrones();
    if (!mounted) return;
    setState(() {
      _fleetLoading = false;
      if (result.success) _fleet = result.data!;
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _droneNameCtrl.dispose();
    _technicianCtrl.dispose();
    _notesCtrl.dispose();
    _customerNameCtrl.dispose();
    _customerPhoneCtrl.dispose();
    _customerAddressCtrl.dispose();
    _issueCtrl.dispose();
    _costCtrl.dispose();
    _customServiceTypeCtrl.dispose();
    _locationCtrl.dispose();
    _partsCtrl.dispose();
    _totalCtrl.dispose();
    _paidCtrl.dispose();
    super.dispose();
  }

  String get _effectiveServiceType =>
      _serviceType == 'Other' ? _customServiceTypeCtrl.text.trim() : _serviceType;

  // ── Visits: check in / handover / edit times / remove ─────────────────

  bool get _hasOpenVisit => _visits.isNotEmpty && _visits.last.isOpen;

  Future<void> _checkIn() async {
    final name = await CurrentUserService.getName();
    if (!mounted) return;
    final r = await showVisitInDialog(
      context,
      droneName: _droneNameCtrl.text.trim().isEmpty ? 'Drone' : _droneNameCtrl.text.trim(),
      defaultName: name,
      initialServiceType: _effectiveServiceType,
    );
    if (r == null) return;
    setState(() {
      _visits.add(
          ServiceVisit(serviceType: r.serviceType, inAt: r.at, inBy: r.by));
      _handoverType = null; // a new visit is open again
    });
    _showSnack('Drone checked in', color: kGreen);
  }

  void _selectHandover(String type) {
    setState(() {
      if (_handoverType == type) {
        _handoverType = null; // tap again to clear
        return;
      }
      _handoverType = type;
      if (!_handoverManual) _handoverAt = DateTime.now();
    });
  }

  Future<void> _pickHandoverTime() async {
    final inAt = _visits.isNotEmpty ? _visits.last.inAt : null;
    final picked =
    await pickServiceDateTime(context, _handoverAt, notBefore: inAt);
    if (picked == null || !mounted) return;
    setState(() {
      _handoverAt = picked;
      _handoverManual = true;
    });
  }

  Future<void> _editVisitTime(int i, bool isIn) async {
    final v = _visits[i];
    final initial = isIn ? v.inAt : (v.outAt ?? DateTime.now());
    final picked = await pickServiceDateTime(context, initial,
        notBefore: isIn ? null : v.inAt);
    if (picked == null || !mounted) return;
    if (!isIn && picked.isBefore(v.inAt)) {
      _showSnack('Out time cannot be before the check-in time', isError: true);
      return;
    }
    if (isIn && v.outAt != null && picked.isAfter(v.outAt!)) {
      _showSnack('In time cannot be after the check-out time', isError: true);
      return;
    }
    setState(() => _visits[i] =
    isIn ? v.copyWith(inAt: picked) : v.copyWith(outAt: picked));
  }

  void _removeVisit(int i) {
    setState(() => _visits.removeAt(i));
  }

  // ── Save ───────────────────────────────────────────────────────────────

  Future<void> _save() async {
    if (!requireEditAccess(context)) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final currentUserName = await CurrentUserService.getName();
    final existing = widget.existing;

    // ── Apply the Handover section ────────────────────────────────────
    // With visits: the handover closes the latest visit. Without visits
    // (e.g. a normal, non-DJI service): it is stored on the record itself.
    final visits = List<ServiceVisit>.from(_visits);
    final handBy = _handoverBy.trim().isEmpty ? currentUserName : _handoverBy;
    if (_handoverType != null && visits.isNotEmpty) {
      final lv = visits.last;
      if (_handoverAt.isBefore(lv.inAt)) {
        setState(() => _saving = false);
        _showSnack('Handover time cannot be before the check-in time',
            isError: true);
        return;
      }
      visits[visits.length - 1] = lv.copyWith(
        outAt: _handoverAt,
        outBy: lv.outAt != null ? (lv.outBy ?? handBy) : handBy,
        handoverType: _handoverType,
      );
    } else if (_handoverType == null &&
        visits.isNotEmpty &&
        !visits.last.isOpen) {
      // handover cleared -> the drone is back at the shop
      final lv = visits.last;
      visits[visits.length - 1] =
          ServiceVisit(serviceType: lv.serviceType, inAt: lv.inAt, inBy: lv.inBy);
    }

    final last = visits.isEmpty ? null : visits.last;
    DateTime? outAt;
    String? outBy;
    String? hType;
    if (last != null) {
      outAt = last.outAt;
      outBy = last.outBy;
      hType = last.outAt != null ? last.handoverType : null;
    } else if (_handoverType != null) {
      outAt = _handoverAt;
      outBy = handBy;
      hType = _handoverType;
    }

    var status = existing?.status ?? 'Scheduled';
    DateTime? completedAt = existing?.completedAt;
    if (status != 'Cancelled') {
      if (outAt != null) {
        status = 'Completed';
        completedAt = outAt;
      } else if (last != null) {
        status = 'In Progress';
        completedAt = null;
      } else if (existing != null &&
          (existing.effectiveVisits.isNotEmpty || existing.checkedOutAt != null)) {
        status = 'Scheduled';
        completedAt = null;
      }
    }

    final total = double.tryParse(_totalCtrl.text.trim());
    final paid = double.tryParse(_paidCtrl.text.trim());
    final hasPaid = (paid ?? 0) > 0;

    final record = DroneServiceRecord(
      id: existing?.id ?? '',
      droneName: _droneNameCtrl.text.trim(),
      droneId: _linkedDroneId,
      serviceType: _effectiveServiceType,
      branch: _branch,
      status: status,
      priority: _priority,
      scheduledAt: _scheduledAt,
      completedAt: completedAt,
      technician: _technicianCtrl.text.trim(),
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
      cost: double.tryParse(_costCtrl.text.trim()),
      customerName: _customerNameCtrl.text.trim(),
      customerPhone: _customerPhoneCtrl.text.trim(),
      customerAddress: _customerAddressCtrl.text.trim().isEmpty
          ? null
          : _customerAddressCtrl.text.trim(),
      issueDescription: _issueCtrl.text.trim(),
      createdBy: (existing?.createdBy?.trim().isNotEmpty ?? false)
          ? existing!.createdBy
          : currentUserName,
      // latest-visit mirror
      checkedInAt: last?.inAt,
      checkedInBy: last?.inBy,
      checkedOutAt: outAt,
      checkedOutBy: outBy,
      handoverType: hType,
      visits: visits,
      serviceLocation: _locationType == kLocationShop
          ? kLocationShop
          : _locationCtrl.text.trim(),
      partsDescription:
      _partsCtrl.text.trim().isEmpty ? null : _partsCtrl.text.trim(),
      totalAmount: total,
      paidAmount: paid,
      paymentMode: hasPaid ? _paymentMode : null,
      paymentDate: hasPaid ? _paymentDate : null,
    );

    final result = _isEdit
        ? await _bookingService.updateService(existing!, record)
        : await _bookingService.addService(record);

    if (!mounted) return;
    setState(() => _saving = false);

    if (result.success) {
      _showSnack(_isEdit ? 'Service updated' : 'Service scheduled', color: kGreen);
      Navigator.pop(context, true);
    } else {
      _showSnack('Error: ${result.error}', isError: true);
    }
  }

  void _showSnack(String msg, {bool isError = false, Color? color}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        backgroundColor: isError ? kCoral : (color ?? kTeal),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kSurface,
      appBar: AppBar(
        backgroundColor: kNavy,
        foregroundColor: Colors.white,
        title: Text(_isEdit ? 'Edit Service' : 'Add Service',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
          children: [
            _sectionHeader('Added By & Date / Time', Icons.verified_user_outlined),
            const SizedBox(height: 12),
            _buildAutoCard(),
            const SizedBox(height: 24),
            _sectionHeader('Drone', Icons.airplanemode_active_rounded),
            const SizedBox(height: 12),
            _fleetLoading
                ? const LinearProgressIndicator(color: kTeal)
                : _buildDroneField(),
            const SizedBox(height: 14),
            _field(
              controller: _droneNameCtrl,
              label: 'Drone Name / Model Name',
              hint: 'Fills in when you select a drone',
              icon: Icons.badge_outlined,
              readOnly: _linkedDroneId != null,
              validator: (v) => v == null || v.trim().isEmpty ? 'Select a drone' : null,
            ),
            const SizedBox(height: 24),
            _sectionHeader('Customer Details', Icons.contact_phone_outlined),
            const SizedBox(height: 12),
            _field(
              controller: _customerNameCtrl,
              label: 'Customer Name',
              hint: 'e.g. Arun Kumar',
              icon: Icons.person_outline_rounded,
              validator: (v) => v == null || v.trim().isEmpty ? 'Customer name is required' : null,
            ),
            const SizedBox(height: 14),
            _field(
              controller: _customerPhoneCtrl,
              label: 'Phone Number',
              hint: '10-digit mobile number',
              icon: Icons.phone_outlined,
              keyboardType: TextInputType.phone,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
                LengthLimitingTextInputFormatter(15),
              ],
              validator: (v) {
                final d = (v ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                if (d.isEmpty) return 'Phone number is required';
                if (d.length < 10) return 'Enter a valid phone number';
                return null;
              },
            ),
            const SizedBox(height: 14),
            _field(
              controller: _customerAddressCtrl,
              label: 'Address',
              hint: 'Street, area, city',
              icon: Icons.location_on_outlined,
              maxLines: 2,
            ),
            const SizedBox(height: 14),
            _field(
              controller: _issueCtrl,
              label: 'Issue',
              hint: 'Describe the problem reported by the customer…',
              icon: Icons.report_problem_outlined,
              maxLines: 3,
              validator: (v) => v == null || v.trim().isEmpty ? 'Please describe the issue' : null,
            ),
            const SizedBox(height: 24),
            _sectionHeader('Service Details', Icons.build_circle_outlined),
            const SizedBox(height: 12),
            _buildServiceTypeDropdown(),
            if (_serviceType == 'Other') ...[
              const SizedBox(height: 14),
              _field(
                controller: _customServiceTypeCtrl,
                label: 'Enter Service Detail',
                hint: 'e.g. Landing Gear Repair',
                icon: Icons.edit_note_rounded,
                validator: (v) => _serviceType == 'Other' && (v == null || v.trim().isEmpty)
                    ? 'Please type the service detail'
                    : null,
              ),
            ],
            const SizedBox(height: 14),
            _buildLocationDropdown(),
            if (_locationType == kLocationOther) ...[
              const SizedBox(height: 14),
              _field(
                controller: _locationCtrl,
                label: 'Enter Service Location',
                hint: 'e.g. Customer farm, Tambaram',
                icon: Icons.place_outlined,
                validator: (v) => _locationType == kLocationOther && (v == null || v.trim().isEmpty)
                    ? 'Please type the service location'
                    : null,
              ),
            ],
            const SizedBox(height: 14),
            _buildBranchDropdown(),
            const SizedBox(height: 14),
            _field(
              controller: _partsCtrl,
              label: 'Parts Description (optional)',
              hint: 'e.g. 2 propellers, 1 battery pack, gimbal cable',
              icon: Icons.settings_suggest_outlined,
              maxLines: 3,
            ),
            const SizedBox(height: 24),
            _sectionHeader('DJI Drone Service In / Out', Icons.compare_arrows_rounded),
            const SizedBox(height: 12),
            _buildVisitsSection(),
            const SizedBox(height: 24),
            _sectionHeader('Handover (All Services)', Icons.assignment_turned_in_outlined),
            const SizedBox(height: 12),
            _buildHandoverSection(),
            const SizedBox(height: 24),
            _sectionHeader('Payment Details', Icons.payments_outlined),
            const SizedBox(height: 12),
            _buildPaymentSection(),
            const SizedBox(height: 24),
            _sectionHeader('Assignment', Icons.person_pin_outlined),
            const SizedBox(height: 12),
            _field(
              controller: _technicianCtrl,
              label: 'Technician / Assigned To',
              hint: 'e.g. Ramesh Kumar',
              icon: Icons.engineering_outlined,
              validator: (v) => v == null || v.trim().isEmpty ? 'Technician is required' : null,
            ),
            const SizedBox(height: 14),
            _field(
              controller: _costCtrl,
              label: 'Estimated Cost (optional)',
              hint: '0.00',
              icon: Icons.currency_rupee_rounded,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 14),
            _field(
              controller: _notesCtrl,
              label: 'Notes (optional)',
              hint: 'Any additional details…',
              icon: Icons.notes_rounded,
              maxLines: 3,
            ),
            const SizedBox(height: 30),
            _buildSubmitButton(),
          ],
        ),
      ),
    );
  }

  // ── Visits section ─────────────────────────────────────────────────────

  Widget _buildVisitsSection() {
    final String statusLabel;
    final Color statusColor;
    if (_visits.isEmpty) {
      statusLabel = 'Not Checked In';
      statusColor = Colors.grey.shade500;
    } else if (_hasOpenVisit) {
      statusLabel = 'At Shop (Visit ${_visits.length})';
      statusColor = kGreen;
    } else {
      statusLabel = kHandoverLabels[_visits.last.handoverType] ?? 'Handed Over';
      statusColor = kNavy;
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _pill(statusLabel, statusColor),
          const Spacer(),
          Text('${_visits.length} visit${_visits.length == 1 ? '' : 's'}',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
        ]),
        const SizedBox(height: 12),
        if (_visits.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
                'No visits yet. Tap "Drone IN — Check In" when the drone arrives. '
                    'You can add a new visit every time the same drone comes back.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
          ),
        for (var i = 0; i < _visits.length; i++) _visitTile(i),
        const SizedBox(height: 4),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _hasOpenVisit ? null : _checkIn,
            style: ElevatedButton.styleFrom(
              backgroundColor: kGreen,
              foregroundColor: Colors.white,
              disabledBackgroundColor: Colors.grey.shade300,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.login_rounded, size: 18),
            label: Text(_visits.isEmpty ? 'Drone IN — Check In' : 'Drone IN — New Visit',
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
          ),
        ),
      ]),
    );
  }

  Widget _visitTile(int i) {
    final v = _visits[i];
    final open = v.isOpen;
    final color = open
        ? kGreen
        : (v.handoverType == kHandoverReturned ? Colors.orange.shade700 : kNavy);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: kSurface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('Visit ${i + 1} · ${v.serviceType}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w800, color: kNavy)),
          ),
          _pill(open ? 'At Shop' : (kHandoverLabels[v.handoverType] ?? 'Handed Over'), color),
          IconButton(
            tooltip: 'Remove visit',
            visualDensity: VisualDensity.compact,
            onPressed: () => _removeVisit(i),
            icon: Icon(Icons.delete_outline_rounded, size: 18, color: Colors.grey.shade500),
          ),
        ]),
        _visitTimeRow(Icons.login_rounded, 'In', v.inAt, v.inBy, () => _editVisitTime(i, true)),
        if (!open)
          _visitTimeRow(Icons.logout_rounded, 'Out', v.outAt!, v.outBy, null),
        if ((v.parts ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 8),
            child: Text('Parts: ${v.parts}',
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600)),
          ),
      ]),
    );
  }

  Widget _visitTimeRow(IconData icon, String label, DateTime dt, String? by, VoidCallback? onEdit) {
    final text = '$label: ${DateFormat('dd/MM/yyyy  hh:mm a').format(dt)}'
        '${(by ?? '').isNotEmpty ? '  ·  $by' : ''}';
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        Icon(icon, size: 14, color: Colors.grey.shade500),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
        ),
        if (onEdit != null)
          InkWell(
            onTap: onEdit,
            borderRadius: BorderRadius.circular(6),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.edit_calendar_rounded, size: 13, color: kTeal),
                SizedBox(width: 4),
                Text('Edit',
                    style: TextStyle(fontSize: 12, color: kTeal, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _pill(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(text,
        style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12)),
  );

  // ── Handover section (common to every service) ─────────────────────────

  Widget _handoverTile(String type) {
    final selected = _handoverType == type;
    final color = type == kHandoverCompleted ? kGreen : Colors.orange.shade700;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _selectHandover(type),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.10) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: selected ? color : Colors.grey.shade300,
              width: selected ? 1.8 : 1),
        ),
        child: Row(children: [
          Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: selected ? color : Colors.grey.shade400,
              size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(kHandoverLabels[type]!,
                  style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: selected ? color : kNavy)),
              const SizedBox(height: 2),
              Text(kHandoverHints[type]!,
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _buildHandoverSection() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            _handoverType == null
                ? 'Not handed over yet. Pick an option when the drone / service is handed to the customer (tap again to clear).'
                : 'Handed over — ${kHandoverLabels[_handoverType]}',
            style: TextStyle(
                fontSize: 12,
                color: _handoverType == null ? Colors.grey.shade500 : kNavy,
                fontWeight: _handoverType == null ? FontWeight.w400 : FontWeight.w700)),
        const SizedBox(height: 12),
        _handoverTile(kHandoverCompleted),
        _handoverTile(kHandoverReturned),
        if (_handoverType != null) ...[
          const SizedBox(height: 2),
          _autoRow(Icons.person_outline_rounded, 'Handed over by', _handoverBy),
          const SizedBox(height: 12),
          ServiceWhenCard(
            label: 'Handover date & time',
            when: _handoverAt,
            manual: _handoverManual,
            onNow: () => setState(() {
              _handoverAt = DateTime.now();
              _handoverManual = false;
            }),
            onChange: _pickHandoverTime,
          ),
        ],
      ]),
    );
  }

  // ── Payment section ────────────────────────────────────────────────────

  Widget _buildPaymentSection() {
    final total = double.tryParse(_totalCtrl.text.trim()) ?? 0;
    final paid = double.tryParse(_paidCtrl.text.trim()) ?? 0;
    final balance = (total - paid) < 0 ? 0.0 : (total - paid);
    final String status;
    final Color statusColor;
    if (paid <= 0) {
      status = 'Unpaid';
      statusColor = kCoral;
    } else if (total > 0 && paid >= total) {
      status = 'Paid';
      statusColor = kGreen;
    } else {
      status = 'Partial';
      statusColor = Colors.orange.shade700;
    }
    final amountFormatters = <TextInputFormatter>[
      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
      LengthLimitingTextInputFormatter(10),
    ];

    return Column(children: [
      _field(
        controller: _totalCtrl,
        label: 'Total Amount',
        hint: '0.00',
        icon: Icons.currency_rupee_rounded,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: amountFormatters,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 14),
      _field(
        controller: _paidCtrl,
        label: 'Amount Paid',
        hint: '0.00',
        icon: Icons.payments_outlined,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: amountFormatters,
        onChanged: (_) => setState(() {}),
        validator: (v) {
          final p = double.tryParse((v ?? '').trim());
          final t = double.tryParse(_totalCtrl.text.trim());
          if (p != null && t != null && t > 0 && p > t) {
            return 'Paid cannot be more than the total';
          }
          return null;
        },
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Row(children: [
          const Icon(Icons.account_balance_wallet_outlined, size: 18, color: kTeal),
          const SizedBox(width: 10),
          Text('Balance', style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
          const Spacer(),
          Text('₹${balance.toStringAsFixed(2)}',
              style: const TextStyle(
                  color: kNavy, fontSize: 15, fontWeight: FontWeight.w800)),
          const SizedBox(width: 12),
          _pill(status, statusColor),
        ]),
      ),
      if (paid > 0) ...[
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          value: kPaymentModes.contains(_paymentMode) ? _paymentMode : kDefaultPaymentMode,
          isExpanded: true,
          style: const TextStyle(color: kNavy, fontSize: 15),
          icon: Icon(Icons.arrow_drop_down, color: Colors.grey.shade600),
          dropdownColor: Colors.white,
          decoration: _dropdownDecoration('Payment Mode', Icons.account_balance_outlined),
          items: kPaymentModes
              .map((m) => DropdownMenuItem(value: m, child: Text(m)))
              .toList(),
          onChanged: (v) => setState(() => _paymentMode = v ?? _paymentMode),
        ),
        const SizedBox(height: 14),
        ServiceWhenCard(
          label: 'Payment date & time',
          when: _paymentDate,
          manual: _paymentDateManual,
          onNow: () => setState(() {
            _paymentDate = DateTime.now();
            _paymentDateManual = false;
          }),
          onChange: () async {
            final picked = await pickServiceDateTime(context, _paymentDate);
            if (picked == null || !mounted) return;
            setState(() {
              _paymentDate = picked;
              _paymentDateManual = true;
            });
          },
        ),
      ],
    ]);
  }

  // ── Auto card ──────────────────────────────────────────────────────────

  Widget _buildAutoCard() {
    final createdAt = widget.existing?.createdAt;
    final shown = (_isEdit && createdAt != null) ? createdAt : _now;
    final timeLabel = _isEdit && createdAt != null ? 'Created at' : 'Time';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(children: [
        _autoRow(Icons.person_outline_rounded, 'Added by', _handledBy),
        const SizedBox(height: 12),
        Container(height: 1, color: Colors.grey.shade100),
        const SizedBox(height: 12),
        _autoRow(Icons.calendar_today_outlined, 'Date',
            DateFormat('EEE, dd MMM yyyy').format(shown)),
        const SizedBox(height: 12),
        _autoRow(Icons.access_time_rounded, timeLabel,
            DateFormat('hh:mm:ss a').format(shown)),
        const SizedBox(height: 12),
        Row(children: [
          Icon(Icons.lock_outline_rounded, size: 13, color: Colors.grey.shade400),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
                'Name and time are set automatically when you save. They cannot be edited.',
                style: TextStyle(color: Colors.grey.shade500, fontSize: 11.5)),
          ),
        ]),
      ]),
    );
  }

  Widget _autoRow(IconData icon, String label, String value) {
    return Row(children: [
      Icon(icon, size: 17, color: kTeal),
      const SizedBox(width: 10),
      Text(label, style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
      const Spacer(),
      Flexible(
        child: Text(value,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: kNavy, fontSize: 14, fontWeight: FontWeight.w700)),
      ),
    ]);
  }

  // ── Dropdowns ──────────────────────────────────────────────────────────

  Widget _buildDroneField() {
    if (_fleet.isEmpty) {
      return Text('No registered drones found — type the drone name / model below.',
          style: TextStyle(fontSize: 12, color: Colors.grey.shade500));
    }
    return DropdownButtonFormField<String>(
      value: _fleet.any((d) => d.id == _linkedDroneId) ? _linkedDroneId : null,
      isExpanded: true,
      style: const TextStyle(color: kNavy, fontSize: 15),
      icon: Icon(Icons.arrow_drop_down, color: Colors.grey.shade600),
      dropdownColor: Colors.white,
      decoration: _dropdownDecoration('Select Drone', Icons.flight_rounded),
      items: [
        for (final d in _fleet)
          DropdownMenuItem(
            value: d.id,
            child: Text(
              d.model.trim().isEmpty
                  ? '${d.name} (${d.serialNumber})'
                  : '${d.name} / ${d.model} (${d.serialNumber})',
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              softWrap: false,
            ),
          ),
      ],
      validator: (v) =>
      (v == null && !(_isEdit && _droneNameCtrl.text.trim().isNotEmpty))
          ? 'Please select a drone'
          : null,
      onChanged: (v) {
        setState(() {
          _linkedDroneId = v;
          if (v != null) {
            final d = _fleet.firstWhere((e) => e.id == v);
            _droneNameCtrl.text =
            d.model.trim().isEmpty ? d.name : '${d.name} / ${d.model}';
            if (d.branch != null && kBranchOptions.contains(d.branch)) _branch = d.branch!;
          }
        });
      },
    );
  }

  Widget _buildServiceTypeDropdown() {
    return DropdownButtonFormField<String>(
      value: _serviceType,
      style: const TextStyle(color: kNavy, fontSize: 15),
      icon: Icon(Icons.arrow_drop_down, color: Colors.grey.shade600),
      dropdownColor: Colors.white,
      decoration: _dropdownDecoration('Service Type', Icons.miscellaneous_services_rounded),
      items: kServiceTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
      onChanged: (v) => setState(() => _serviceType = v ?? _serviceType),
    );
  }

  Widget _buildLocationDropdown() {
    return DropdownButtonFormField<String>(
      value: _locationType,
      style: const TextStyle(color: kNavy, fontSize: 15),
      icon: Icon(Icons.arrow_drop_down, color: Colors.grey.shade600),
      dropdownColor: Colors.white,
      decoration: _dropdownDecoration('Service Location', Icons.place_outlined),
      items: kServiceLocationTypes
          .map((t) => DropdownMenuItem(value: t, child: Text(kServiceLocationLabels[t] ?? t)))
          .toList(),
      onChanged: (v) => setState(() => _locationType = v ?? _locationType),
    );
  }

  Widget _buildBranchDropdown() {
    return DropdownButtonFormField<String>(
      value: kBranchOptions.contains(_branch) ? _branch : kBranchOptions.first,
      style: const TextStyle(color: kNavy, fontSize: 15),
      icon: Icon(Icons.arrow_drop_down, color: Colors.grey.shade600),
      dropdownColor: Colors.white,
      decoration: _dropdownDecoration('Branch', Icons.apartment_outlined),
      items: kBranchOptions
          .map((b) => DropdownMenuItem(value: b, child: Text(kBranchLabels[b] ?? b)))
          .toList(),
      onChanged: (v) => setState(() => _branch = v ?? _branch),
    );
  }

  InputDecoration _dropdownDecoration(String label, IconData icon) => InputDecoration(
    labelText: label,
    labelStyle: TextStyle(color: Colors.grey.shade600, fontSize: 13),
    prefixIcon: Icon(icon, color: kTeal, size: 20),
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: Colors.grey.shade200)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: kTeal, width: 1.5)),
  );

  Widget _buildSubmitButton() {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: _saving ? [] : [BoxShadow(color: kTeal.withValues(alpha: 0.3), blurRadius: 18)],
      ),
      child: SizedBox(
        height: 56,
        child: ElevatedButton(
          onPressed: _saving ? null : _save,
          style: ElevatedButton.styleFrom(
            backgroundColor: kTeal,
            foregroundColor: Colors.white,
            disabledBackgroundColor: kTeal.withValues(alpha: 0.4),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            elevation: 0,
          ),
          child: _saving
              ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
              : Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.check_circle_outline, size: 20),
              const SizedBox(width: 10),
              Text(_isEdit ? 'Save Changes' : 'Schedule Service',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: 0.3)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(String title, IconData icon) {
    return Row(children: [
      Icon(icon, size: 16, color: kTeal),
      const SizedBox(width: 8),
      Text(title.toUpperCase(),
          style: TextStyle(
              color: Colors.grey.shade500,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2)),
    ]);
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    String? hint,
    required IconData icon,
    String? Function(String?)? validator,
    int maxLines = 1,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
    bool readOnly = false,
    ValueChanged<String>? onChanged,
  }) {
    return TextFormField(
      controller: controller,
      readOnly: readOnly,
      validator: validator,
      maxLines: maxLines,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      onChanged: onChanged,
      style: const TextStyle(color: kNavy, fontSize: 15),
      cursorColor: kTeal,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: TextStyle(color: Colors.grey.shade600, fontSize: 14),
        floatingLabelStyle: const TextStyle(color: kTeal, fontSize: 13),
        hintStyle: TextStyle(color: Colors.grey.shade400),
        prefixIcon: Icon(icon, color: kTeal, size: 20),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: Colors.grey.shade200, width: 1)),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: kTeal, width: 1.5)),
        errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: kCoral, width: 1.5)),
        focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: kCoral, width: 1.5)),
        errorStyle: const TextStyle(color: kCoral),
      ),
    );
  }
}