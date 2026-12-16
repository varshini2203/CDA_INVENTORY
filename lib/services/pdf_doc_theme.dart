// lib/services/pdf_doc_theme.dart
//
// Themes + colours for the Vyapar-style invoice / delivery challan PDFs
// (Preview page → "Select Theme" and "Select Color").
//
//   GST Theme 1  — boxed, solid colour bars, white text   (Vyapar default)
//   GST Theme 2  — boxed, light tinted bars, coloured text
//   GST Theme 3  — classic, no outer box, coloured underlined headings
//   GST Theme 4  — modern, full-width coloured header band
//   Thermal 80mm — receipt roll (3 inch)
//   Thermal 58mm — receipt roll (2 inch)
//
// The chosen theme + colour is saved on this device ("Save & Close") and
// used by Open PDF / Print too.

import 'package:pdf/pdf.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PdfThemeKind { gstSolid, gstLight, classic, modern, thermal80, thermal58 }

class PdfThemeOption {
  final String id;
  final String name;
  final String group;
  final PdfThemeKind kind;
  const PdfThemeOption(this.id, this.name, this.group, this.kind);
}

class PdfDocTheme {
  final PdfThemeKind kind;
  final PdfColor accent;

  const PdfDocTheme({this.kind = PdfThemeKind.gstSolid, this.accent = defaultAccent});

  static const PdfColor defaultAccent = PdfColor.fromInt(0xFF1BA1E2);

  static const String groupGst = 'GST Themes';
  static const String groupClassic = 'Classic Themes';
  static const String groupThermal = 'Thermal Themes';

  static const List<PdfThemeOption> options = [
    PdfThemeOption('gst1', 'GST Theme 1', groupGst, PdfThemeKind.gstSolid),
    PdfThemeOption('gst2', 'GST Theme 2', groupGst, PdfThemeKind.gstLight),
    PdfThemeOption('gst3', 'GST Theme 3', groupClassic, PdfThemeKind.classic),
    PdfThemeOption('gst4', 'GST Theme 4', groupClassic, PdfThemeKind.modern),
    PdfThemeOption('thermal80', 'Thermal Theme 1 (3 inch)', groupThermal, PdfThemeKind.thermal80),
    PdfThemeOption('thermal58', 'Thermal Theme 2 (2 inch)', groupThermal, PdfThemeKind.thermal58),
  ];

  /// Vyapar-like colour palette (ARGB).
  static const List<int> palette = [
    0xFF1BA1E2, 0xFF2F6FE4, 0xFF0D47A1, 0xFF00897B, 0xFF2E7D32, 0xFF7CB342,
    0xFF6D4C41, 0xFF8D6E63, 0xFF546E7A, 0xFF37474F, 0xFF212121, 0xFF757575,
    0xFF6A1B9A, 0xFF8E24AA, 0xFFAD1457, 0xFFD81B60, 0xFFC62828, 0xFFE53935,
    0xFFEF6C00, 0xFFF9A825, 0xFFB08D57, 0xFF00ACC1, 0xFF5C6BC0, 0xFF26A69A,
  ];

  bool get isThermal => kind == PdfThemeKind.thermal80 || kind == PdfThemeKind.thermal58;
  bool get boxed => kind == PdfThemeKind.gstSolid || kind == PdfThemeKind.gstLight;

  /// Accent mixed with white (t = share of accent).
  PdfColor tint([double t = 0.14]) => PdfColor(
    1 - (1 - accent.red) * t,
    1 - (1 - accent.green) * t,
    1 - (1 - accent.blue) * t,
  );

  /// Bar / table-header fill (null = no fill).
  PdfColor? get barFill {
    switch (kind) {
      case PdfThemeKind.gstSolid:
      case PdfThemeKind.modern:
        return accent;
      case PdfThemeKind.gstLight:
        return tint();
      case PdfThemeKind.classic:
      case PdfThemeKind.thermal80:
      case PdfThemeKind.thermal58:
        return null;
    }
  }

  PdfColor get barText {
    switch (kind) {
      case PdfThemeKind.gstSolid:
      case PdfThemeKind.modern:
        return PdfColors.white;
      case PdfThemeKind.gstLight:
      case PdfThemeKind.classic:
        return accent;
      case PdfThemeKind.thermal80:
      case PdfThemeKind.thermal58:
        return PdfColors.black;
    }
  }

  PdfPageFormat get thermalFormat =>
      kind == PdfThemeKind.thermal58 ? PdfPageFormat.roll57 : PdfPageFormat.roll80;

  String get id => options.firstWhere((o) => o.kind == kind, orElse: () => options.first).id;
  int get colorValue => accent.toInt();

  PdfDocTheme copyWith({PdfThemeKind? kind, PdfColor? accent}) =>
      PdfDocTheme(kind: kind ?? this.kind, accent: accent ?? this.accent);

  // ── Saved default (this device) ────────────────────────────────────────
  static const _kTheme = 'pdf_theme_id';
  static const _kColor = 'pdf_theme_color';

  static Future<PdfDocTheme> loadSaved() async {
    try {
      final p = await SharedPreferences.getInstance();
      final id = p.getString(_kTheme);
      final color = p.getInt(_kColor);
      final opt = options.firstWhere((o) => o.id == id, orElse: () => options.first);
      return PdfDocTheme(kind: opt.kind, accent: color == null ? defaultAccent : PdfColor.fromInt(color));
    } catch (_) {
      return const PdfDocTheme();
    }
  }

  Future<void> save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kTheme, id);
      await p.setInt(_kColor, colorValue);
    } catch (_) {}
  }
}