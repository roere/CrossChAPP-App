import 'package:phone_numbers_parser/phone_numbers_parser.dart';

/// A single released mailbox. URI encoding is done by the native mail action.
String? contactEmailAddress(String? value) {
  if (value == null || RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    return null;
  }
  final email = value.trim();
  return email.length <= 254 &&
          RegExp(r'^[^@\s<>,;:]+@[^@\s<>,;:]+$').hasMatch(email)
      ? email
      : null;
}

/// Offline number classification, isolated so its FLOSS provider is replaceable.
/// National numbers need the profile's country, never the viewer's locale.
String? contactMobileNumber(String? value, {String? countryCode}) {
  if (value == null ||
      value.length > 128 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    return null;
  }
  var number = value.trim();
  if (!RegExp(r'^\+?[0-9() .\-]+$').hasMatch(number)) return null;
  if (number.startsWith('00')) number = '+${number.substring(2)}';
  final international = number.startsWith('+');
  final country = IsoCode.values
      .where((code) => code.name == countryCode?.trim().toUpperCase())
      .firstOrNull;
  if (!international && country == null) return null;
  try {
    final parsed = PhoneNumber.parse(
      number,
      destinationCountry: international ? null : country,
    );
    if (!parsed.isValid(type: PhoneNumberType.mobile)) return null;
    final result = parsed.international;
    return RegExp(r'^\+[1-9][0-9]{5,14}$').hasMatch(result) ? result : null;
  } on Exception {
    return null;
  }
}
