import '../network/strict_json.dart';

/// Only owner-authorized profile values. Never used as a contact/radio payload.
class PrivateProfile {
  const PrivateProfile(this.fields);
  final List<PrivateProfileField> fields;
  static const groups = [
    'identity',
    'business',
    'contact',
    'address',
    'bni',
    'personal',
    'media',
    'additional',
  ];
  factory PrivateProfile.fromJson(Map<String, dynamic> json) {
    exactFields(json, {'schema_version', 'fields'});
    final rows = json['fields'];
    if (json['schema_version'] != 1 || rows is! List || rows.length > 512) {
      throw const FormatException('invalid_private_profile');
    }
    final values = <PrivateProfileField>[];
    final seen = <String>{};
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('invalid_private_field');
      }
      exactFields(row, {'key', 'group', 'type', 'label_key', 'label', 'value'});
      final key = boundedText(row['key'], limit: 128);
      final group = row['group'];
      if (!seen.add(key) ||
          !groups.contains(group) ||
          !{
            'string',
            'text',
            'date',
            'number',
            'email',
            'url',
            'url_qr',
            'url_list',
          }.contains(row['type'])) {
        throw const FormatException('invalid_private_field');
      }
      final labelKey = row['label_key'];
      final label = row['label'];
      if ((labelKey == null) == (label == null) ||
          (labelKey != null &&
              (labelKey is! String ||
                  !RegExp(r'^crosschapp\.profile\.fields\.[a-z_]+$')
                      .hasMatch(labelKey)))) {
        throw const FormatException('invalid_private_label');
      }
      if (label != null) boundedText(label, limit: 256);
      final value = row['value'];
      if (value != null) boundedText(value, empty: true, limit: 65536);
      values.add(
        PrivateProfileField(
          key,
          group as String,
          row['type'] as String,
          labelKey as String?,
          label as String?,
          value as String?,
        ),
      );
    }
    return PrivateProfile(List.unmodifiable(values));
  }
  Map<String, dynamic> toJson() => {
    'schema_version': 1,
    'fields': fields.map((f) => f.toJson()).toList(),
  };
}

class PrivateProfileField {
  const PrivateProfileField(
    this.key,
    this.group,
    this.type,
    this.labelKey,
    this.label,
    this.value,
  );
  final String key, group, type;
  final String? labelKey, label, value;
  Map<String, dynamic> toJson() => {
    'key': key,
    'group': group,
    'type': type,
    'label_key': labelKey,
    'label': label,
    'value': value,
  };
}
