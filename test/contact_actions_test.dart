import 'package:bni_app/nearby/contact_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'International mobile numbers become exact E.164 destinations offline',
    () {
      expect(contactMobileNumber('+49 1512 3456789'), '+4915123456789');
      expect(contactMobileNumber('0049 1512 3456789'), '+4915123456789');
      expect(contactMobileNumber('+33 6 12 34 56 78'), '+33612345678');
      expect(contactMobileNumber('+44 7400 123456'), '+447400123456');
      expect(contactMobileNumber('+1 202 555 0119'), '+12025550119');
      expect(contactMobileNumber('+49 (0)1512 3456789'), '+4915123456789');
    },
  );
  test(
    'National numbers use the profile country; viewer locale is irrelevant',
    () {
      expect(
        contactMobileNumber('01512 3456789', countryCode: 'de'),
        '+4915123456789',
      );
      expect(
        contactMobileNumber('06 12 34 56 78', countryCode: 'FR'),
        '+33612345678',
      );
      expect(contactMobileNumber('01512 3456789'), isNull);
      expect(
        contactMobileNumber('01512 3456789', countryCode: 'UNKNOWN'),
        isNull,
      );
      expect(
        contactMobileNumber('+33 612345678', countryCode: 'DE'),
        '+33612345678',
      );
    },
  );
  test(
    'Landlines, invalid, ambiguous and non-number targets get no chat icons',
    () {
      for (final phone in [
        null,
        '',
        '+49 221 1234567',
        '+33 1 23 45 67 89',
        '112',
        '+49 123',
        '+4915123456789/+4915123456790',
        'tel:+4915123456789',
        '+4915123456789?text=hi',
        '+4915123456789\nbcc=other',
        '+4915123456789#p',
        '+49 1512 3456789 ext 1',
        '+4915123456789;123',
        '+'.padRight(200, '1'),
      ]) {
        expect(contactMobileNumber(phone), isNull, reason: '$phone');
      }
    },
  );
  test(
    'Mail action accepts one released mailbox and rejects malformed fields',
    () {
      expect(
        contactEmailAddress(' user+contact@example.org '),
        'user+contact@example.org',
      );
      for (final email in [
        null,
        '',
        'not-email',
        'one@example.org, two@example.org',
        'one,two@example.org',
        'one;two@example.org',
        'mailto:one@example.org',
        'Name <one@example.org>',
        'one@example.org\r\nBcc: other@example.org',
        'one@@example.org',
      ]) {
        expect(contactEmailAddress(email), isNull, reason: '$email');
      }
    },
  );
}
