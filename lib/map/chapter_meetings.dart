class MeetingLocation {
  const MeetingLocation({
    this.name,
    this.street,
    this.postalCode,
    this.city,
    this.country,
    this.unstructuredAddress,
    this.latitude,
    this.longitude,
  });

  final String? name;
  final String? street;
  final String? postalCode;
  final String? city;
  final String? country;
  final String? unstructuredAddress;
  final double? latitude;
  final double? longitude;

  bool get hasCoordinates =>
      latitude != null &&
      longitude != null &&
      latitude!.isFinite &&
      longitude!.isFinite &&
      latitude! >= -90 &&
      latitude! <= 90 &&
      longitude! >= -180 &&
      longitude! <= 180;

  String get address {
    final structured = [
      street,
      [postalCode, city].nonNulls.join(' '),
      country,
    ].nonNulls.where((part) => part.isNotEmpty).join('\n');
    return structured.isEmpty ? unstructuredAddress ?? '' : structured;
  }

  factory MeetingLocation.fromJson(
    Map<String, dynamic> json,
  ) => MeetingLocation(
    name: _text(json['name']),
    street: _text(json['street']),
    postalCode: _text(json['postal_code']),
    city: _text(json['city']),
    country: _text(json['country_code']),
    unstructuredAddress: _text(json['address']),
    // Optional extension requested from the server. An address alone is never
    // interpreted as a coordinate, nor replaced with a city/chapter centroid.
    latitude: json['latitude'] is num
        ? (json['latitude'] as num).toDouble()
        : null,
    longitude: json['longitude'] is num
        ? (json['longitude'] as num).toDouble()
        : null,
  );
}

class ChapterMeeting {
  const ChapterMeeting({
    required this.id,
    required this.name,
    this.location,
    this.weekday,
    this.time,
    this.timezone,
    this.chapterUrl,
    this.meetingType,
    this.cachedAt,
    this.dataComplete = false,
  });

  final String id;
  final String name;
  final MeetingLocation? location;
  final int? weekday;
  final String? time;
  final String? timezone;
  final String? chapterUrl;
  final String? meetingType;
  bool get isOnline => meetingType == 'online';
  final DateTime? cachedAt;
  final bool dataComplete;

  factory ChapterMeeting.fromJson(Map<String, dynamic> json) {
    final weekday = json['meeting_weekday'];
    final time = _text(json['meeting_time']);
    final location = json['meeting_location'];
    final id = _text(json['id']);
    final meetingType = _text(json['meeting_type']);
    if (id == null ||
        !RegExp(r'^[1-9][0-9]*$').hasMatch(id) ||
        (weekday != null && (weekday is! int || weekday < 1 || weekday > 7)) ||
        (time != null &&
            !RegExp(r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$').hasMatch(time)) ||
        (location != null && location is! Map<String, dynamic>) ||
        (meetingType != null &&
            !const ['in_person', 'online', 'hybrid'].contains(meetingType)) ||
        json['data_complete'] is! bool) {
      throw const FormatException('invalid_chapter_meeting');
    }
    return ChapterMeeting(
      id: id,
      name:
          _text(json['name']) ??
          (throw const FormatException('missing_chapter_name')),
      location: location == null
          ? null
          : MeetingLocation.fromJson(location as Map<String, dynamic>),
      weekday: weekday as int?,
      time: time,
      timezone: _text(json['meeting_timezone']),
      chapterUrl: _text(json['chapter_url']),
      meetingType: meetingType,
      cachedAt: _date(json['cached_at']),
      dataComplete: json['data_complete'] as bool,
    );
  }
}

class ChapterMeetingSnapshot {
  const ChapterMeetingSnapshot(this.chapters);
  final List<ChapterMeeting> chapters;

  factory ChapterMeetingSnapshot.fromJson(Map<String, dynamic> json) {
    final rows = json['chapters'];
    if (json['ok'] != true ||
        json['schema_version'] != 1 ||
        json['scope'] != 'local_active_chapters' ||
        rows is! List ||
        rows.length > 10000 ||
        json['count'] is! int ||
        json['count'] != rows.length ||
        _date(json['generated_at']) == null) {
      throw const FormatException('invalid_chapter_meetings_snapshot');
    }
    final chapters = rows
        .map((row) {
          if (row is! Map<String, dynamic>) {
            throw const FormatException('invalid_chapter');
          }
          return ChapterMeeting.fromJson(row);
        })
        .toList(growable: false);
    if (chapters.map((c) => c.id).toSet().length != chapters.length) {
      throw const FormatException('duplicate_chapter');
    }
    return ChapterMeetingSnapshot(List.unmodifiable(chapters));
  }
}

String? _text(Object? value) {
  if (value == null) return null;
  if (value is! String || value.length > 32768) {
    throw const FormatException('invalid_meeting_text');
  }
  final text = value.trim();
  return text.isEmpty ? null : text;
}

DateTime? _date(Object? value) {
  if (value == null) return null;
  if (value is! String ||
      !value.endsWith('Z') ||
      DateTime.tryParse(value) == null) {
    throw const FormatException('invalid_meeting_date');
  }
  return DateTime.parse(value);
}
