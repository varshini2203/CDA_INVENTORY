// lib/models/drone_service_record.dart
//
// Firestore-backed model for the "Drone Services" module.
//   drone_services/{serviceId}
//
// NEW: serviceLocation, partsDescription, payment fields, handoverType and
// `visits` (one entry per time the drone comes in for service). The old
// checkedInAt/By + checkedOutAt/By fields are kept and always mirror the
// LATEST visit, so existing screens/reports keep working.

import 'package:cloud_firestore/cloud_firestore.dart';

DateTime? _ts(dynamic v) => v is Timestamp ? v.toDate() : null;

/// One trip of the drone to the shop: what it came for, when it came in,
/// when it went out and how it was handed over.
class ServiceVisit {
  final String serviceType;
  final DateTime inAt;
  final String? inBy;
  final DateTime? outAt;
  final String? outBy;
  final String? handoverType; // 'Completed' | 'Returned'
  final String? parts;
  final String? note;

  const ServiceVisit({
    required this.serviceType,
    required this.inAt,
    this.inBy,
    this.outAt,
    this.outBy,
    this.handoverType,
    this.parts,
    this.note,
  });

  bool get isOpen => outAt == null;
  Duration? get duration => outAt?.difference(inAt);

  factory ServiceVisit.fromMap(Map<String, dynamic> j) => ServiceVisit(
    serviceType: j['service_type']?.toString() ?? 'Other',
    inAt: _ts(j['in_at']) ?? DateTime.now(),
    inBy: j['in_by']?.toString(),
    outAt: _ts(j['out_at']),
    outBy: j['out_by']?.toString(),
    handoverType: j['handover_type']?.toString(),
    parts: j['parts']?.toString(),
    note: j['note']?.toString(),
  );

  Map<String, dynamic> toMap() => {
    'service_type': serviceType,
    'in_at': Timestamp.fromDate(inAt),
    'in_by': inBy,
    'out_at': outAt != null ? Timestamp.fromDate(outAt!) : null,
    'out_by': outBy,
    'handover_type': handoverType,
    'parts': parts,
    'note': note,
  };

  ServiceVisit copyWith({
    String? serviceType,
    DateTime? inAt,
    String? inBy,
    DateTime? outAt,
    String? outBy,
    String? handoverType,
    String? parts,
    String? note,
  }) =>
      ServiceVisit(
        serviceType: serviceType ?? this.serviceType,
        inAt: inAt ?? this.inAt,
        inBy: inBy ?? this.inBy,
        outAt: outAt ?? this.outAt,
        outBy: outBy ?? this.outBy,
        handoverType: handoverType ?? this.handoverType,
        parts: parts ?? this.parts,
        note: note ?? this.note,
      );
}

class DroneServiceRecord {
  final String id;

  final String droneName;
  final String? droneId;
  final String serviceType;
  final String branch;
  final String status; // 'Scheduled' | 'In Progress' | 'Completed' | 'Cancelled'
  final String priority;
  final DateTime scheduledAt;
  final DateTime? completedAt;
  final String technician;
  final String? notes;
  final double? cost; // estimated cost
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? createdBy;

  // Customer
  final String? customerName;
  final String? customerPhone;
  final String? customerAddress;
  final String? issueDescription;

  // Latest-visit mirror (kept for existing screens)
  final DateTime? checkedInAt;
  final String? checkedInBy;
  final DateTime? checkedOutAt;
  final String? checkedOutBy;

  // NEW ── location, parts, handover, visits
  final String? serviceLocation; // 'At Shop' or manually typed text
  final String? partsDescription;
  final String? handoverType; // type of the latest handover
  final List<ServiceVisit> visits;

  // NEW ── payment
  final double? totalAmount;
  final double? paidAmount;
  final String? paymentMode;
  final DateTime? paymentDate;

  const DroneServiceRecord({
    required this.id,
    required this.droneName,
    this.droneId,
    required this.serviceType,
    required this.branch,
    required this.status,
    this.priority = 'Normal',
    required this.scheduledAt,
    this.completedAt,
    required this.technician,
    this.notes,
    this.cost,
    this.createdAt,
    this.updatedAt,
    this.createdBy,
    this.checkedInAt,
    this.checkedInBy,
    this.checkedOutAt,
    this.checkedOutBy,
    this.customerName,
    this.customerPhone,
    this.customerAddress,
    this.issueDescription,
    this.serviceLocation,
    this.partsDescription,
    this.handoverType,
    this.visits = const [],
    this.totalAmount,
    this.paidAmount,
    this.paymentMode,
    this.paymentDate,
  });

  // ── Firestore → Dart ───────────────────────────────────────────────────

  factory DroneServiceRecord.fromFirestore(
      DocumentSnapshot<Map<String, dynamic>> doc) {
    return DroneServiceRecord.fromMap(doc.id, doc.data() ?? {});
  }

  factory DroneServiceRecord.fromMap(String id, Map<String, dynamic> j) {
    final rawVisits = j['visits'];
    final visits = rawVisits is List
        ? rawVisits
        .whereType<Map>()
        .map((m) => ServiceVisit.fromMap(Map<String, dynamic>.from(m)))
        .toList()
        : <ServiceVisit>[];

    return DroneServiceRecord(
      id: id,
      droneName: j['drone_name']?.toString() ?? '',
      droneId: j['drone_id']?.toString(),
      serviceType: j['service_type']?.toString() ?? 'Other',
      branch: j['branch']?.toString() ?? '',
      status: j['status']?.toString() ?? 'Scheduled',
      priority: j['priority']?.toString() ?? 'Normal',
      scheduledAt: _ts(j['scheduled_at']) ?? DateTime.now(),
      completedAt: _ts(j['completed_at']),
      technician: j['technician']?.toString() ?? '',
      notes: j['notes']?.toString(),
      cost: (j['cost'] as num?)?.toDouble(),
      createdAt: _ts(j['created_at']),
      updatedAt: _ts(j['updated_at']),
      createdBy: j['created_by']?.toString(),
      checkedInAt: _ts(j['checked_in_at']),
      checkedInBy: j['checked_in_by']?.toString(),
      checkedOutAt: _ts(j['checked_out_at']),
      checkedOutBy: j['checked_out_by']?.toString(),
      customerName: j['customer_name']?.toString(),
      customerPhone: j['customer_phone']?.toString(),
      customerAddress: j['customer_address']?.toString(),
      issueDescription: j['issue_description']?.toString(),
      serviceLocation: j['service_location']?.toString(),
      partsDescription: j['parts_description']?.toString(),
      handoverType: j['handover_type']?.toString(),
      visits: visits,
      totalAmount: (j['total_amount'] as num?)?.toDouble(),
      paidAmount: (j['paid_amount'] as num?)?.toDouble(),
      paymentMode: j['payment_mode']?.toString(),
      paymentDate: _ts(j['payment_date']),
    );
  }

  // ── Dart → Firestore ────────────────────────────────────────────────────

  Map<String, dynamic> toFirestore() => {
    'drone_name': droneName,
    'drone_id': droneId,
    'service_type': serviceType,
    'branch': branch,
    'status': status,
    'priority': priority,
    'scheduled_at': Timestamp.fromDate(scheduledAt),
    'completed_at':
    completedAt != null ? Timestamp.fromDate(completedAt!) : null,
    'technician': technician,
    'notes': notes,
    'cost': cost,
    'updated_at': FieldValue.serverTimestamp(),
    'created_by': createdBy,
    'checked_in_at':
    checkedInAt != null ? Timestamp.fromDate(checkedInAt!) : null,
    'checked_in_by': checkedInBy,
    'checked_out_at':
    checkedOutAt != null ? Timestamp.fromDate(checkedOutAt!) : null,
    'checked_out_by': checkedOutBy,
    'customer_name': customerName,
    'customer_phone': customerPhone,
    'customer_address': customerAddress,
    'issue_description': issueDescription,
    'service_location': serviceLocation,
    'parts_description': partsDescription,
    'handover_type': handoverType,
    'visits': visits.map((v) => v.toMap()).toList(),
    'total_amount': totalAmount,
    'paid_amount': paidAmount,
    'payment_mode': paymentMode,
    'payment_date':
    paymentDate != null ? Timestamp.fromDate(paymentDate!) : null,
  };

  DroneServiceRecord copyWith({
    String? id,
    String? droneName,
    String? droneId,
    String? serviceType,
    String? branch,
    String? status,
    String? priority,
    DateTime? scheduledAt,
    DateTime? completedAt,
    String? technician,
    String? notes,
    double? cost,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? createdBy,
    DateTime? checkedInAt,
    String? checkedInBy,
    DateTime? checkedOutAt,
    String? checkedOutBy,
    String? customerName,
    String? customerPhone,
    String? customerAddress,
    String? issueDescription,
    String? serviceLocation,
    String? partsDescription,
    String? handoverType,
    List<ServiceVisit>? visits,
    double? totalAmount,
    double? paidAmount,
    String? paymentMode,
    DateTime? paymentDate,
    bool clearCheckedInAt = false,
    bool clearCheckedOutAt = false,
  }) =>
      DroneServiceRecord(
        id: id ?? this.id,
        droneName: droneName ?? this.droneName,
        droneId: droneId ?? this.droneId,
        serviceType: serviceType ?? this.serviceType,
        branch: branch ?? this.branch,
        status: status ?? this.status,
        priority: priority ?? this.priority,
        scheduledAt: scheduledAt ?? this.scheduledAt,
        completedAt: completedAt ?? this.completedAt,
        technician: technician ?? this.technician,
        notes: notes ?? this.notes,
        cost: cost ?? this.cost,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        createdBy: createdBy ?? this.createdBy,
        checkedInAt: clearCheckedInAt ? null : (checkedInAt ?? this.checkedInAt),
        checkedInBy: clearCheckedInAt ? null : (checkedInBy ?? this.checkedInBy),
        checkedOutAt:
        clearCheckedOutAt ? null : (checkedOutAt ?? this.checkedOutAt),
        checkedOutBy:
        clearCheckedOutAt ? null : (checkedOutBy ?? this.checkedOutBy),
        customerName: customerName ?? this.customerName,
        customerPhone: customerPhone ?? this.customerPhone,
        customerAddress: customerAddress ?? this.customerAddress,
        issueDescription: issueDescription ?? this.issueDescription,
        serviceLocation: serviceLocation ?? this.serviceLocation,
        partsDescription: partsDescription ?? this.partsDescription,
        handoverType: handoverType ?? this.handoverType,
        visits: visits ?? this.visits,
        totalAmount: totalAmount ?? this.totalAmount,
        paidAmount: paidAmount ?? this.paidAmount,
        paymentMode: paymentMode ?? this.paymentMode,
        paymentDate: paymentDate ?? this.paymentDate,
      );

  // ── Visits ───────────────────────────────────────────────────────────────

  /// `visits`, or — for records saved before visits existed — one visit
  /// built from the old checkedIn/checkedOut fields.
  List<ServiceVisit> get effectiveVisits {
    if (visits.isNotEmpty) return visits;
    if (checkedInAt == null) return const [];
    return [
      ServiceVisit(
        serviceType: serviceType,
        inAt: checkedInAt!,
        inBy: checkedInBy,
        outAt: checkedOutAt,
        outBy: checkedOutBy,
        handoverType:
        checkedOutAt != null ? (handoverType ?? 'Completed') : null,
      ),
    ];
  }

  // ── Payment ──────────────────────────────────────────────────────────────

  double get balance => ((totalAmount ?? 0) - (paidAmount ?? 0))
      .clamp(0, double.infinity)
      .toDouble();

  String get paymentStatus {
    final p = paidAmount ?? 0;
    final t = totalAmount ?? 0;
    if (p <= 0) return 'Unpaid';
    if (t > 0 && p >= t) return 'Paid';
    return 'Partial';
  }

  // ── Status helpers ───────────────────────────────────────────────────────

  bool get isOverdue =>
      status == 'Scheduled' && scheduledAt.isBefore(DateTime.now());

  /// A repeat visit (2nd, 3rd…) is not "overdue" against the first
  /// booking's scheduled date, so only the first visit can be overdue.
  bool get isPastSchedule =>
      scheduledAt.isBefore(DateTime.now()) &&
          (status == 'Scheduled' ||
              (status == 'In Progress' && effectiveVisits.length <= 1));

  Duration get overdueBy =>
      isPastSchedule ? DateTime.now().difference(scheduledAt) : Duration.zero;

  bool get isDroneCheckedIn => checkedInAt != null && checkedOutAt == null;
  // A handover does NOT need a check-in (it is common to every service).
  bool get isDroneCheckedOut => checkedOutAt != null;

  Duration? get turnaroundDuration =>
      (checkedInAt != null && checkedOutAt != null)
          ? checkedOutAt!.difference(checkedInAt!)
          : null;
}