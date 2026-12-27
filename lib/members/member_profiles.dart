import 'dart:typed_data';

// Only the explicitly released public projection is represented here.
class MemberProfile {
  const MemberProfile({
    required this.id,
    required this.name,
    this.company,
    this.category,
    this.description,
    this.phone,
    this.email,
    this.website,
    this.profileUrl,
    this.photoUrl,
    this.photoBytes,
    this.availabilityStatus,
    this.street,
    this.postalCode,
    this.city,
    this.country,
    this.updatedAt,
    this.extra = const {},
  });

  final String id;
  final String name;
  final String? company;
  final String? category;
  final String? description;
  final String? phone;
  final String? email;
  final String? website;
  final String? profileUrl;
  final String? photoUrl;
  final Uint8List? photoBytes;

  /// Optional authenticated app metadata, separate from the stable roster wire.
  final String? availabilityStatus;
  final String? street;
  final String? postalCode;
  final String? city;
  final String? country;
  final String? updatedAt;
  final Map<String, dynamic> extra;

  Map<String, dynamic> toJson() => {
    'id': id,
    'updated_at': updatedAt,
    'full_name': name,
    'first_name': extra['first_name'],
    'last_name': extra['last_name'],
    'company': company,
    'category': category,
    'business_description': description,
    'phone': phone,
    if (email != null) 'email': email,
    'website_url': website,
    'profile_url': profileUrl,
    'photo_url': photoUrl,
    'company_logo_url': extra['company_logo_url'],
    'street': street,
    'postal_code': postalCode,
    'city': city,
    'country_code': country,
    'latitude': extra['latitude'],
    'longitude': extra['longitude'],
  };

  String get address => [
    street,
    [postalCode, city].nonNulls.join(' '),
    country,
  ].nonNulls.where((part) => part.isNotEmpty).join('\n');

  bool matches(String query) => [
    name,
    company,
    category,
    email,
    city,
    postalCode,
  ].nonNulls.join(' ').toLowerCase().contains(query.trim().toLowerCase());

  factory MemberProfile.fromJson(Map<String, dynamic> json) => MemberProfile(
    id: _requiredText(json['id']),
    name: _requiredText(json['full_name']),
    company: _text(json['company']),
    category: _text(json['category']),
    description: _text(json['business_description']),
    phone: _text(json['phone']),
    email: _text(json['email']),
    website: _webAddress(json['website_url']),
    profileUrl: _webAddress(json['profile_url']),
    photoUrl: safeProfilePhotoAddress(json['photo_url']),
    availabilityStatus: json['availability_status'] as String?,
    street: _text(json['street']),
    postalCode: _text(json['postal_code']),
    city: _text(json['city']),
    country: _text(json['country_code']),
    updatedAt: _text(json['updated_at']),
    extra: Map.unmodifiable({
      for (final key in [
        'first_name',
        'last_name',
        'company_logo_url',
        'latitude',
        'longitude',
      ])
        key: json[key],
    }),
  );
}

class MemberSnapshot {
  const MemberSnapshot({
    required this.chapterName,
    required this.checkedAt,
    required this.sourceState,
    required this.complete,
    required this.members,
    this.accountId,
    this.chapterId,
    this.cursor,
    this.generatedAt,
  });

  final String chapterName;
  final DateTime? checkedAt;
  final String sourceState;
  final bool complete;
  final List<MemberProfile> members;
  final String? accountId;
  final String? chapterId;
  final String? cursor;
  final String? generatedAt;

  factory MemberSnapshot.fromJson(
    Map<String, dynamic> json, {
    required String chapterId,
  }) {
    final chapter = json['chapter'];
    final rows = json['members'];
    final state = json['source_state'];
    final checked = json['membership_checked_at'];
    if (json['ok'] != true ||
        json['schema_version'] != 1 ||
        chapter is! Map<String, dynamic> ||
        chapter['id'] != chapterId ||
        rows is! List ||
        json['count'] is! int ||
        json['count'] != rows.length ||
        json['membership_complete'] is! bool ||
        !{'ready', 'stale', 'partial'}.contains(state) ||
        (state == 'ready' && json['membership_complete'] != true) ||
        (checked != null &&
            (checked is! String ||
                !checked.endsWith('Z') ||
                DateTime.tryParse(checked) == null))) {
      throw const FormatException('invalid_member_snapshot');
    }
    final members = rows
        .map((row) {
          if (row is! Map<String, dynamic>) {
            throw const FormatException('invalid_member');
          }
          return MemberProfile.fromJson(row);
        })
        .toList(growable: false);
    if (members.map((m) => m.id).toSet().length != members.length ||
        (members.isEmpty && json['membership_complete'] != true)) {
      throw const FormatException('inconsistent_membership');
    }
    return MemberSnapshot(
      chapterName: _requiredText(chapter['name']),
      checkedAt: checked == null ? null : DateTime.parse(checked as String),
      sourceState: state as String,
      complete: json['membership_complete'] as bool,
      members: List.unmodifiable(members),
    );
  }
}

String? _text(Object? value) {
  if (value == null) return null;
  if (value is! String || value.length > 32768) {
    throw const FormatException('invalid_profile_text');
  }
  final text = value.trim();
  return text.isEmpty ? null : text;
}

String _requiredText(Object? value) =>
    _text(value) ?? (throw const FormatException('missing_profile_text'));

String? _webAddress(Object? value) {
  final text = _text(value);
  if (text == null) return null;
  final uri = Uri.tryParse(text);
  // Unsafe or invalid links are omitted; they are never fetched automatically.
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !{'https', 'http'}.contains(uri.scheme)) {
    return null;
  }
  return text;
}

String? safeProfilePhotoAddress(Object? value) {
  final text = _text(value);
  if (text == null) return null;
  try {
    return _safeProfilePhotoAddress(text);
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

String? _safeProfilePhotoAddress(String text) {
  final uri = Uri.tryParse(text);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.hasPort && uri.port != 443) ||
      uri.host == 'localhost' ||
      uri.host.endsWith('.local') ||
      uri.fragment.isNotEmpty ||
      RegExp(r'^[0-9.]+$').hasMatch(uri.host) ||
      uri.host.contains(':') ||
      uri.queryParameters.keys.any(
        (key) => RegExp(
          r'^(?:token|access_token|api_key|key|session|sessionid)$',
          caseSensitive: false,
        ).hasMatch(key),
      )) {
    return null;
  }
  return text;
}

/// V2 public profile links: no personal credentials or embedded redirects.
/// Resolve neither private hosts nor remote images while parsing a profile.
String? safePublicProfileAddress(Object? value) {
  final text = _text(value);
  if (text == null || text.length > 4096) return null;
  try {
    return _safePublicProfileAddress(text);
  } on FormatException {
    return null;
  } on ArgumentError {
    // URI accessors and percent decoding can reject a syntactically parsed URI.
    // An unusable optional link must not discard an otherwise valid profile.
    return null;
  }
}

String? _safePublicProfileAddress(String text) {
  var decoded = text;
  for (var i = 0; i < 6; i++) {
    final uri = Uri.tryParse(decoded);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        RegExp(r'^https://[^/?#]*:', caseSensitive: false).hasMatch(decoded) ||
        uri.hasFragment ||
        uri.host.isEmpty ||
        !uri.host.contains('.') ||
        uri.host.endsWith('.') ||
        RegExp(r'[^a-zA-Z0-9.-]').hasMatch(uri.host) ||
        RegExp(r'^[0-9.]+$').hasMatch(uri.host) ||
        RegExp(
          r'(^|\.)(localhost|local|internal|lan|home|localdomain)$',
          caseSensitive: false,
        ).hasMatch(uri.host) ||
        RegExp(
          r'(^|/)(admin|login|logout|session|sessions|auth|oauth|signin|sign-in)(/|$)',
          caseSensitive: false,
        ).hasMatch(uri.path) ||
        uri.queryParameters.entries.any(
          (e) =>
              RegExp(
                r'token|secret|password|passwd|session|api.?key|authorization|access.?key|signature|nonce|^auth$|^jwt$',
                caseSensitive: false,
              ).hasMatch(e.key) ||
              e.value.contains('://') ||
              e.value.startsWith('//'),
        ) ||
        RegExp(r'[\x00-\x20\\]').hasMatch(decoded)) {
      return null;
    }
    String next;
    try {
      next = Uri.decodeComponent(decoded);
    } on FormatException {
      return null;
    }
    if (next == decoded) return text;
    decoded = next;
  }
  return null;
}
