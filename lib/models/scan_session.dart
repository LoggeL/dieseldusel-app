import '../utils/app_date.dart';
import '../utils/app_number.dart';
import 'fuel_entry.dart';
import 'scan_photo.dart';

/// Sources remain in the picker until the user actually saves the entry.
/// Stored photos are read-only and never part of a write or removal request.
class ScanSession {
  ScanSession(this.entry);

  final FuelEntry entry;
  final _stored = <PhotoKind, ScanPhoto>{};
  final _pending = <PhotoKind, ScanPhoto>{};
  bool keepPhotos = true;

  bool get hasPending => _pending.isNotEmpty;
  bool isStored(PhotoKind kind) => _stored.containsKey(kind);
  ScanPhoto? operator [](PhotoKind kind) => _stored[kind] ?? _pending[kind];

  List<ScanPhoto> get photos => [
    for (final kind in PhotoKind.values) ?this[kind],
  ];

  List<ScanPhoto> get toSave =>
      keepPhotos ? List.unmodifiable(_pending.values) : const [];

  void loadStored(List<ScanPhoto> photos) {
    for (final photo in photos) {
      _stored[photo.kind] = photo;
      _pending.remove(photo.kind);
    }
  }

  void attach(ScanPhoto photo) {
    if (photo.kind == PhotoKind.legacy || isStored(photo.kind)) {
      throw StateError('Gespeicherte Fotos bleiben unverändert.');
    }
    _pending[photo.kind] = photo;
  }

  void detach(PhotoKind kind) => _pending.remove(kind);

  static const _dashboard = {
    EntryField.odometer: 'total_km',
    EntryField.trip: 'trip_km',
    EntryField.computer: 'consumption',
  };

  static const _receipt = {
    EntryField.liters: 'liters',
    EntryField.costs: 'total_cost',
    EntryField.price: 'price_per_liter',
  };

  /// A failed read must never discard the image or clear manual corrections.
  /// A late response for a different photo cannot affect the current form.
  void read(ScanPhoto photo, Map<String, dynamic> data) {
    if (_pending[photo.kind] != photo || entry.isEditing) return;
    final receipt = photo.kind == PhotoKind.receipt;
    final keys = receipt ? _receipt : _dashboard;
    final values = <EntryField, num>{};
    for (final field in keys.keys) {
      final raw = data[keys[field]];
      if (raw is! num && raw is! String) continue;
      final value = field == EntryField.odometer
          ? tryParseAppInt(raw)
          : tryParseAppDouble(raw);
      if (value != null && value > 0 && value <= field.limit) {
        values[field] = value;
      }
    }
    final rawDate = data['date'];
    final date = receipt && rawDate is String ? tryParseAppDate(rawDate) : null;
    if (values.isEmpty && date == null) {
      throw const FormatException('Keine lesbaren Werte erkannt.');
    }
    entry.applyScan(keys.keys, values, date: date);
  }
}
