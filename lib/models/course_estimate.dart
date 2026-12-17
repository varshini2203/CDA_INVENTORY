// lib/models/course_estimate.dart
//
// Course Estimate / Course Quotation for a student (Firestore: course_estimates).
// Fee maths:
//   discount  = courseFee × discount% / 100
//   taxable   = courseFee − discount
//   gst       = taxable × gst% / 100
//   total     = taxable + gst
//   balance   = total − advancePaid

import 'package:cloud_firestore/cloud_firestore.dart';

class CourseEstimate {
  final String? id;
  final String refNo;
  final DateTime date;
  final DateTime? validTill;
  final String status; // Open / Joined / Cancelled

  // Student
  final String studentName;
  final String phone;
  final String email;
  final String address;

  // Course
  final String courseName;
  final double duration;
  final String durationUnit; // Days / Weeks / Months / Hours
  final DateTime? batchStart;
  final String mode; // Offline / Online / Hybrid
  final String branch;

  // Fees
  final double courseFee;
  final double discountPercent;
  final double gstPercent;
  final double advancePaid;
  final String paymentPlan; // Full Payment / 2 Installments / 3 Installments

  final List<String> includes;
  final String notes;

  final String? createdBy;
  final DateTime? createdAt;

  const CourseEstimate({
    this.id,
    required this.refNo,
    required this.date,
    this.validTill,
    this.status = 'Open',
    required this.studentName,
    this.phone = '',
    this.email = '',
    this.address = '',
    required this.courseName,
    this.duration = 0,
    this.durationUnit = 'Days',
    this.batchStart,
    this.mode = 'Offline',
    this.branch = 'Branch 1',
    this.courseFee = 0,
    this.discountPercent = 0,
    this.gstPercent = 18,
    this.advancePaid = 0,
    this.paymentPlan = 'Full Payment',
    this.includes = const [],
    this.notes = '',
    this.createdBy,
    this.createdAt,
  });

  static const statuses = ['Open', 'Joined', 'Cancelled'];
  static const durationUnits = ['Days', 'Weeks', 'Months', 'Hours'];
  static const modes = ['Offline', 'Online', 'Hybrid'];
  static const paymentPlans = ['Full Payment', '2 Installments', '3 Installments'];
  static const gstRates = [0.0, 5.0, 12.0, 18.0, 28.0];

  /// Suggestions only — any course name can be typed.
  static const courseSuggestions = [
    'DGCA Small Category RPC (Remote Pilot Certificate)',
    'DGCA Medium Category RPC (Remote Pilot Certificate)',
    'Agriculture Drone Pilot Training',
    'FPV Drone Pilot Training',
    'Drone Assembly & Programming',
    'Aerial Photography & Videography',
    'Drone Survey & Mapping',
    'Drone Instructor Training',
  ];

  static const includeOptions = [
    'DGCA RPC Certificate',
    'Course Completion Certificate',
    'Study Material',
    'Simulator Training',
    'Practical Flying Sessions',
    'Exam Fee',
    'Drone Kit',
    'Accommodation',
    'Food',
  ];

  double get discountAmount => courseFee * discountPercent / 100;
  double get taxable => courseFee - discountAmount;
  double get gstAmount => taxable * gstPercent / 100;
  double get total => taxable + gstAmount;
  double get balance => (total - advancePaid) < 0 ? 0 : total - advancePaid;

  int get installmentCount =>
      paymentPlan.startsWith('3') ? 3 : paymentPlan.startsWith('2') ? 2 : 1;

  String get durationLabel {
    if (duration <= 0) return '-';
    final n = duration % 1 == 0 ? duration.toStringAsFixed(0) : duration.toString();
    var u = durationUnit;
    if (duration == 1 && u.endsWith('s')) u = u.substring(0, u.length - 1);
    return '$n $u';
  }

  static DateTime? _date(dynamic v) {
    if (v == null) return null;
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    return DateTime.tryParse(v.toString());
  }

  static double _d(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

  factory CourseEstimate.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? {};
    return CourseEstimate(
      id: doc.id,
      refNo: (d['ref_no'] ?? '').toString(),
      date: _date(d['date']) ?? DateTime.now(),
      validTill: _date(d['valid_till']),
      status: (d['status'] ?? 'Open').toString(),
      studentName: (d['student_name'] ?? '').toString(),
      phone: (d['phone'] ?? '').toString(),
      email: (d['email'] ?? '').toString(),
      address: (d['address'] ?? '').toString(),
      courseName: (d['course_name'] ?? '').toString(),
      duration: _d(d['duration']),
      durationUnit: (d['duration_unit'] ?? 'Days').toString(),
      batchStart: _date(d['batch_start']),
      mode: (d['mode'] ?? 'Offline').toString(),
      branch: (d['branch'] ?? 'Branch 1').toString(),
      courseFee: _d(d['course_fee']),
      discountPercent: _d(d['discount_percent']),
      gstPercent: _d(d['gst_percent']),
      advancePaid: _d(d['advance_paid']),
      paymentPlan: (d['payment_plan'] ?? 'Full Payment').toString(),
      includes: (d['includes'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      notes: (d['notes'] ?? '').toString(),
      createdBy: d['created_by']?.toString(),
      createdAt: _date(d['created_at']),
    );
  }

  Map<String, dynamic> toFirestore() => {
    'ref_no': refNo,
    'date': Timestamp.fromDate(date),
    'valid_till': validTill == null ? null : Timestamp.fromDate(validTill!),
    'status': status,
    'student_name': studentName,
    'student_name_lower': studentName.toLowerCase(),
    'phone': phone,
    'email': email,
    'address': address,
    'course_name': courseName,
    'duration': duration,
    'duration_unit': durationUnit,
    'batch_start': batchStart == null ? null : Timestamp.fromDate(batchStart!),
    'mode': mode,
    'branch': branch,
    'course_fee': courseFee,
    'discount_percent': discountPercent,
    'gst_percent': gstPercent,
    'advance_paid': advancePaid,
    'payment_plan': paymentPlan,
    'includes': includes,
    'notes': notes,
    'total': total,
    'balance': balance,
    if (createdBy != null) 'created_by': createdBy,
  };

  CourseEstimate copyWith({String? id, String? status}) => CourseEstimate(
    id: id ?? this.id,
    refNo: refNo,
    date: date,
    validTill: validTill,
    status: status ?? this.status,
    studentName: studentName,
    phone: phone,
    email: email,
    address: address,
    courseName: courseName,
    duration: duration,
    durationUnit: durationUnit,
    batchStart: batchStart,
    mode: mode,
    branch: branch,
    courseFee: courseFee,
    discountPercent: discountPercent,
    gstPercent: gstPercent,
    advancePaid: advancePaid,
    paymentPlan: paymentPlan,
    includes: includes,
    notes: notes,
    createdBy: createdBy,
    createdAt: createdAt,
  );
}