import 'dart:convert';
import 'dart:typed_data';

import 'package:qr/qr.dart';

import 'member_profiles.dart';

/// A vCard of the released projection only. Never accepts the private profile,
/// account/session identifiers, device position or the complete roster.
String releasedContactVcard(MemberProfile member, {String? chapterName}) {
  String text(String? raw) {
    final value = (raw ?? '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (value.runes.any((r) => r < 32 && r != 10 && r != 9 || r == 127)) {
      throw const FormatException('invalid_contact_text');
    }
    return value
        .replaceAll('\\', '\\\\')
        .replaceAll('\n', r'\n')
        .replaceAll(';', r'\;')
        .replaceAll(',', r'\,');
  }

  final lines = <String>[
    'BEGIN:VCARD',
    'VERSION:3.0',
    'FN:${text(member.name)}',
  ];
  void add(String property, String? value) {
    if (value != null && value.trim().isNotEmpty) {
      lines.add('$property:${text(value)}');
    }
  }

  add('TEL;TYPE=WORK,VOICE', member.phone);
  add('EMAIL;TYPE=INTERNET,WORK', member.email);
  add('URL;TYPE=WORK', member.website);
  add('URL;TYPE=PROFILE', member.profileUrl);
  add('PHOTO;VALUE=uri', safeProfilePhotoAddress(member.photoUrl));
  add('CATEGORIES', member.category);
  add(
    'NOTE',
    [
      member.description,
      chapterName,
    ].nonNulls.where((v) => v.trim().isNotEmpty).join('\n\n'),
  );
  final logo = member.extra['company_logo_url'];
  if (logo is String) add('LOGO;VALUE=uri', safeProfilePhotoAddress(logo));
  final lat = member.extra['latitude'], lon = member.extra['longitude'];
  if (lat is num &&
      lon is num &&
      lat.isFinite &&
      lon.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lon >= -180 &&
      lon <= 180) {
    lines.add('GEO:$lat;$lon');
  }
  // Fold on Unicode boundaries, counting UTF-8 bytes, not UTF-16 code units.
  String fold(String line) {
    final out = StringBuffer();
    var length = 0;
    for (final rune in line.runes) {
      final char = String.fromCharCode(rune),
          bytes = utf8.encode(String.fromCharCode(rune)).length;
      if (length + bytes > 75) {
        out.write('\r\n ');
        length = 1;
      }
      out.write(char);
      length += bytes;
    }
    return out.toString();
  }

  final output = lines.map(fold).toList();
  final first = member.extra['first_name'], last = member.extra['last_name'];
  // Android's vCard importer reuses folded text for the last structured fields.
  // Keep N/ORG/ADR last and unfolded, as in the existing native contact exporter.
  output.add(
    'N:${text(last is String ? last : null)};${text(first is String
        ? first
        : last is String
        ? null
        : member.name)};;;',
  );
  if (member.company?.isNotEmpty == true) {
    output.add('ORG:${text(member.company)}');
  }
  if (member.address.isNotEmpty) {
    output.add(
      'ADR;TYPE=WORK:;;${text(member.street)};${text(member.city)};;${text(member.postalCode)};${text(member.country)}',
    );
  }
  output.add('END:VCARD');
  final result = '${output.join('\r\n')}\r\n';
  if (utf8.encode(result).length > 1024 * 1024) {
    throw const FormatException('contact_document_too_large');
  }
  return result;
}

/// Explicit UTF-8 ECI preserves accents in independent scanners. Capacity is
/// decided by the QR library; an overlong card is never shortened silently.
QrImage contactQrImage(String vcard) {
  if (utf8.encode(vcard).length > 2331) throw const ContactQrTooLarge();
  final payload = QrPayload()
    ..addECI(QrEciValue.utf8)
    ..addTypedData(Uint8List.fromList(utf8.encode(vcard)));
  try {
    return QrImage(QrCode(payload: payload));
  } on InputTooLongException {
    throw const ContactQrTooLarge();
  }
}

class ContactQrTooLarge implements Exception {
  const ContactQrTooLarge();
}
