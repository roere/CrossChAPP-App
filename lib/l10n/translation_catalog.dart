import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart' as intl;

import 'bundled_translations.dart';
import 'translation_contract.dart';
import 'language_flag.dart';

Locale translationLocale(String code) {
  final parts = code.split('-');
  return Locale.fromSubtags(
    languageCode: parts.first,
    scriptCode: parts.skip(1).where((p) => p.length == 4).firstOrNull,
    countryCode: parts
        .skip(1)
        .where((p) => p.length == 2 || p.length == 3)
        .firstOrNull,
  );
}

/// One complete, validated snapshot. UI callers cannot mix languages or revisions.
class TranslationCatalog {
  TranslationCatalog._(this.data, this.languages, this.fallback, this.flags);
  static const maxBytes = 2097152;
  static final bundled = TranslationCatalog.parse(bundledTranslations);
  final Map<String, dynamic> data;
  final Map<String, Map<String, String>> languages;
  final String fallback;
  final Map<String, LanguageFlag> flags;
  List<Locale> get locales => languages.keys.map(translationLocale).toList();
  String nativeName(String code) =>
      (data['languages'] as Map)[code]['native_name'] as String;
  bool supports(Locale locale) =>
      languages.containsKey(locale.toLanguageTag()) ||
      languages.containsKey(locale.languageCode);
  String resolve(Locale locale) => languages.containsKey(locale.toLanguageTag())
      ? locale.toLanguageTag()
      : languages.containsKey(locale.languageCode)
      ? locale.languageCode
      : fallback;
  static final _placeholder = RegExp(r'\{([a-z][a-zA-Z0-9_]*)\}');
  static Set<String> parameters(String text) =>
      _placeholder.allMatches(text).map((m) => m[1]!).toSet();
  factory TranslationCatalog.decode(String source) {
    if (utf8.encode(source).length > maxBytes) {
      throw const FormatException('translation_size');
    }
    return TranslationCatalog.parse(jsonDecode(source));
  }
  factory TranslationCatalog.parse(dynamic value) {
    if (value is! Map ||
        value['schema_version'] != 1 ||
        value['scope'] != 'crosschapp' ||
        value['languages'] is! Map) {
      throw const FormatException('translation_schema');
    }
    final data = Map<String, dynamic>.from(
      jsonDecode(jsonEncode(value)) as Map,
    );
    final raw = data['languages'] as Map;
    if (raw.isEmpty || raw.length > 64 || !raw.containsKey(data['fallback'])) {
      throw const FormatException('translation_languages');
    }
    final languages = <String, Map<String, String>>{};
    final flags = <String, LanguageFlag>{};
    for (final entry in raw.entries) {
      if (entry.key is! String ||
          !RegExp(r'^[a-z]{2,3}(?:-[A-Z][a-z]{3})?(?:-(?:[A-Z]{2}|[0-9]{3}))?$')
              .hasMatch(entry.key as String) ||
          entry.value is! Map) {
        throw const FormatException('translation_locale');
      }
      final language = entry.value as Map;
      for (final field in ['name', 'native_name']) {
        if (language[field] is! String ||
            (language[field] as String).isEmpty ||
            (language[field] as String).length > 100) {
          throw const FormatException('translation_name');
        }
      }
      if (language['messages'] is! Map) {
        throw const FormatException('translation_messages');
      }
      final messages = Map<String, String>.from(language['messages'] as Map);
      for (final entry in translationParameters.entries) {
        final text = messages[entry.key];
        if (text == null ||
            text.length > 131072 ||
            !setEquals(parameters(text), entry.value.toSet())) {
          throw const FormatException('translation_incomplete');
        }
      }
      languages[entry.key as String] = Map.unmodifiable(messages);
      flags[entry.key as String] = LanguageFlag.decode(
        messages['crosschapp.language.flag'] ??
            (throw const FormatException('language_flag_missing')),
      );
    }
    return TranslationCatalog._(
      Map.unmodifiable(data),
      Map.unmodifiable(languages),
      data['fallback'] as String,
      Map.unmodifiable(flags),
    );
  }
  String text(
    String locale,
    String key, [
    Map<String, Object> values = const {},
  ]) => languages[locale]![key]!.replaceAllMapped(
    _placeholder,
    (match) => values[match[1]]?.toString() ?? match[0]!,
  );
  String plural(String locale, String key, int count) {
    if (count == 1) return text(locale, '$key.eq_1');
    final category = intl.Intl.pluralLogic(
      count,
      locale: locale,
      zero: 'zero',
      one: 'one',
      two: 'two',
      few: 'few',
      many: 'many',
      other: 'other',
    );
    return text(locale, '$key.$category', {'count': count});
  }
}

String translationFormattingLocale(BuildContext context) {
  final locale = Localizations.localeOf(context).toString();
  return intl.DateFormat.localeExists(locale) ? locale : 'en';
}
