// lib/constants/payment_accounts.dart
//
// Which company + bank account goes with each Payment Mode.
//
//   Axis Bank, Axis Card Machine      -> Skylynk Unmanned Systems Pvt Ltd,
//                                        Axis Bank
//   Indian Bank, Indian Razor Pay     -> Skylynk (proprietor), Indian Bank
//   JP HDFC                           -> Skylynk (proprietor) as seller,
//                                        HDFC Bank (Jagannathan.p)
//   Cash                              -> Skylynk (proprietor) as seller,
//                                        NO bank details on the invoice
//
// Change an account here and it updates the New Sale screen and the
// invoice PDF.

class PaymentAccount {
  // Seller (shown in the invoice header)
  final String companyName;
  final String companyAddress;
  final String gstin;

  // Bank
  final String bankName;
  final String branch;
  final String accountName;
  final String accountNo;
  final String accountType;
  final String ifsc;

  const PaymentAccount({
    required this.companyName,
    required this.companyAddress,
    required this.gstin,
    required this.bankName,
    required this.branch,
    required this.accountName,
    required this.accountNo,
    required this.ifsc,
    this.accountType = '',
  });

  /// Text that goes into the invoice's "Bank Details" box.
  String get bankDetailsText {
    final lines = <String>[
      'Bank Name : $bankName${branch.isEmpty ? '' : ', $branch'}',
      'Account Name : $accountName',
      'Account No. : $accountNo',
      if (accountType.isNotEmpty) 'Account Type : $accountType',
      'IFSC Code : $ifsc',
    ];
    return lines.join('\n');
  }
}

/// Skylynk Unmanned Systems Private Limited — Axis Bank.
const PaymentAccount kAxisAccount = PaymentAccount(
  companyName: 'Skylynk Unmanned Systems Private Limited',
  companyAddress:
  'No. 63, 3rd Floor, West Karikalan Street, Adambakkam, Chennai - 600088',
  gstin: '33ABKCS7883F1ZW',
  bankName: 'Axis Bank Ltd',
  branch: 'Alandur, Chennai (TN)',
  accountName: 'Skylynk Unmanned Systems Private Limited',
  accountNo: '923020028233196',
  accountType: 'Current Account',
  ifsc: 'UTIB0001567',
);

/// Skylynk (proprietor) — Indian Bank.
const PaymentAccount kIndianBankAccount = PaymentAccount(
  companyName: 'Skylynk',
  companyAddress:
  '62/8, Third Floor, Karikalan Street, Adambakkam, Chennai - 600088',
  gstin: '33FISPK9632P1Z9',
  bankName: 'Indian Bank',
  branch: 'Nandhivaram',
  accountName: 'Skylynk',
  accountNo: '7192409057',
  ifsc: 'IDIB000N144',
);

/// HDFC Bank — Jagannathan.p. Seller details stay the proprietor's.
const PaymentAccount kHdfcAccount = PaymentAccount(
  companyName: 'Skylynk',
  companyAddress:
  '62/8, Third Floor, Karikalan Street, Adambakkam, Chennai - 600088',
  gstin: '33FISPK9632P1Z9',
  bankName: 'HDFC Bank Ltd',
  branch: 'Nandivaram',
  accountName: 'Jagannathan.p',
  accountNo: '50100611035490',
  ifsc: 'HDFC0008561',
);

/// Cash payments print no bank details on the invoice.
bool paymentModeShowsBank(String? mode) =>
    (mode ?? '').trim().toLowerCase() != 'cash';

/// Bank text for a payment mode ('' for Cash).
String bankTextForMode(String? mode) =>
    paymentModeShowsBank(mode) ? paymentAccountFor(mode).bankDetailsText : '';

/// Account for a payment mode. Unknown modes / Cash -> Indian Bank
/// (Cash uses it only for the seller details, never for bank details).
PaymentAccount paymentAccountFor(String? mode) {
  switch ((mode ?? '').trim()) {
    case 'Axis Bank':
    case 'Axis Card Machine':
      return kAxisAccount;
    case 'JP HDFC':
      return kHdfcAccount;
    case 'Indian Bank':
    case 'Indian Razor Pay':
    default:
      return kIndianBankAccount;
  }
}

/// true when [text] is one of the auto-filled bank texts (so it is safe to
/// replace it when the payment mode changes).
bool isAutoBankText(String text) {
  final t = text.trim();
  if (t.isEmpty) return true;
  return t == kAxisAccount.bankDetailsText ||
      t == kIndianBankAccount.bankDetailsText ||
      t == kHdfcAccount.bankDetailsText;
}