import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:excel/excel.dart' as xlsx;
import 'package:excel2003/excel2003.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../models/fuel_log.dart';
import '../utils/app_date.dart';
import '../utils/app_number.dart';

class ImportRowRejection {
  final int rowNumber;
  final List<Object?> values;
  final List<String> reasons;

  const ImportRowRejection({
    required this.rowNumber,
    required this.values,
    required this.reasons,
  });
}

class ImportParseResult {
  final List<FuelLog> logs;
  final int skippedRows;
  final List<ImportRowRejection> rejectedRows;

  const ImportParseResult({
    required this.logs,
    required this.skippedRows,
    this.rejectedRows = const [],
  });
}

class ImportService {
  const ImportService();

  Future<ImportParseResult> parseFile(File file) async {
    final extension = p.extension(file.path).toLowerCase();
    final bytes = await file.readAsBytes();

    switch (extension) {
      case '.csv':
      case '.txt':
        final String text;
        try {
          text = utf8.decode(bytes);
        } on FormatException {
          throw const FormatException(
            'Die Datei enthält ungültige Zeichen. Speichere sie als UTF-8.',
          );
        }
        return _parseDelimitedText(text);
      case '.xlsx':
        return _parseXlsx(bytes);
      case '.xls':
        return _parseXls(bytes);
      case '.json':
        return _parseJsonBackup(utf8.decode(bytes, allowMalformed: false));
      default:
        throw UnsupportedError(
          'Dateiformat $extension wird nicht unterstützt.',
        );
    }
  }

  ImportParseResult _parseDelimitedText(String content) {
    // Normalize the file's line separator. App exports use LF, so CR and
    // CRLF inside a quoted note must survive an export and re-import.
    final eol = RegExp(r'\r\n?|\n').firstMatch(content)?.group(0);
    final normalized = eol == null || eol == '\n'
        ? content
        : content.replaceAll(eol, '\n');
    if (normalized.trim().isEmpty) {
      return const ImportParseResult(logs: [], skippedRows: 0);
    }

    final delimiter = _detectDelimiter(normalized);
    try {
      final rows =
          CsvToListConverter(
                fieldDelimiter: delimiter,
                eol: '\n',
                shouldParseNumbers: false,
                allowInvalid: false,
                convertEmptyTo: '',
              )
              .convert(normalized)
              .map<List<Object?>>((row) => List<Object?>.from(row));
      return _parseRows(rows, delimiter: delimiter);
    } catch (error) {
      throw FormatException('CSV-Datei ist ungültig: $error');
    }
  }

  ImportParseResult _parseJsonBackup(String content) {
    final Object? decoded;
    try {
      decoded = jsonDecode(content);
    } on FormatException catch (error) {
      throw FormatException('JSON-Backup ist ungültig: $error');
    }

    final Object? rawEntries = switch (decoded) {
      Map() => decoded['entries'],
      List() => decoded,
      _ => null,
    };
    if (rawEntries is! List) {
      throw const FormatException('JSON-Backup enthält keine Eintragsliste.');
    }

    final columns = _ImportColumns.positionalFor(8);
    final logs = <FuelLog>[];
    final rejectedRows = <ImportRowRejection>[];

    for (var index = 0; index < rawEntries.length; index++) {
      final rawEntry = rawEntries[index];
      if (rawEntry is! Map) {
        rejectedRows.add(
          ImportRowRejection(
            rowNumber: index + 1,
            values: [rawEntry],
            reasons: const ['Eintrag ist kein JSON-Objekt.'],
          ),
        );
        continue;
      }

      Map<String, dynamic> entry;
      try {
        entry = Map<String, dynamic>.from(rawEntry);
      } on TypeError {
        rejectedRows.add(
          ImportRowRejection(
            rowNumber: index + 1,
            values: rawEntry.values.toList(),
            reasons: const ['Eintrag enthält ungültige Feldnamen.'],
          ),
        );
        continue;
      }

      final row = <Object?>[
        entry['date'],
        entry['total_km'],
        entry['trip_km'],
        entry['liters'],
        entry['costs'],
        entry['euro_per_liter'],
        entry['consumption_bordcomputer'],
        entry['note'],
      ];
      final parsed = _buildLogFromRow(row, columns);
      final createdAt = entry['created_at']?.toString().trim();
      final reasons = List<String>.of(parsed.reasons);
      if (createdAt != null &&
          createdAt.isNotEmpty &&
          DateTime.tryParse(createdAt) == null) {
        reasons.add('Erstellungszeitpunkt ist ungültig.');
      }

      if (parsed.log == null || reasons.isNotEmpty) {
        rejectedRows.add(
          ImportRowRejection(
            rowNumber: index + 1,
            values: row,
            reasons: reasons,
          ),
        );
      } else {
        logs.add(
          parsed.log!.copyWith(
            createdAt: createdAt == null || createdAt.isEmpty
                ? null
                : createdAt,
          ),
        );
      }
    }

    return ImportParseResult(
      logs: List.unmodifiable(logs),
      skippedRows: rejectedRows.length,
      rejectedRows: List.unmodifiable(rejectedRows),
    );
  }

  String _detectDelimiter(String content) {
    const candidates = [';', '\t', ','];
    // A free-text note may contain more commas than the entire header.
    for (final delimiter in candidates) {
      final header = FuelLog.csvHeader().replaceAll(';', delimiter);
      if (content.startsWith('$header\n')) {
        return delimiter;
      }
    }
    final counts = {for (final candidate in candidates) candidate: 0};
    var inQuotes = false;

    var logicalRows = 0;
    for (var index = 0; index < content.length; index++) {
      final character = content[index];
      if (character == '"') {
        if (inQuotes &&
            index + 1 < content.length &&
            content[index + 1] == '"') {
          index++;
        } else {
          inQuotes = !inQuotes;
        }
        continue;
      }
      if (!inQuotes && character == '\n') {
        logicalRows++;
        if (logicalRows >= 20) break;
        continue;
      }
      if (!inQuotes && counts.containsKey(character)) {
        counts[character] = counts[character]! + 1;
      }
    }

    return candidates.reduce(
      (best, candidate) =>
          counts[candidate]! > counts[best]! ? candidate : best,
    );
  }

  ImportParseResult _parseXlsx(Uint8List bytes) {
    final workbook = xlsx.Excel.decodeBytes(bytes);
    final rows = <List<Object?>>[];

    for (final tableName in workbook.tables.keys) {
      final sheet = workbook.tables[tableName];
      if (sheet == null) continue;
      for (final row in sheet.rows) {
        rows.add(
          row.map((cell) => _normalizeXlsxCellValue(cell?.value)).toList(),
        );
      }
    }

    return _parseRows(rows);
  }

  ImportParseResult _parseXls(Uint8List bytes) {
    final reader = XlsReader.fromBytes(bytes)..open();
    final rows = <List<Object?>>[];

    for (
      var sheetIndex = 0;
      sheetIndex < reader.sheetNames.length;
      sheetIndex++
    ) {
      final sheet = reader.sheet(sheetIndex);
      for (
        var rowIndex = sheet.firstRow;
        rowIndex < sheet.lastRow;
        rowIndex++
      ) {
        final row = <Object?>[];
        for (
          var colIndex = sheet.firstCol;
          colIndex < sheet.lastCol;
          colIndex++
        ) {
          row.add(sheet.cell(rowIndex, colIndex));
        }
        rows.add(row);
      }
    }

    return _parseRows(rows);
  }

  ImportParseResult _parseRows(
    Iterable<List<Object?>> rows, {
    String? delimiter,
  }) {
    final logs = <FuelLog>[];
    final rejectedRows = <ImportRowRejection>[];
    _ImportColumns? headerColumns;
    var headerLength = 0;
    var rowNumber = 0;

    for (final row in rows) {
      rowNumber++;
      if (_isEmptyRow(row) || _looksLikeTitleRow(row)) continue;

      if (_looksLikeHeaderRow(row)) {
        headerColumns = _ImportColumns.fromHeader(row);
        headerLength = row.length;
        continue;
      }

      final columns = headerColumns ?? _ImportColumns.positionalFor(row.length);
      // Early releases did not quote separators in the final note column.
      final hasSplitNote =
          delimiter != null &&
          headerColumns != null &&
          columns.note == headerLength - 1 &&
          row.length > headerLength;
      final parsed = _buildLogFromRow(
        hasSplitNote
            ? [
                ...row.take(headerLength - 1),
                row.skip(headerLength - 1).join(delimiter),
              ]
            : row,
        columns,
      );
      if (parsed.log != null) {
        logs.add(parsed.log!);
      } else {
        rejectedRows.add(
          ImportRowRejection(
            rowNumber: rowNumber,
            values: List<Object?>.unmodifiable(row),
            reasons: List<String>.unmodifiable(parsed.reasons),
          ),
        );
      }
    }

    return ImportParseResult(
      logs: List<FuelLog>.unmodifiable(logs),
      skippedRows: rejectedRows.length,
      rejectedRows: List<ImportRowRejection>.unmodifiable(rejectedRows),
    );
  }

  _ParsedImportRow _buildLogFromRow(List<Object?> row, _ImportColumns columns) {
    final reasons = <String>[];
    final date = _extractNormalizedDate(_cellAt(row, columns.date));
    if (date == null) reasons.add('Datum fehlt oder ist ungültig.');

    final totalKm = _requiredInt(
      _cellAt(row, columns.totalKm),
      'Gesamt-km',
      reasons,
    );
    final tripKm = _requiredDouble(
      _cellAt(row, columns.tripKm),
      'Trip-km',
      reasons,
    );
    final liters = _requiredDouble(
      _cellAt(row, columns.liters),
      'Liter',
      reasons,
    );
    final costs = _requiredDouble(
      _cellAt(row, columns.costs),
      'Kosten',
      reasons,
    );
    final euroPerLiter = _requiredDouble(
      _cellAt(row, columns.euroPerLiter),
      'EUR/Liter',
      reasons,
    );

    double? bordcomputer;
    final bordcomputerCell = _cellAt(row, columns.bordcomputer);
    if (_stringifyCell(bordcomputerCell).isNotEmpty) {
      bordcomputer = tryParseAppDouble(bordcomputerCell);
      if (bordcomputer == null) {
        reasons.add('Verbrauch Bordcomputer ist keine gültige Zahl.');
      }
    }

    if (reasons.isNotEmpty ||
        date == null ||
        totalKm == null ||
        tripKm == null ||
        liters == null ||
        costs == null ||
        euroPerLiter == null) {
      return _ParsedImportRow(reasons: reasons);
    }

    final log = FuelLog(
      date: date,
      totalKm: totalKm,
      tripKm: tripKm,
      liters: liters,
      costs: costs,
      euroPerLiter: euroPerLiter,
      consumptionBordcomputer: bordcomputer,
      note: _cellAt(row, columns.note)?.toString() ?? '',
    );
    final validationIssues = log.importIssues;
    if (validationIssues.isNotEmpty) {
      reasons.addAll(validationIssues.map((issue) => issue.toString()));
      return _ParsedImportRow(reasons: reasons);
    }

    return _ParsedImportRow(log: log);
  }

  int? _requiredInt(Object? value, String label, List<String> reasons) {
    final parsed = tryParseAppInt(value);
    if (parsed == null) reasons.add('$label ist keine gültige Ganzzahl.');
    return parsed;
  }

  double? _requiredDouble(Object? value, String label, List<String> reasons) {
    final parsed = tryParseAppDouble(value);
    if (parsed == null) reasons.add('$label ist keine gültige Zahl.');
    return parsed;
  }

  Object? _normalizeXlsxCellValue(Object? value) {
    return switch (value) {
      null => null,
      xlsx.TextCellValue() => value.value,
      xlsx.IntCellValue() => value.value,
      xlsx.DoubleCellValue() => value.value,
      xlsx.BoolCellValue() => value.value,
      xlsx.DateCellValue() => DateTime(value.year, value.month, value.day),
      xlsx.DateTimeCellValue() => DateTime(
        value.year,
        value.month,
        value.day,
        value.hour,
        value.minute,
        value.second,
        value.millisecond,
      ),
      xlsx.TimeCellValue() => '${value.hour}:${value.minute}:${value.second}',
      xlsx.FormulaCellValue() => value.formula,
      _ => value.toString(),
    };
  }

  bool _isEmptyRow(List<Object?> row) {
    return row.every((cell) => _stringifyCell(cell).isEmpty);
  }

  bool _looksLikeTitleRow(List<Object?> row) {
    final first = _stringifyCell(row.isNotEmpty ? row[0] : null).toLowerCase();
    return row.length == 1 && first.contains('fahrtenbuch');
  }

  bool _looksLikeHeaderRow(List<Object?> row) {
    final values = row.map(_normalizeHeader).toList();
    final dateIndex = values.indexWhere(
      (value) => value.contains('datum') || value == 'date',
    );
    // "Datum und km prüfen" can itself be the note of a valid record.
    return dateIndex >= 0 &&
        values.indexed.any(
          (cell) =>
              cell.$1 != dateIndex &&
              (cell.$2.contains('km') || cell.$2.contains('odometer')),
        );
  }

  String? _extractNormalizedDate(Object? value) {
    if (value is DateTime) return DateFormat('yyyy-MM-dd').format(value);
    final raw = _stringifyCell(value);
    final parsed = tryParseAppDate(raw);
    return parsed == null ? null : DateFormat('yyyy-MM-dd').format(parsed);
  }

  Object? _cellAt(List<Object?> row, int? index) {
    if (index == null || index < 0 || index >= row.length) return null;
    return row[index];
  }

  String _stringifyCell(Object? value) {
    return switch (value) {
      null => '',
      DateTime() => DateFormat('yyyy-MM-dd').format(value),
      _ => value.toString().trim(),
    };
  }
}

class _ParsedImportRow {
  final FuelLog? log;
  final List<String> reasons;

  const _ParsedImportRow({this.log, this.reasons = const []});
}

class _ImportColumns {
  final int? date;
  final int? totalKm;
  final int? tripKm;
  final int? liters;
  final int? costs;
  final int? euroPerLiter;
  final int? bordcomputer;
  final int? note;

  const _ImportColumns({
    required this.date,
    required this.totalKm,
    required this.tripKm,
    required this.liters,
    required this.costs,
    required this.euroPerLiter,
    required this.bordcomputer,
    required this.note,
  });

  factory _ImportColumns.positionalFor(int length) {
    if (length >= 9) {
      return const _ImportColumns(
        date: 0,
        totalKm: 1,
        tripKm: 2,
        liters: 3,
        costs: 4,
        euroPerLiter: 5,
        bordcomputer: 7,
        note: 8,
      );
    }
    return _ImportColumns(
      date: 0,
      totalKm: 1,
      tripKm: 2,
      liters: 3,
      costs: 4,
      euroPerLiter: 5,
      bordcomputer: length >= 7 ? 6 : null,
      note: length >= 8 ? 7 : null,
    );
  }

  factory _ImportColumns.fromHeader(List<Object?> row) {
    final headers = row.map(_normalizeHeader).toList();
    int? find(bool Function(String value) predicate) {
      final index = headers.indexWhere(predicate);
      return index < 0 ? null : index;
    }

    return _ImportColumns(
      date: find((value) => value.contains('datum') || value == 'date'),
      totalKm: find(
        (value) =>
            (value.contains('gesamt') && value.contains('km')) ||
            value.contains('odometer') ||
            value == 'total km',
      ),
      tripKm: find(
        (value) =>
            (value.contains('trip') && value.contains('km')) ||
            value.contains('tageskilometer'),
      ),
      liters: find(
        (value) =>
            value.contains('liter') &&
            !value.contains('eur') &&
            !value.contains('preis') &&
            !value.contains('price'),
      ),
      costs: find(
        (value) =>
            value.contains('kosten') ||
            value.contains('gesamtbetrag') ||
            value == 'total cost',
      ),
      euroPerLiter: find(
        (value) =>
            value.contains('eur/liter') ||
            value.contains('preis/liter') ||
            value.contains('price per liter'),
      ),
      // A generic legacy "Verbrauch" column was calculated consumption and
      // must not be reinterpreted as a Bordcomputer reading.
      bordcomputer: find(
        (value) => value.contains('bordcomputer') || value == 'bc',
      ),
      note: find((value) => value.contains('notiz') || value == 'note'),
    );
  }
}

String _normalizeHeader(Object? value) {
  return (value?.toString() ?? '')
      .trim()
      .toLowerCase()
      .replaceAll('ä', 'ae')
      .replaceAll('ö', 'oe')
      .replaceAll('ü', 'ue')
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
}
