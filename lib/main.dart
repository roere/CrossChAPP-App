import 'privacy/privacy_service.dart';
import 'members/own_contact_qr.dart';
import 'encounters/encounter_controller.dart';
import 'encounters/encounter_store.dart';
import 'encounters/encounters_page.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/app_strings.dart';
import 'l10n/language_flag.dart';
import 'l10n/translation_catalog.dart';
import 'l10n/translation_sync.dart';
import 'l10n/translation_overlay.dart';
import 'l10n/framework_localizations.dart';
import 'branding/crosschapp_wordmark.dart';
import 'branding/branding_sync.dart';
import 'map/device_location.dart';
import 'map/chapter_meetings.dart';
import 'map/public_chapters.dart';
import 'map/location_map.dart';
import 'nearby/nearby_api.dart';
import 'nearby/nearby_controller.dart';
import 'members/appbase_api.dart';
import 'members/account_page.dart';
import 'members/account_status_sync.dart';
import 'members/member_photo.dart';
import 'local_connect/self_profile.dart';
import 'members/members_controller.dart';
import 'members/members_page.dart';
import 'members/chapter_detail_page.dart';
import 'members/chapter_directory_api.dart';
import 'members/chapter_directory_controller.dart';
import 'members/member_store.dart';
import 'members/login_store.dart';
import 'settings/admin_page.dart';
import 'settings/app_settings.dart';
import 'settings/member_search.dart';
import 'updates/app_updates.dart';
import 'updates/update_notice.dart';

const bniRed = Color(0xFFCF1633);

void main() {
  runApp(const BniApp());
}

class BniApp extends StatefulWidget {
  const BniApp({
    super.key,
    this.initialLocale,
    this.translationSync,
    this.brandingSync,
    this.updateService,
    this.settings,
    this.locationService,
    this.mapTileProvider,
    this.profileApi,
    this.chapterDirectoryApi,
    this.nearbyApi,
    this.memberStore,
    this.loginStore,
    this.privacyService,
    this.chapterSource,
    this.chapters = const [],
    this.memberSearchService,
    this.encounterStore,
    this.encounterConfig,
  });

  final Locale? initialLocale;
  final TranslationSync? translationSync;
  final BrandingSync? brandingSync;
  final AppUpdateService? updateService;
  final AppSettingsStore? settings;
  final DeviceLocationService? locationService;
  final TileProvider? mapTileProvider;
  final ProfileApi? profileApi;
  final ChapterDirectoryApi? chapterDirectoryApi;
  final NearbyApi? nearbyApi;
  final MemberStore? memberStore;
  final LoginStore? loginStore;
  final PrivacyService? privacyService;
  final ChapterSource? chapterSource;
  final List<ChapterMeeting> chapters;
  final MemberSearchService? memberSearchService;
  final EncounterStore? encounterStore;
  final Future<EncounterConfig>? encounterConfig;

  @override
  State<BniApp> createState() => _BniAppState();
}

class _BniAppState extends State<BniApp> with WidgetsBindingObserver {
  late final TranslationSync _translations;
  late final BrandingSync _branding;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _translations = widget.translationSync ?? TranslationSync();
    _translations.addListener(_translationsChanged);
    unawaited(_translations.start());
    _branding = widget.brandingSync ?? BrandingSync();
    unawaited(_branding.start());
  }

  void _translationsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _translations.foreground(state == AppLifecycleState.resumed);
    _branding.foreground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _translations.removeListener(_translationsChanged);
    if (widget.translationSync == null) _translations.dispose();
    if (widget.brandingSync == null) _branding.dispose();
    super.dispose();
  }

  late Locale? _locale = widget.initialLocale;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      locale: _locale,
      supportedLocales: _translations.catalog.locales,
      localizationsDelegates: [
        CatalogLocalizationsDelegate(_translations.catalog),
        ...catalogFrameworkDelegates,
      ],
      builder: (context, child) => BrandingScope(
        sync: _branding,
        child: TranslationOverlay(sync: _translations, child: child!),
      ),
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: bniRed,
          primary: bniRed,
          onPrimary: Colors.white,
          surface: Colors.white,
          onSurface: const Color(0xFF171717),
        ),
        scaffoldBackgroundColor: Colors.white,
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(220, 56),
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            textStyle: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ),
      home: BniHomePage(
        updateService: widget.updateService,
        settings: widget.settings,
        locationService: widget.locationService,
        mapTileProvider: widget.mapTileProvider,
        profileApi: widget.profileApi,
        chapterDirectoryApi: widget.chapterDirectoryApi,
        nearbyApi: widget.nearbyApi,
        memberStore: widget.memberStore,
        loginStore: widget.loginStore,
        privacyService: widget.privacyService,
        chapterSource: widget.chapterSource,
        chapters: widget.chapters,
        memberSearchService: widget.memberSearchService,
        encounterStore: widget.encounterStore,
        encounterConfig: widget.encounterConfig,
        onLocaleChanged: (locale) => setState(() => _locale = locale),
      ),
    );
  }
}

class BniHomePage extends StatefulWidget {
  const BniHomePage({
    super.key,
    required this.onLocaleChanged,
    this.updateService,
    this.settings,
    this.locationService,
    this.mapTileProvider,
    this.profileApi,
    this.chapterDirectoryApi,
    this.nearbyApi,
    this.memberStore,
    this.loginStore,
    this.privacyService,
    this.chapterSource,
    this.chapters = const [],
    this.memberSearchService,
    this.encounterStore,
    this.encounterConfig,
  });

  final ValueChanged<Locale> onLocaleChanged;
  final AppUpdateService? updateService;
  final AppSettingsStore? settings;
  final DeviceLocationService? locationService;
  final TileProvider? mapTileProvider;
  final ProfileApi? profileApi;
  final ChapterDirectoryApi? chapterDirectoryApi;
  final NearbyApi? nearbyApi;
  final MemberStore? memberStore;
  final LoginStore? loginStore;
  final PrivacyService? privacyService;
  final ChapterSource? chapterSource;
  final List<ChapterMeeting> chapters;
  final MemberSearchService? memberSearchService;
  final EncounterStore? encounterStore;
  final Future<EncounterConfig>? encounterConfig;

  @override
  State<BniHomePage> createState() => _BniHomePageState();
}

class _BniHomePageState extends State<BniHomePage> with WidgetsBindingObserver {
  late final AppUpdateService _updates;
  late final AppSettingsStore _settings;
  late final MembersController _members;
  final _accountStatus = AccountStatusSync();
  late final ChapterDirectoryController _chapterDirectory;
  late final ChaptersController _chapters;
  Timer? _chapterTimer;
  late final NearbyController _nearby;
  late final EncounterController _encounters;
  late final MemberSearchController _search;
  bool _chapterOpen = false;
  bool _foreground = true;
  AvailableUpdate? _availableUpdate;
  Timer? _updateTimer;
  bool _checkingUpdates = false;
  bool _membersFrameScheduled = false;

  @override
  void initState() {
    super.initState();
    _settings = widget.settings ?? AndroidAppSettings();
    _updates = widget.updateService ?? AndroidAppUpdates(settings: _settings);
    _members = MembersController(
      widget.profileApi ?? AppBaseProfileApi(),
      store: widget.memberStore ?? AndroidMemberStore(),
    );
    _members.addListener(_membersChanged);
    _chapterDirectory = ChapterDirectoryController(
      _members,
      widget.chapterDirectoryApi ?? HttpChapterDirectoryApi(),
    );
    _chapterDirectory.addListener(_membersChanged);
    _nearby = NearbyController(
      widget.nearbyApi ?? HttpNearbyApi(),
      _members,
      enabled: false,
    );
    _nearby.addListener(_membersChanged);
    _encounters = EncounterController(
      _members,
      _chapterDirectory,
      _nearby,
      widget.chapterDirectoryApi ?? HttpChapterDirectoryApi(),
      store: widget.encounterStore,
      config: widget.encounterConfig,
    );
    _encounters.addListener(_membersChanged);
    _search = MemberSearchController(
      widget.memberSearchService ?? AndroidMemberSearch(),
      _members,
      _nearby,
    );
    _search.addListener(_membersChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_members.restore(loadMembers: false));
    });
    _chapters = ChaptersController(
      widget.chapterSource ?? PublicChapterSource(),
    );
    _chapters.addListener(_membersChanged);
    if (widget.chapters.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_chapters.refresh());
      });
      _chapterTimer = Timer.periodic(const Duration(minutes: 15), (_) {
        if (_foreground) unawaited(_chapters.refresh());
      });
    }
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_checkUpdates()),
    );
    _updateTimer = Timer.periodic(
      const Duration(hours: 1),
      (_) => unawaited(_checkUpdates()),
    );
  }

  void _membersChanged() {
    _accountStatus.updateSession(_members.session);
    if (_membersFrameScheduled || !mounted) return;
    _membersFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _membersFrameScheduled = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Screenshot tools and system dialogs can take focus while we remain visible.
    // Only a genuinely hidden/paused app hands off and clears private selections.
    if (state == AppLifecycleState.inactive) return;
    _foreground = state == AppLifecycleState.resumed;
    _nearby.setForeground(_foreground);
    _chapterDirectory.setForeground(_foreground);
    if (_foreground) {
      unawaited(_accountStatus.sync());
      unawaited(_search.resume());
      if (widget.chapters.isEmpty) unawaited(_chapters.refresh());
      unawaited(_checkUpdates());
      if (_members.authenticated && !_chapterOpen) {
        unawaited(_members.validateSession());
      }
    }
  }

  Future<void> _checkUpdates() async {
    if (_checkingUpdates || !mounted) return;
    _checkingUpdates = true;
    try {
      final update = await _updates.check();
      if (mounted) setState(() => _availableUpdate = update);
    } catch (_) {
      // Offline and server failures remain unobtrusive; retain an already known update.
    } finally {
      _checkingUpdates = false;
    }
  }

  Future<void> _downloadUpdate(AvailableUpdate update) async {
    var opened = false;
    try {
      opened = await _updates.open(update);
    } catch (_) {
      /* show a localized message */
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).updateOpenFailed)),
      );
    }
  }

  Future<void> _openAdmin() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AdminPage(
          settings: _settings,
          updates: _updates,
          memberSearch: _search,
          profileController: _members,
          privacyService: widget.privacyService,
          onUpdateChanged: (update) {
            if (mounted) setState(() => _availableUpdate = update);
          },
        ),
      ),
    );
    if (saved == true && mounted) {
      setState(() => _availableUpdate = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).settingsSaved)),
      );
      unawaited(_checkUpdates());
    }
  }

  Widget _accountIcon() {
    const fallback = Icon(Icons.account_circle_outlined);
    final own = _members.ownMember;
    if (own == null || own.photoUrl == null) return fallback;
    return Builder(
      builder: (context) => SizedBox.square(
        dimension: IconTheme.of(context).size ?? 24,
        child: ClipOval(
          child: MemberPhoto(
            key: ValueKey(
              'accountMenuPhoto-${_members.session!.accountId}-${own.id}',
            ),
            url: own.photoUrl,
            revision: own.updatedAt,
            bytesLoader: () => _members.loadPhoto(own),
            retainImageDuringRefresh: true,
            placeholder: fallback,
          ),
        ),
      ),
    );
  }

  void _openAccount({bool replace = false}) {
    final route = MaterialPageRoute<void>(
      builder: (_) => AccountPage(
        controller: _members,
        loginStore: widget.loginStore ?? AndroidLoginStore(),
        privacyService: widget.privacyService,
        onOpenChapter: () => _openChapter(replace: true),
        loadOwnProfile: () => _members.loadOwnProfile(AppBaseSelfProfile()),
        statusStore: _accountStatus,
      ),
    );
    if (replace) {
      unawaited(Navigator.of(context).pushReplacement(route));
    } else {
      unawaited(Navigator.of(context).push(route));
    }
  }

  void _openChapter({bool replace = false}) async {
    if (!_members.authenticated) return;
    final route = MaterialPageRoute<void>(
      builder: (_) => MembersPage(
        controller: _members,
        onOpenAccount: () => _openAccount(replace: true),
      ),
    );
    _chapterOpen = true;
    if (replace) {
      await Navigator.of(context).pushReplacement(route);
    } else {
      await Navigator.of(context).push(route);
    }
    _chapterOpen = false;
  }

  void _openChapterDetails(ChapterMeeting chapter) {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ChapterDetailPage(
            chapter: chapter,
            controller: _chapterDirectory,
          ),
        ),
      ),
    );
  }

  String? get _ownChapterId {
    final accountId = _members.session?.accountId;
    if (accountId == null) return null;
    final snapshot = _members.snapshot;
    if (snapshot != null &&
        snapshot.accountId == accountId &&
        snapshot.chapterId != null) {
      return snapshot.chapterId;
    }
    // The own roster may not have been loaded yet after restoring the session.
    // Its cached self-profile is another canonical, account-bound source.
    final profile = _members.selfProfile;
    return profile?.accountId == accountId ? profile?.chapterId : null;
  }

  bool _isOwnChapter(ChapterMeeting chapter) => chapter.id == _ownChapterId;

  bool _canOpenMapChapter(ChapterMeeting chapter) =>
      _isOwnChapter(chapter) || _chapterDirectory.canOpen;

  void _openMapChapter(ChapterMeeting chapter) {
    // Recheck the current account when a previously opened group is selected.
    if (_isOwnChapter(chapter)) {
      _openChapter();
    } else if (_chapterDirectory.canOpen) {
      _openChapterDetails(chapter);
    }
  }

  Future<void> _dismissUpdate(AvailableUpdate update) async {
    try {
      await _updates.dismiss(update);
    } catch (_) {
      /* still dismiss for this session */
    }
    if (mounted && _availableUpdate?.versionCode == update.versionCode) {
      setState(() => _availableUpdate = null);
    }
  }

  @override
  void dispose() {
    _accountStatus.dispose();
    _search.dispose();
    _encounters.dispose();
    _nearby.dispose();
    _chapterDirectory.dispose();
    _members.dispose();
    _chapters.dispose();
    _chapterTimer?.cancel();
    _updateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final chapters = widget.chapters.isNotEmpty
        ? widget.chapters
        : _chapters.snapshot?.chapters ?? const <ChapterMeeting>[];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.white,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: MediaQuery.sizeOf(context).width - 32,
                        child: Row(
                          children: [
                            Image.asset(
                              BrandingScope.assetOf(context),
                              key: const ValueKey('brandingLogo'),
                              width: 76,
                              height: 52,
                              fit: BoxFit.contain,
                              semanticLabel: 'CrossChAPP',
                            ),
                            const SizedBox(width: 24),
                            const Expanded(
                              child: CrossChAppWordmark(
                                key: ValueKey('homeWordmark'),
                              ),
                            ),
                            OwnContactQrAction(controller: _members),
                          ],
                        ),
                      ),
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _LanguageSelector(onChanged: widget.onLocaleChanged),
                          IconButton(
                            key: const ValueKey('accountMenu'),
                            tooltip: strings.myAccount,
                            onPressed: _openAccount,
                            icon: _accountIcon(),
                          ),
                          if (_members.authenticated)
                            IconButton(
                              key: const ValueKey('membersMenu'),
                              tooltip: strings.myChapter,
                              onPressed: _openChapter,
                              icon: const Icon(Icons.people_outline),
                            ),
                          if (_encounters.available) ...[
                            IconButton(
                              key: const ValueKey('encountersMenu'),
                              tooltip: _encounters.unreadCount == 0
                                  ? strings.encountersTitle
                                  : strings.encountersUnread(
                                      _encounters.unreadCount,
                                    ),
                              onPressed: () => unawaited(
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        EncountersPage(controller: _encounters),
                                  ),
                                ),
                              ),
                              icon: Badge(
                                isLabelVisible: _encounters.unreadCount > 0,
                                backgroundColor: bniRed,
                                textColor: Colors.white,
                                label: Text('${_encounters.unreadCount}'),
                                child: const Icon(Icons.handshake_outlined),
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('substitutionsMenu'),
                              tooltip: strings.substitutionsTitle,
                              onPressed: () => unawaited(
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const SubstitutionsPage(),
                                  ),
                                ),
                              ),
                              icon: const Icon(Icons.swap_horiz),
                            ),
                          ],
                          IconButton(
                            key: const ValueKey('adminMenu'),
                            tooltip: strings.adminMenu,
                            onPressed: _openAdmin,
                            icon: const Icon(Icons.settings_outlined),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: LocationMap(
                  nearby: _nearby,
                  memberSearch: _search,
                  chapters: chapters,
                  onOpenChapter: _openMapChapter,
                  canOpenChapter: _canOpenMapChapter,
                  chapterStatus: _chapters.busy
                      ? strings.chaptersLoading
                      : _chapters.error != null
                      ? _chapters.error == ChapterFailure.rateLimited
                            ? strings.chaptersRateLimited
                            : strings.chaptersLoadFailed
                      : null,
                  onRetryChapters: _chapters.error == null || _chapters.busy
                      ? null
                      : () => unawaited(_chapters.refresh(force: true)),
                  location: widget.locationService,
                  tileProvider: widget.mapTileProvider,
                ),
              ),
              if (_availableUpdate case final update?)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.25,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: UpdateNotice(
                      update: update,
                      onDownload: () => unawaited(_downloadUpdate(update)),
                      onLater: () => unawaited(_dismissUpdate(update)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguageSelector extends StatelessWidget {
  const _LanguageSelector({required this.onChanged});
  final ValueChanged<Locale> onChanged;
  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final catalog = strings.catalog;
    return PopupMenuButton<String>(
      key: const ValueKey('languageSelection'),
      tooltip:
          '${strings.translationLanguage}: ${catalog.nativeName(strings.localeName)}',
      onSelected: (code) => onChanged(translationLocale(code)),
      itemBuilder: (context) => catalog.languages.keys
          .map(
            (code) => PopupMenuItem(
              value: code,
              child: Semantics(
                selected: code == strings.localeName,
                child: Row(
                  children: [
                    if (code == strings.localeName)
                      LanguageFlagIcon(
                        key: ValueKey('languageFlag-$code'),
                        flag: catalog.flags[code]!,
                      )
                    else
                      const SizedBox.square(dimension: 24),
                    const SizedBox(width: 16),
                    Flexible(
                      child: Text(
                        catalog.nativeName(code),
                        style: TextStyle(
                          fontWeight: code == strings.localeName
                              ? FontWeight.bold
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
          .toList(),
      child: SizedBox.square(
        dimension: 48,
        child: Center(
          child: LanguageFlagIcon(
            key: const ValueKey('selectedLanguageFlag'),
            flag: catalog.flags[strings.localeName]!,
          ),
        ),
      ),
    );
  }
}
