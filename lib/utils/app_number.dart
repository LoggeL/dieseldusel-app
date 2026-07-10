/// Locale-tolerant number parsing for German and English input.
///
/// Accepted examples include `1234.56`, `1234,56`, `1,234.56`,
/// `1.234,56`, and grouped integers such as `155.923`. Invalid or
/// ambiguous grouping is rejected instead of being coerced to zero.
double? tryParseAppDouble(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    final value = raw.toDouble();
    return value.isFinite ? value : null;
  }

  return _parseNumberString(
    raw.toString(),
    preferGroupingForSingleSeparator: false,
  );
}

/// Parses an integer without truncating decimal values.
///
/// A mathematically integral decimal such as `155923.0` is accepted as
/// `155923`; `155923.5` is rejected. A single separator followed by exactly
/// three digits is treated as a grouping separator in integer contexts.
int? tryParseAppInt(Object? raw) {
  if (raw == null) return null;
  if (raw is int) return raw;
  if (raw is num) {
    final value = raw.toDouble();
    if (!value.isFinite || value.truncateToDouble() != value) return null;
    return value.toInt();
  }

  final value = _parseNumberString(
    raw.toString(),
    preferGroupingForSingleSeparator: true,
  );
  if (value == null || value.truncateToDouble() != value) return null;
  return value.toInt();
}

double parseAppDouble(Object? raw, {String fieldName = 'Wert'}) {
  final value = tryParseAppDouble(raw);
  if (value == null) {
    throw FormatException('$fieldName ist keine gültige Zahl.');
  }
  return value;
}

int parseAppInt(Object? raw, {String fieldName = 'Wert'}) {
  final value = tryParseAppInt(raw);
  if (value == null) {
    throw FormatException('$fieldName ist keine gültige Ganzzahl.');
  }
  return value;
}

double? _parseNumberString(
  String raw, {
  required bool preferGroupingForSingleSeparator,
}) {
  var value = raw.trim().replaceAll(RegExp(r"[\s\u00a0\u202f\u2009']"), '');
  if (value.isEmpty) return null;

  var sign = '';
  if (value.startsWith('+') || value.startsWith('-')) {
    sign = value[0];
    value = value.substring(1);
  }
  if (value.isEmpty || !RegExp(r'^\d+(?:[.,]\d+)*$').hasMatch(value)) {
    return null;
  }

  final commaCount = ','.allMatches(value).length;
  final dotCount = '.'.allMatches(value).length;
  String normalized;

  if (commaCount > 0 && dotCount > 0) {
    final decimalSeparator = value.lastIndexOf(',') > value.lastIndexOf('.')
        ? ','
        : '.';
    final groupingSeparator = decimalSeparator == ',' ? '.' : ',';
    final decimalIndex = value.lastIndexOf(decimalSeparator);
    final integerPart = value.substring(0, decimalIndex);
    final fractionPart = value.substring(decimalIndex + 1);
    if (fractionPart.isEmpty ||
        integerPart.contains(decimalSeparator) ||
        !_hasValidGrouping(integerPart, groupingSeparator)) {
      return null;
    }
    normalized =
        '${integerPart.replaceAll(groupingSeparator, '')}.$fractionPart';
  } else if (commaCount + dotCount == 0) {
    normalized = value;
  } else {
    final separator = commaCount > 0 ? ',' : '.';
    final count = commaCount + dotCount;
    if (count > 1) {
      if (!_hasValidGrouping(value, separator)) return null;
      normalized = value.replaceAll(separator, '');
    } else {
      final separatorIndex = value.indexOf(separator);
      final integerPart = value.substring(0, separatorIndex);
      final fractionPart = value.substring(separatorIndex + 1);
      if (fractionPart.isEmpty) return null;

      final useAsGrouping =
          preferGroupingForSingleSeparator &&
          fractionPart.length == 3 &&
          integerPart.length <= 3;
      normalized = useAsGrouping
          ? '$integerPart$fractionPart'
          : '$integerPart.$fractionPart';
    }
  }

  final parsed = double.tryParse('$sign$normalized');
  return parsed != null && parsed.isFinite ? parsed : null;
}

bool _hasValidGrouping(String value, String separator) {
  if (!value.contains(separator)) return true;
  final groups = value.split(separator);
  if (groups.isEmpty || groups.first.isEmpty || groups.first.length > 3) {
    return false;
  }
  return groups
      .skip(1)
      .every(
        (group) => group.length == 3 && RegExp(r'^\d{3}$').hasMatch(group),
      );
}
