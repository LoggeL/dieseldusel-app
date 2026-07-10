import 'package:csv/csv.dart';

import '../utils/app_date.dart';

class FuelLogValidationIssue {
  final String field;
  final String message;

  const FuelLogValidationIssue(this.field, this.message);

  @override
  String toString() => '$field: $message';
}

class FuelLogValidationException implements Exception {
  final List<FuelLogValidationIssue> issues;

  const FuelLogValidationException(this.issues);

  @override
  String toString() => issues.map((issue) => issue.toString()).join('; ');
}

class FuelLog {
  final int? id;
  final String date;
  final int totalKm;
  final double tripKm;
  final double liters;
  final double costs;
  final double euroPerLiter;
  final double? consumptionBordcomputer; // vom Bordcomputer abgelesen
  final String note;
  final String? createdAt;

  FuelLog({
    this.id,
    required this.date,
    required this.totalKm,
    required this.tripKm,
    required this.liters,
    required this.costs,
    required this.euroPerLiter,
    this.consumptionBordcomputer,
    this.note = '',
    this.createdAt,
  });

  /// Creates a log and enforces the persistence/statistics invariants.
  factory FuelLog.validated({
    int? id,
    required String date,
    required int totalKm,
    required double tripKm,
    required double liters,
    required double costs,
    required double euroPerLiter,
    double? consumptionBordcomputer,
    String note = '',
    String? createdAt,
  }) {
    final log = FuelLog(
      id: id,
      date: date,
      totalKm: totalKm,
      tripKm: tripKm,
      liters: liters,
      costs: costs,
      euroPerLiter: euroPerLiter,
      consumptionBordcomputer: consumptionBordcomputer,
      note: note,
      createdAt: createdAt,
    );
    log.validateOrThrow();
    return log;
  }

  /// Live berechneter Verbrauch: Liter / Trip-km * 100
  double? get consumptionCalculated =>
      (liters > 0 && tripKm > 0) ? liters / tripKm * 100 : null;

  List<FuelLogValidationIssue> get validationIssues {
    final issues = <FuelLogValidationIssue>[];
    final parsedDate = tryParseAppDate(date);
    if (parsedDate == null || normalizeAppDate(date) != date.trim()) {
      issues.add(
        const FuelLogValidationIssue(
          'date',
          'muss ein gültiges Datum im Format YYYY-MM-DD sein',
        ),
      );
    }
    if (totalKm < 0) {
      issues.add(
        const FuelLogValidationIssue('totalKm', 'darf nicht negativ sein'),
      );
    }
    if (!tripKm.isFinite || tripKm <= 0) {
      issues.add(
        const FuelLogValidationIssue('tripKm', 'muss größer als 0 sein'),
      );
    }
    if (!liters.isFinite || liters <= 0) {
      issues.add(
        const FuelLogValidationIssue('liters', 'muss größer als 0 sein'),
      );
    }
    if (!costs.isFinite || costs <= 0) {
      issues.add(
        const FuelLogValidationIssue('costs', 'muss größer als 0 sein'),
      );
    }
    if (!euroPerLiter.isFinite || euroPerLiter <= 0) {
      issues.add(
        const FuelLogValidationIssue('euroPerLiter', 'muss größer als 0 sein'),
      );
    }
    final bordcomputer = consumptionBordcomputer;
    if (bordcomputer != null && (!bordcomputer.isFinite || bordcomputer <= 0)) {
      issues.add(
        const FuelLogValidationIssue(
          'consumptionBordcomputer',
          'muss größer als 0 sein',
        ),
      );
    }
    return List.unmodifiable(issues);
  }

  bool get isValid => validationIssues.isEmpty;

  /// The same invariant is used by aggregate statistics so legacy partial
  /// rows cannot skew numerators without contributing a valid distance.
  bool get isValidForStatistics => isValid;

  void validateOrThrow() {
    final issues = validationIssues;
    if (issues.isNotEmpty) throw FuelLogValidationException(issues);
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'date': date,
      'total_km': totalKm,
      'trip_km': tripKm,
      'liters': liters,
      'costs': costs,
      'euro_per_liter': euroPerLiter,
      'consumption_bordcomputer': consumptionBordcomputer,
      'note': note,
    };
  }

  /// Complete serialization used by backups. Database writes intentionally
  /// use [toMap] so SQLite retains its original `created_at` value.
  Map<String, dynamic> toBackupMap() {
    return {...toMap(), if (createdAt != null) 'created_at': createdAt};
  }

  /// Insert serialization preserves timestamps restored from a JSON backup.
  Map<String, dynamic> toInsertMap() {
    return {...toMap(), if (createdAt != null) 'created_at': createdAt};
  }

  factory FuelLog.fromMap(Map<String, dynamic> map) {
    return FuelLog(
      id: map['id'] as int?,
      date: map['date'] as String,
      totalKm: map['total_km'] as int,
      tripKm: (map['trip_km'] as num).toDouble(),
      liters: (map['liters'] as num).toDouble(),
      costs: (map['costs'] as num).toDouble(),
      euroPerLiter: (map['euro_per_liter'] as num).toDouble(),
      consumptionBordcomputer: map['consumption_bordcomputer'] != null
          ? (map['consumption_bordcomputer'] as num).toDouble()
          : null,
      note: (map['note'] as String?) ?? '',
      createdAt: map['created_at'] as String?,
    );
  }

  FuelLog copyWith({
    int? id,
    String? date,
    int? totalKm,
    double? tripKm,
    double? liters,
    double? costs,
    double? euroPerLiter,
    double? consumptionBordcomputer,
    bool clearConsumptionBordcomputer = false,
    String? note,
    String? createdAt,
  }) {
    return FuelLog(
      id: id ?? this.id,
      date: date ?? this.date,
      totalKm: totalKm ?? this.totalKm,
      tripKm: tripKm ?? this.tripKm,
      liters: liters ?? this.liters,
      costs: costs ?? this.costs,
      euroPerLiter: euroPerLiter ?? this.euroPerLiter,
      consumptionBordcomputer: clearConsumptionBordcomputer
          ? null
          : consumptionBordcomputer ?? this.consumptionBordcomputer,
      note: note ?? this.note,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  String toCsvRow() {
    return const ListToCsvConverter(
      fieldDelimiter: ';',
      convertNullTo: '',
    ).convert([
      [
        date,
        totalKm,
        tripKm,
        liters,
        costs,
        euroPerLiter,
        consumptionBordcomputer,
        note,
      ],
    ]);
  }

  static String csvHeader() {
    return 'Datum;Gesamt-km;Trip-km;Liter;Kosten;EUR/Liter;Verbrauch Bordcomputer;Notiz';
  }
}
