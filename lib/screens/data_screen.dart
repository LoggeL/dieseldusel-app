import 'package:flutter/material.dart';

import '../models/logbook.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';
import '../widgets/backup_panel.dart';

/// Everything that moves the logbook through files: ZIP, CSV, Excel, JSON.
class DataScreen extends StatefulWidget {
  const DataScreen({
    super.key,
    required this.book,
    required this.repository,
    required this.onChanged,
  });

  final Logbook book;
  final FuelLogRepository repository;

  /// Refreshes the shell after a write and returns the current snapshot.
  final Future<Logbook> Function() onChanged;

  @override
  State<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends State<DataScreen> {
  late Logbook _book = widget.book;
  bool _busy = false;

  Future<void> _changed() async {
    final book = await widget.onChanged();
    if (mounted) setState(() => _book = book);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Dateien')),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 690),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.page,
                AppSpacing.xs,
                AppSpacing.page,
                0,
              ),
              children: [
                BackupPanel(
                  book: _book,
                  repository: widget.repository,
                  onRefresh: _changed,
                  isActive: true,
                  onBusy: (busy) => setState(() => _busy = busy),
                ),
                const NavigationClearance(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
