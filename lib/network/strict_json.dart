import 'dart:convert';

/// Reject duplicate keys (including escaped aliases) before decoding can erase
/// them. The scanner also bounds nesting independently of the payload byte cap.
Map<String, dynamic> strictJsonObject(String source) {
  final scan = _JsonKeys(source);
  scan.value(0);
  scan.space();
  if (scan.offset != source.length) {
    throw const FormatException('trailing_json');
  }
  final result = jsonDecode(source);
  if (result is! Map<String, dynamic>) {
    throw const FormatException('json_object_required');
  }
  return result;
}

class _JsonKeys {
  _JsonKeys(this.source);
  final String source;
  int offset = 0;
  void space() {
    while (offset < source.length &&
        const [32, 9, 10, 13].contains(source.codeUnitAt(offset))) {
      offset++;
    }
  }

  bool take(String token) {
    space();
    if (offset < source.length && source[offset] == token) {
      offset++;
      return true;
    }
    return false;
  }

  void need(String token) {
    if (!take(token)) throw const FormatException('invalid_json');
  }

  String string() {
    space();
    final start = offset;
    if (!take('"')) throw const FormatException('invalid_json_string');
    while (offset < source.length) {
      final c = source[offset++];
      if (c == '"') {
        return jsonDecode(source.substring(start, offset)) as String;
      }
      if (c == r'\') offset++;
    }
    throw const FormatException('unterminated_json_string');
  }

  void value(int depth) {
    if (depth > 32) throw const FormatException('json_nesting_limit');
    space();
    if (offset >= source.length) {
      throw const FormatException('missing_json_value');
    }
    if (source[offset] == '"') {
      string();
      return;
    }
    if (take('{')) {
      final keys = <String>{};
      if (take('}')) return;
      do {
        if (!keys.add(string())) {
          throw const FormatException('duplicate_json_key');
        }
        need(':');
        value(depth + 1);
      } while (take(','));
      need('}');
      return;
    }
    if (take('[')) {
      if (take(']')) return;
      do {
        value(depth + 1);
      } while (take(','));
      need(']');
      return;
    }
    final start = offset;
    while (offset < source.length &&
        !const [
          ' ',
          '\t',
          '\r',
          '\n',
          ',',
          '}',
          ']',
        ].contains(source[offset])) {
      offset++;
    }
    if (offset == start) throw const FormatException('invalid_json_value');
    final scalar = jsonDecode(source.substring(start, offset));
    if (scalar is num && !scalar.isFinite) {
      throw const FormatException('nonfinite_json_number');
    }
  }
}

void exactFields(Map<String, dynamic> json, Set<String> fields) {
  if (json.length != fields.length || !json.keys.every(fields.contains)) {
    throw const FormatException('unexpected_json_fields');
  }
}

String boundedText(Object? value, {int limit = 1024, bool empty = false}) {
  if (value is! String ||
      value.length > limit ||
      (!empty && value.trim().isEmpty) ||
      RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(value)) {
    throw const FormatException('invalid_text');
  }
  return value;
}

String opaqueId(Object? value) {
  if (value is! String || !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(value)) {
    throw const FormatException('invalid_opaque_id');
  }
  return value;
}

DateTime strictUtc(Object? value, {bool output = true}) {
  if (value is! String ||
      !RegExp(
        output
            ? r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$'
            : r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z$',
      ).hasMatch(value)) {
    throw const FormatException('invalid_utc_time');
  }
  final parsed = DateTime.parse(value);
  final canonical =
      '${parsed.toIso8601String().substring(0, 19)}.${parsed.millisecond.toString().padLeft(3, '0')}${parsed.microsecond.toString().padLeft(3, '0')}Z';
  final parts = value.substring(0, value.length - 1).split('.');
  final normalized =
      '${parts.first}.${(parts.length == 1 ? '' : parts.last).padRight(6, '0')}Z';
  if (canonical != normalized) {
    throw const FormatException('invalid_utc_calendar');
  }
  return parsed;
}

String wireUtc(DateTime time) =>
    '${time.toUtc().toIso8601String().substring(0, 19)}.${time.millisecond.toString().padLeft(3, '0')}${time.microsecond.toString().padLeft(3, '0')}Z';
