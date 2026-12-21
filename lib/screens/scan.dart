import 'manual_entry.dart';

/// Both entry routes use the same draft. A photo can be added before, during
/// or after typing, even when automatic recognition is unavailable.
class ScanScreen extends ManualEntryScreen {
  const ScanScreen({
    super.key,
    super.picker,
    super.scanner,
    super.repository,
    super.onOpenSettings,
    super.book,
  }) : super(startWithPhotos: true);
}
