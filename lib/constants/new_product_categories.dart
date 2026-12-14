// lib/constants/new_product_categories.dart

import 'package:flutter/material.dart';

/// Icon / colour / clean-up helpers for New Products categories.
///
/// Categories themselves are now dynamic (Firestore collection
/// `new_product_categories`, managed from the Category page). This file
/// only gives each category a nice icon + colour for the chips, and
/// cleans raw values coming from forms / bulk import.
class NewProductCategories {
  NewProductCategories._();

  static const String all = 'All';

  /// Shown for products whose category matches no saved category.
  static const String none = 'Items not in any Category';

  // Keys are lower-case.
  static const Map<String, IconData> _icons = {
    'all': Icons.apps_rounded,
    '3d print': Icons.print_rounded,
    'accessories': Icons.cases_rounded,
    'action camera': Icons.videocam,
    'aio': Icons.developer_board,
    'allenkey': Icons.hardware,
    'antenna': Icons.settings_input_antenna,
    'bags': Icons.backpack,
    'battery': Icons.battery_charging_full,
    'bldc motors': Icons.settings,
    'camera': Icons.photo_camera,
    'charger': Icons.power,
    'dji accessories': Icons.build_circle,
    'dji drone': Icons.flight,
    'drone': Icons.flight_takeoff,
    'esc': Icons.memory,
    'filter': Icons.filter_alt,
    'fpv accessories': Icons.extension,
    'fpv camera': Icons.camera,
    'fpv monitor': Icons.monitor,
    'frame': Icons.architecture,
    'gimbal': Icons.threesixty,
    'goggles': Icons.visibility,
    'gps': Icons.gps_fixed,
    'led': Icons.lightbulb,
    'li ion battery cell': Icons.battery_std,
    'li po battery': Icons.battery_full,
    'li-hv battery': Icons.battery_charging_full,
    'lithum batt': Icons.battery_5_bar,
    'nd filters': Icons.filter_b_and_w,
    'props': Icons.toys,
    'r&d': Icons.science,
    'receiver': Icons.wifi_tethering,
    'remote controller': Icons.sports_esports,
    'rtf': Icons.flight,
    'screws': Icons.construction,
    'smoke stopper': Icons.local_fire_department,
    'stack': Icons.layers,
    'tapes': Icons.straighten,
    'tools': Icons.handyman,
    'vtx': Icons.cell_tower,
  };

  static const List<Color> _palette = [
    Color(0xFF1565C0),
    Color(0xFF6A1B9A),
    Color(0xFFC62828),
    Color(0xFF558B2F),
    Color(0xFF4E342E),
    Color(0xFFE65100),
    Color(0xFF37474F),
    Color(0xFF4527A0),
    Color(0xFF00838F),
    Color(0xFF2E7D32),
    Color(0xFF00695C),
    Color(0xFF283593),
    Color(0xFFAD1457),
    Color(0xFF6D4C41),
  ];

  /// Cleans a stored / imported category value. Keeps the user's text
  /// (trimmed, single spaces). Empty or the old default 'General' -> ''
  /// which means "not in any category".
  static String normalize(String? raw) {
    final v = (raw ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (v.isEmpty) return '';
    if (v.toLowerCase() == 'general') return '';
    return v;
  }

  static Color colorOf(String cat) {
    final k = cat.trim().toLowerCase();
    if (k == 'all') return const Color(0xFF1565C0);
    if (k.isEmpty || cat == none) return const Color(0xFF757575);
    var h = 0;
    for (final c in k.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return _palette[h % _palette.length];
  }

  static IconData iconOf(String cat) =>
      _icons[cat.trim().toLowerCase()] ?? Icons.category;
}
