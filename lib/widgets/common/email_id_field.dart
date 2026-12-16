// lib/widgets/common/email_id_field.dart
//
// "Email ID" box shown right under the party / customer name on the
// Add Sale, Add Purchase, Estimate, Proforma, Sale Order, Delivery Challan,
// Payment-In, Payment-Out and Purchase Order pages.
//
//   EmailIdField(controller: _emailController, decoration: _dec(hint: 'Email ID'))
//
// Before saving, call EmailIdField.problem(_emailController.text): it returns
// an error message when the email is typed wrong, or null when it is fine
// (an empty box is fine — email is optional).

import 'package:flutter/material.dart';

class EmailIdField extends StatelessWidget {
  final TextEditingController controller;
  final InputDecoration? decoration;
  final TextStyle? style;
  final ValueChanged<String>? onChanged;

  const EmailIdField({
    super.key,
    required this.controller,
    this.decoration,
    this.style,
    this.onChanged,
  });

  static final RegExp _re = RegExp(r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$');

  /// true when [v] is empty or a valid email.
  static bool isValid(String? v) {
    final t = (v ?? '').trim();
    return t.isEmpty || _re.hasMatch(t);
  }

  /// Error text for a wrong email, null when OK (empty counts as OK).
  static String? problem(String? v) =>
      isValid(v) ? null : 'Enter a valid Email ID (example: name@gmail.com)';

  /// Trimmed email, or null when empty.
  static String? value(TextEditingController c) {
    final t = c.text.trim();
    return t.isEmpty ? null : t;
  }

  @override
  Widget build(BuildContext context) {
    final base = decoration ??
        InputDecoration(
          hintText: 'Email ID',
          isDense: true,
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
        );
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.emailAddress,
      autocorrect: false,
      enableSuggestions: false,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (v) => problem(v),
      onChanged: onChanged,
      style: style ?? const TextStyle(color: Color(0xFF111827), fontSize: 13),
      decoration: base.copyWith(
        prefixIcon: const Icon(Icons.mail_outline_rounded, size: 18, color: Color(0xFF6B7280)),
        prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 36),
      ),
    );
  }
}