// lib/services/course_estimate_service.dart
//
// Firestore CRUD for Course Estimates (collection: course_estimates).

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/models/course_estimate.dart';

class CourseEstimateService {
  CourseEstimateService._();

  static final CollectionReference<Map<String, dynamic>> _col =
  FirebaseFirestore.instance.collection('course_estimates');

  static Future<List<CourseEstimate>> getAll() async {
    final snap = await _col.get();
    final list = snap.docs.map(CourseEstimate.fromFirestore).toList()
      ..sort((a, b) {
        final c = b.date.compareTo(a.date);
        return c != 0 ? c : b.refNo.compareTo(a.refNo);
      });
    return list;
  }

  /// Next number like CE-001, CE-002 … (highest existing + 1).
  static Future<String> nextRefNo() async {
    var max = 0;
    try {
      final snap = await _col.get();
      for (final d in snap.docs) {
        final m = RegExp(r'(\d+)\s*$').firstMatch((d.data()['ref_no'] ?? '').toString());
        final n = m == null ? 0 : int.parse(m.group(1)!);
        if (n > max) max = n;
      }
    } catch (_) {}
    return 'CE-${(max + 1).toString().padLeft(3, '0')}';
  }

  static Future<bool> refNoExists(String refNo, {String? exceptId}) async {
    final snap = await _col.where('ref_no', isEqualTo: refNo.trim()).get();
    return snap.docs.any((d) => d.id != exceptId);
  }

  static Future<String> add(CourseEstimate e) async {
    final ref = await _col.add({...e.toFirestore(), 'created_at': FieldValue.serverTimestamp()});
    return ref.id;
  }

  static Future<void> update(String id, CourseEstimate e) =>
      _col.doc(id).update({...e.toFirestore(), 'updated_at': FieldValue.serverTimestamp()});

  static Future<void> setStatus(String id, String status) =>
      _col.doc(id).update({'status': status, 'updated_at': FieldValue.serverTimestamp()});

  static Future<void> delete(String id) => _col.doc(id).delete();

  /// Course names already used (for the Course Name suggestions).
  static Future<List<String>> usedCourseNames() async {
    try {
      final snap = await _col.get();
      final set = <String>{};
      for (final d in snap.docs) {
        final n = (d.data()['course_name'] ?? '').toString().trim();
        if (n.isNotEmpty) set.add(n);
      }
      return set.toList()..sort();
    } catch (_) {
      return const [];
    }
  }
}