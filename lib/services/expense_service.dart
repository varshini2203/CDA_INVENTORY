// lib/services/expense_service.dart
//
// Expenses (Firestore `expenses`) and expense categories
// (Firestore `expense_categories`, plus the Vyapar defaults).

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/models/expense.dart';

class ExpenseCategory {
  final String name;
  final String type; // Indirect Expense / Direct Expense
  const ExpenseCategory(this.name, this.type);
}

class ExpenseService {
  ExpenseService._();

  static final _col = FirebaseFirestore.instance.collection('expenses');
  static final _cats = FirebaseFirestore.instance.collection('expense_categories');

  static const types = ['Indirect Expense', 'Direct Expense'];

  /// Same starting list as Vyapar.
  static const defaults = [
    ExpenseCategory('Petrol', 'Indirect Expense'),
    ExpenseCategory('Rent', 'Indirect Expense'),
    ExpenseCategory('Salary', 'Indirect Expense'),
    ExpenseCategory('Tea', 'Indirect Expense'),
    ExpenseCategory('Transport', 'Indirect Expense'),
  ];

  static Future<List<Expense>> getAll() async {
    final snap = await _col.get();
    return snap.docs.map(Expense.fromFirestore).toList();
  }

  static Future<List<ExpenseCategory>> categories() async {
    final out = <String, ExpenseCategory>{for (final c in defaults) c.name.toLowerCase(): c};
    try {
      final snap = await _cats.get();
      for (final d in snap.docs) {
        final n = '${d.data()['name'] ?? ''}'.trim();
        if (n.isEmpty) continue;
        out[n.toLowerCase()] = ExpenseCategory(n, '${d.data()['type'] ?? 'Indirect Expense'}');
      }
    } catch (_) {}
    final list = out.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  static Future<void> addCategory(String name, String type) => _cats
      .doc(name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_'))
      .set({'name': name, 'type': type, 'created_at': FieldValue.serverTimestamp()});

  /// Next number 1, 2, 3 … (highest numeric Expense No + 1).
  static Future<String> nextNo() async {
    var max = 0;
    try {
      final snap = await _col.get();
      for (final d in snap.docs) {
        final n = int.tryParse('${d.data()['expense_no'] ?? ''}'.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
        if (n > max) max = n;
      }
    } catch (_) {}
    return '${max + 1}';
  }

  static Future<String> add(Expense e) async {
    final r = await _col.add({...e.toFirestore(), 'created_at': FieldValue.serverTimestamp()});
    return r.id;
  }

  static Future<void> update(String id, Expense e) =>
      _col.doc(id).update({...e.toFirestore(), 'updated_at': FieldValue.serverTimestamp()});

  static Future<void> delete(String id) => _col.doc(id).delete();
}