import 'dart:typed_data';

import '../l10n/app_strings.dart';
import '../members/member_profiles.dart';

/// Shared whitelist for single-contact and chapter-wide exports.
Map<String, Object?> releasedContactData(
  MemberProfile member,
  AppLocalizations strings, {
  Uint8List? photo,
}) => {
  'name': member.name,
  'company': member.company,
  'phone': member.phone,
  'email': member.email,
  'website': member.website,
  'profileUrl': member.profileUrl,
  'street': member.street,
  'postalCode': member.postalCode,
  'city': member.city,
  'country': member.country,
  'notes': [
    if (member.category != null)
      '${strings.memberCategory}: ${member.category}',
    if (member.description != null) member.description!,
  ].join('\n\n'),
  'photo': photo,
};
