import 'package:flutter/material.dart';

import 'app_ui.dart';

/// Backwards-compatible metric card used throughout the statistics screens.
class StatCard extends StatelessWidget {
  const StatCard({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    this.accent,
    this.compact = false,
    this.footer,
  });

  final String title;
  final String value;
  final IconData icon;
  final Color? accent;
  final bool compact;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    return MetricCard(
      label: title,
      value: value,
      icon: icon,
      accent: accent,
      compact: compact,
      footer: footer,
    );
  }
}
