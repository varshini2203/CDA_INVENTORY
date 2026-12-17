// lib/services/loan_service.dart
//
// Loan accounts (Vyapar "Loan Accounts"):
//   loan_accounts/{id}                 name, lender_bank, account_number, description,
//                                      opening_balance, balance_as_of, received_in,
//                                      interest_rate, term_months, processing_fee, fee_paid_from
//   loan_accounts/{id}/transactions    date, type, principal, interest, paid_from, note
//
// Types: Opening Loan · Loan Received · EMI Paid · Charges on Loan · Processing Fee
//   Opening Loan / Loan Received / Charges → loan balance goes UP by principal
//   EMI Paid                              → loan balance goes DOWN by principal
//                                           (interest is shown, not added to the balance)
//   Processing Fee                        → shown only, balance unchanged

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/services/current_user_service.dart';

class LoanAccount {
  final String? id;
  final String name;
  final String lenderBank;
  final String accountNumber;
  final String description;
  final double openingBalance;
  final DateTime balanceAsOf;
  final String receivedIn;
  final double interestRate; // % per annum
  final int termMonths;
  final double processingFee;
  final String feePaidFrom;

  const LoanAccount({
    this.id,
    required this.name,
    this.lenderBank = '',
    this.accountNumber = '',
    this.description = '',
    required this.openingBalance,
    required this.balanceAsOf,
    this.receivedIn = 'Cash',
    this.interestRate = 0,
    this.termMonths = 0,
    this.processingFee = 0,
    this.feePaidFrom = 'Cash',
  });

  static double _d(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

  factory LoanAccount.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final m = doc.data() ?? {};
    return LoanAccount(
      id: doc.id,
      name: '${m['name'] ?? ''}',
      lenderBank: '${m['lender_bank'] ?? ''}',
      accountNumber: '${m['account_number'] ?? ''}',
      description: '${m['description'] ?? ''}',
      openingBalance: _d(m['opening_balance']),
      balanceAsOf: (m['balance_as_of'] as Timestamp?)?.toDate() ?? DateTime.now(),
      receivedIn: '${m['received_in'] ?? 'Cash'}',
      interestRate: _d(m['interest_rate']),
      termMonths: (m['term_months'] as num?)?.toInt() ?? 0,
      processingFee: _d(m['processing_fee']),
      feePaidFrom: '${m['fee_paid_from'] ?? 'Cash'}',
    );
  }

  Map<String, dynamic> toMap() => {
    'name': name,
    'lender_bank': lenderBank,
    'account_number': accountNumber,
    'description': description,
    'opening_balance': openingBalance,
    'balance_as_of': Timestamp.fromDate(balanceAsOf),
    'received_in': receivedIn,
    'interest_rate': interestRate,
    'term_months': termMonths,
    'processing_fee': processingFee,
    'fee_paid_from': feePaidFrom,
  };
}

class LoanTxn {
  final String? id;
  final DateTime date;
  final String type;
  final double principal;
  final double interest;
  final String paidFrom;
  final String note;
  final bool auto; // created with the account (opening / processing fee)

  const LoanTxn({
    this.id,
    required this.date,
    required this.type,
    this.principal = 0,
    this.interest = 0,
    this.paidFrom = 'Cash',
    this.note = '',
    this.auto = false,
  });

  static const opening = 'Opening Loan';
  static const received = 'Loan Received';
  static const emi = 'EMI Paid';
  static const charges = 'Charges on Loan';
  static const fee = 'Processing Fee';
  static const manualTypes = [emi, received, charges];

  double get amount => principal + interest;

  /// Change in the loan balance.
  double get effect {
    switch (type) {
      case emi:
        return -principal;
      case fee:
        return 0;
      default:
        return principal;
    }
  }

  factory LoanTxn.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final m = doc.data() ?? {};
    double d(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
    return LoanTxn(
      id: doc.id,
      date: (m['date'] as Timestamp?)?.toDate() ?? DateTime.now(),
      type: '${m['type'] ?? received}',
      principal: d(m['principal']),
      interest: d(m['interest']),
      paidFrom: '${m['paid_from'] ?? 'Cash'}',
      note: '${m['note'] ?? ''}',
      auto: m['auto'] == true,
    );
  }

  Map<String, dynamic> toMap() => {
    'date': Timestamp.fromDate(DateTime(date.year, date.month, date.day)),
    'type': type,
    'principal': principal,
    'interest': interest,
    'paid_from': paidFrom,
    'note': note,
    'auto': auto,
  };
}

class LoanService {
  LoanService._();

  static final _col = FirebaseFirestore.instance.collection('loan_accounts');
  static CollectionReference<Map<String, dynamic>> _tx(String id) => _col.doc(id).collection('transactions');

  static const paymentModes = ['Cash', 'Bank', 'UPI', 'Cheque'];

  static Future<List<LoanAccount>> accounts() async {
    final s = await _col.get();
    return s.docs.map(LoanAccount.fromDoc).toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  static Future<List<LoanTxn>> transactions(String accountId) async {
    final s = await _tx(accountId).get();
    final list = s.docs.map(LoanTxn.fromDoc).toList();
    int rank(LoanTxn t) => t.type == LoanTxn.opening ? 0 : (t.type == LoanTxn.fee ? 1 : 2);
    list.sort((a, b) {
      final c = a.date.compareTo(b.date);
      return c != 0 ? c : rank(a).compareTo(rank(b));
    });
    return list;
  }

  /// New account + its "Opening Loan" (and "Processing Fee") rows.
  static Future<String> addAccount(LoanAccount a) async {
    final ref = await _col.add({...a.toMap(), 'created_by': CurrentUserService.nameSync, 'created_at': FieldValue.serverTimestamp()});
    await _writeAutoRows(ref.id, a);
    return ref.id;
  }

  /// Saves the account and re-creates its opening / fee rows.
  static Future<void> updateAccount(LoanAccount a) async {
    await _col.doc(a.id).update({...a.toMap(), 'updated_at': FieldValue.serverTimestamp()});
    final old = await _tx(a.id!).where('auto', isEqualTo: true).get();
    for (final d in old.docs) {
      await d.reference.delete();
    }
    await _writeAutoRows(a.id!, a);
  }

  static Future<void> _writeAutoRows(String id, LoanAccount a) async {
    await _tx(id).add(LoanTxn(
      date: a.balanceAsOf,
      type: LoanTxn.opening,
      principal: a.openingBalance,
      paidFrom: a.receivedIn,
      auto: true,
    ).toMap());
    if (a.processingFee > 0) {
      await _tx(id).add(LoanTxn(
        date: a.balanceAsOf,
        type: LoanTxn.fee,
        interest: a.processingFee, // shown in Amount, no balance change
        paidFrom: a.feePaidFrom,
        auto: true,
      ).toMap());
    }
  }

  static Future<void> deleteAccount(String id) async {
    final s = await _tx(id).get();
    for (final d in s.docs) {
      await d.reference.delete();
    }
    await _col.doc(id).delete();
  }

  static Future<void> addTxn(String accountId, LoanTxn t) =>
      _tx(accountId).add({...t.toMap(), 'created_by': CurrentUserService.nameSync, 'created_at': FieldValue.serverTimestamp()});

  static Future<void> updateTxn(String accountId, LoanTxn t) => _tx(accountId).doc(t.id).update(t.toMap());

  static Future<void> deleteTxn(String accountId, String id) => _tx(accountId).doc(id).delete();
}