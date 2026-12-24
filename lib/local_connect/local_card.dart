import 'dart:convert';

import '../network/strict_json.dart';

/// The explicitly previewed subset of the signed-in person's profile.
/// No login token, account ID, location, photo or complete chapter roster.
class LocalCard {
  const LocalCard({
    required this.name,
    required this.chapter,
    this.company,
    this.phone,
    this.email,
    this.website,
  });
  final String name, chapter;
  final String? company, phone, email, website;
  static const maximumBytes = 4096;
  Map<String, dynamic> toJson() => {
    'schema_version': 1,
    'name': name,
    'chapter': chapter,
    'company': company,
    'phone': phone,
    'email': email,
    'website': website,
  };
  String encode() {
    final source = jsonEncode(toJson());
    LocalCard.decode(utf8.encode(source));
    return source;
  }

  factory LocalCard.decode(List<int> bytes) {
    if (bytes.length > maximumBytes) {
      throw const FormatException('card_too_large');
    }
    final json = strictJsonObject(utf8.decode(bytes));
    exactFields(json, {
      'schema_version',
      'name',
      'chapter',
      'company',
      'phone',
      'email',
      'website',
    });
    if (json['schema_version'] is! int || json['schema_version'] != 1) {
      throw const FormatException('card_version');
    }
    String? text(String field, int maximum, {bool required = false}) {
      final value = json[field];
      if (value == null && !required) return null;
      if (value is! String ||
          value.trim().isEmpty ||
          utf8.encode(value).length > maximum ||
          value.runes.any(
            (r) =>
                r < 32 ||
                r >= 127 && r <= 159 ||
                r >= 0x202A && r <= 0x202E ||
                r >= 0x2066 && r <= 0x2069,
          )) {
        throw const FormatException('invalid_card_field');
      }
      return value.trim();
    }

    final website = text('website', 2048);
    if (website != null) {
      final uri = Uri.tryParse(website);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasPort ||
          uri.hasFragment ||
          uri.host == 'localhost' ||
          uri.host.endsWith('.local') ||
          RegExp(r'^[0-9.]+$').hasMatch(uri.host) ||
          uri.host.contains(':') ||
          uri.queryParameters.keys.any(
            (key) => RegExp(
              r'^(token|access_token|session|api_key|key)$',
              caseSensitive: false,
            ).hasMatch(key),
          )) {
        throw const FormatException('invalid_card_url');
      }
    }
    return LocalCard(
      name: text('name', 512, required: true)!,
      chapter: text('chapter', 512, required: true)!,
      company: text('company', 512),
      phone: text('phone', 128),
      email: text('email', 254),
      website: website,
    );
  }
  LocalCard select({
    required bool company,
    required bool phone,
    required bool email,
    required bool website,
  }) => LocalCard(
    name: name,
    chapter: chapter,
    company: company ? this.company : null,
    phone: phone ? this.phone : null,
    email: email ? this.email : null,
    website: website ? this.website : null,
  );
  String get plainText =>
      [name, chapter, company, phone, email, website].nonNulls.join('\n');
}
