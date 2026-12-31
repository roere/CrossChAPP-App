import '../members/members_controller.dart';
import '../members/own_contact_qr.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../privacy/privacy_notice.dart';
import '../privacy/privacy_service.dart';
import '../distribution.dart';
import '../branding/crosschapp_wordmark.dart';
import '../updates/app_updates.dart';
import '../updates/update_notice.dart';
import '../updates/installed_release.dart';
import 'app_settings.dart';
import 'member_search.dart';
import 'member_search_permissions.dart';
import '../nearby/nearby_widgets.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({
    super.key,
    required this.settings,
    required this.updates,
    this.onUpdateChanged,
    this.installedRelease,
    this.memberSearch,
    this.profileController,
    this.privacyService,
  });

  final AppSettingsStore settings;
  final AppUpdateService updates;
  final ValueChanged<AvailableUpdate?>? onUpdateChanged;
  final InstalledReleaseService? installedRelease;
  final MemberSearchController? memberSearch;
  final MembersController? profileController;
  final PrivacyService? privacyService;

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final _form = GlobalKey<FormState>();
  final _betaTestHelpTooltip = GlobalKey<TooltipState>();
  final _address = TextEditingController();
  bool _loading = true;
  bool _loadFailed = false;
  bool _saving = false;
  bool _checking = false;
  bool _checked = false;
  bool _checkFailed = false;
  String _savedAddress = '';
  AvailableUpdate? _update;
  late final _installedRelease =
      widget.installedRelease ?? AndroidInstalledRelease();
  InstalledVersion? _version;
  DateTime? _published;
  bool _publicationLoading = true;
  String? _draftAccount;
  SearchChoices _draft = const SearchChoices();
  bool _searchLoaded = false;
  bool _betaChanging = false, _betaTouched = false;
  bool _searchSaving = false;
  late final _privacy = widget.privacyService ?? AppBasePrivacyService();

  bool get _addressChanged => _address.text.trim() != _savedAddress;
  bool get _isIos => defaultTargetPlatform == TargetPlatform.iOS;
  bool get _apkUpdates => !_isIos && !isFdroidBuild;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_loadVersion());
    widget.memberSearch?.addListener(_searchChanged);
    _readSearch();
  }

  void _readSearch() {
    final search = widget.memberSearch;
    if (search == null) return;
    if (_draftAccount != search.accountId || !_searchLoaded && search.loaded) {
      _draftAccount = search.accountId;
      _betaTouched = false;
      _draft = search.choices;
      if (!_draft.available) {
        _draft = _draft.copyWith(
          server: false,
          wifi: false,
          bluetooth: false,
          lan: false,
          aware: false,
          mesh: false,
          google: false,
        );
      }
      _searchLoaded = search.loaded;
    }
  }

  void _searchChanged() {
    if (mounted) setState(_readSearch);
  }

  Future<void> _saveSearch() async {
    final search = widget.memberSearch;
    if (search == null ||
        !search.authenticated ||
        search.saving ||
        _searchSaving) {
      return;
    }
    setState(() => _searchSaving = true);
    try {
      final session = search.members.session!;
      final draft = _draft.copyWith(available: true);
      final betaChanged =
          _betaTouched || draft.betaTest != search.choices.betaTest;
      final notice = PrivacyNotice.localized(AppLocalizations.of(context));
      if (draft.betaTest && betaChanged) {
        if (!await _privacy.acknowledged(session.accountId)) {
          throw StateError('privacy_required');
        }
        await _privacy.betaDecision(session, notice, true);
        if (!mounted ||
            search.members.session != session ||
            search.accountId != _draftAccount) {
          return;
        }
      }
      await search.save(draft);
      bool pending = false;
      // Saving a disabled choice also retries a previously offline withdrawal.
      // This is a user-triggered write, never a new polling loop.
      if (!draft.betaTest) {
        try {
          await _privacy.betaDecision(session, notice, false);
        } catch (_) {
          pending = true;
        }
      }
      _betaTouched = pending;
      if (mounted &&
          search.authenticated &&
          search.accountId == _draftAccount) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              pending
                  ? AppLocalizations.of(context).privacyUpdatePending
                  : AppLocalizations.of(context).memberSearchSaved,
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).memberSearchSaveFailed),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _searchSaving = false);
    }
  }

  Future<void> _changeBeta(bool enabled) async {
    final search = widget.memberSearch;
    final session = search?.members.session;
    if (_betaChanging || session == null || search!.saving) return;
    if (!enabled) {
      setState(() {
        _draft = _draft.copyWith(betaTest: false, betaConsentVersion: '');
        _betaTouched = true;
      });
      return;
    }
    setState(() => _betaChanging = true);
    try {
      final acknowledged = await _privacy.acknowledged(session.accountId);
      if (!mounted || search.members.session != session) return;
      if (!acknowledged) {
        // Existing sessions from older APKs can confirm the same general notice
        // here. There is deliberately no beta-specific confirmation window.
        if (!await showPrivacyNotice(context, acknowledgement: true)) return;
        if (!mounted || search.members.session != session) return;
        await _privacy.acknowledge(
          session,
          PrivacyNotice.localized(AppLocalizations.of(context)),
        );
      }
      if (mounted && search.members.session == session) {
        setState(() {
          _draft = _draft.copyWith(
            betaTest: true,
            betaConsentVersion: PrivacyNotice.policyId,
          );
          _betaTouched = true;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).privacySaveFailed),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _betaChanging = false);
    }
  }

  List<Widget> _searchBlock(AppLocalizations s) {
    final search = widget.memberSearch;
    if (search == null || !search.authenticated) return const [];
    final enabled =
        search.loaded &&
        !search.saving &&
        !search.requestingPermissions &&
        !_betaChanging &&
        !_searchSaving;
    bool supported(String channel) {
      final channels = search.runtime['supportedChannels'];
      if (channels is List) return channels.contains(channel);
      return !_isIos || channel == 'server';
    }

    Widget choice(
      String key,
      String title,
      bool value,
      SearchChoices Function(bool) update, {
      bool selectable = true,
    }) => CheckboxListTile(
      key: ValueKey(key),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      minTileHeight: 48,
      visualDensity: VisualDensity.compact,
      title: Text(title),
      value: value,
      onChanged: !enabled || !selectable
          ? null
          : (v) => setState(() => _draft = update(v ?? false)),
    );
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
    return [
      const Divider(height: 32),
      Text(
        s.memberSearchTitle,
        key: const ValueKey('memberSearchTitle'),
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
      label(s.memberSearchDecentralized),
      choice(
        'memberSearchBluetooth',
        s.memberSearchBle,
        _draft.bluetooth,
        (v) => _draft.copyWith(bluetooth: v),
        selectable: supported('bluetooth'),
      ),
      choice(
        'memberSearchAware',
        s.memberSearchAware,
        _draft.aware,
        (v) => _draft.copyWith(aware: v),
        selectable: supported('aware') && !_draft.wifi,
      ),
      choice(
        'memberSearchLan',
        s.memberSearchLan,
        _draft.lan,
        (v) => _draft.copyWith(lan: v),
        selectable: supported('lan'),
      ),
      choice(
        'memberSearchMesh',
        s.memberSearchMesh,
        _draft.mesh,
        (v) => _draft.copyWith(mesh: v),
        selectable: supported('mesh'),
      ),
      const Divider(height: 24),
      label(s.memberSearchOptional),
      if (!isFdroidBuild)
        choice(
          'memberSearchGoogle',
          s.memberSearchGoogle,
          _draft.google,
          (v) => _draft.copyWith(google: v),
          selectable: supported('google'),
        ),
      Row(
        children: [
          Expanded(
            child: choice(
              'memberSearchServer',
              s.memberSearchSendLocation,
              _draft.server,
              (v) => _draft.copyWith(server: v),
            ),
          ),
          IconButton(
            key: const ValueKey('nearbyInfo'),
            tooltip: s.nearbyInfo,
            icon: const Icon(Icons.info_outline),
            onPressed: () => NearbyControls.showInformation(
              context,
              search.nearby,
              localSearch: search,
            ),
          ),
        ],
      ),
      choice(
        'memberSearchWifi',
        s.memberSearchDirect,
        _draft.wifi,
        (v) => _draft.copyWith(wifi: v),
        selectable: supported('wifi') && !_draft.aware,
      ),
      const Divider(height: 24),
      Row(
        children: [
          Expanded(child: label(s.memberSearchStrategy)),
          IconButton(
            key: const ValueKey('memberSearchStrategyInfo'),
            tooltip: s.memberSearchStrategyInfo,
            icon: const Icon(Icons.info_outline),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(s.memberSearchStrategy),
                scrollable: true,
                content: SelectableText(s.memberSearchStrategyDetails),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(s.close),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      RadioGroup<String>(
        groupValue: _draft.strategy,
        onChanged: (v) {
          if (enabled && v != null) {
            setState(() => _draft = _draft.copyWith(strategy: v));
          }
        },
        child: Column(
          children: [
            RadioListTile<String>(
              key: const ValueKey('memberSearchAutomatic'),
              value: 'automatic',
              title: Text(s.memberSearchAutomatic),
              enabled: enabled,
              contentPadding: EdgeInsets.zero,
              dense: true,
              minTileHeight: 48,
              visualDensity: VisualDensity.compact,
            ),
            RadioListTile<String>(
              key: const ValueKey('memberSearchParallel'),
              value: 'parallel',
              title: Text(s.memberSearchParallel),
              enabled: enabled,
              contentPadding: EdgeInsets.zero,
              dense: true,
              minTileHeight: 48,
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
      if (search.runtime['foundNotificationsSupported'] == true) ...[
        const Divider(height: 24),
        label(s.memberSearchNotificationsTitle),
        choice(
          'memberSearchNotifications',
          s.memberSearchNotifications,
          _draft.notifications,
          (v) => _draft.copyWith(notifications: v),
        ),
        if (_draft.notifications &&
            search.runtime['foundNotificationsPermitted'] == false)
          if (_isIos)
            TextButton.icon(
              key: const ValueKey('memberSearchNotificationSettings'),
              label: Text(s.locationSettings),
              icon: const Icon(Icons.open_in_new),
              onPressed: () async {
                try {
                  await AndroidMemberSearch.channel.invokeMethod<bool>(
                    'openAppSettings',
                  );
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(s.mapOpenFailed)));
                  }
                }
              },
            )
          else
            Text(
              s.memberSearchNotificationsBlocked,
              style: Theme.of(context).textTheme.bodySmall,
            ),
      ],
      const Divider(height: 24),
      label(s.developmentTitle),
      Row(
        children: [
          Expanded(
            child: CheckboxListTile(
              key: const ValueKey('memberSearchBetaTest'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              minTileHeight: 48,
              visualDensity: VisualDensity.compact,
              title: Text(s.betaTest),
              value: _draft.betaTest,
              onChanged: enabled
                  ? (value) => unawaited(_changeBeta(value == true))
                  : null,
            ),
          ),
          Tooltip(
            key: _betaTestHelpTooltip,
            message: s.betaTestHelp,
            showDuration: const Duration(seconds: 20),
            child: IconButton(
              key: const ValueKey('betaTestInfo'),
              icon: const Icon(Icons.info_outline),
              onPressed: () =>
                  _betaTestHelpTooltip.currentState?.ensureTooltipVisible(),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      MemberSearchPermissionNotice(search: search),
      FilledButton.icon(
        key: const ValueKey('saveMemberSearch'),
        onPressed: enabled ? _saveSearch : null,
        icon: const Icon(Icons.save_outlined),
        label: Text(s.save),
      ),
      const Divider(height: 32),
    ];
  }

  Future<void> _loadVersion() async {
    try {
      final version = await _installedRelease.version();
      if (mounted) setState(() => _version = version);
    } catch (_) {
      /* Keep unavailable rather than showing a guessed version. */
    }
  }

  Future<void> _loadPublication(String address) async {
    try {
      final published = await _installedRelease.publication(address);
      if (mounted) setState(() => _published = published);
    } catch (_) {
      /* An unknown release date must not block update checks. */
    } finally {
      if (mounted) setState(() => _publicationLoading = false);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final address = await widget.settings.loadDownloadAddress();
      if (mounted) {
        _address.text = address;
        _savedAddress = address.trim();
        unawaited(_loadPublication(_savedAddress));
      }
    } catch (_) {
      if (mounted) _loadFailed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (_saving || _checking || !(_form.currentState?.validate() ?? false)) {
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.settings.saveDownloadAddress(_address.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).settingsSaveFailed),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _checkNow() async {
    if (_checking || _saving || _addressChanged) return;
    setState(() {
      _checking = true;
      _checked = false;
      _checkFailed = false;
      _update = null;
    });
    try {
      final update = await widget.updates.check(force: true);
      if (!mounted) return;
      setState(() {
        _update = update;
        _checked = true;
      });
      widget.onUpdateChanged?.call(update);
      if (_published == null) unawaited(_loadPublication(_savedAddress));
    } catch (_) {
      if (mounted) setState(() => _checkFailed = true);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _download(AvailableUpdate update) async {
    var opened = false;
    try {
      opened = await widget.updates.open(update);
    } catch (_) {
      // Report only a failed download explicitly requested by the user.
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).updateOpenFailed)),
      );
    }
  }

  Future<void> _later(AvailableUpdate update) async {
    try {
      await widget.updates.dismiss(update);
    } catch (_) {
      // Still hide the notice for this UI session.
    }
    if (!mounted) return;
    setState(() {
      _update = null;
      _checked = false;
    });
    widget.onUpdateChanged?.call(null);
  }

  @override
  void dispose() {
    widget.memberSearch?.removeListener(_searchChanged);
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.adminMenu),
        actions: [
          if (widget.profileController case final controller?)
            OwnContactQrAction(controller: controller),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _loadFailed
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(strings.settingsLoadFailed),
                      TextButton(onPressed: _load, child: Text(strings.retry)),
                    ],
                  ),
                ),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Form(
                      key: _form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Center(
                            child: CrossChAppWordmark(
                              key: ValueKey('adminWordmark'),
                            ),
                          ),
                          const SizedBox(height: 24),
                          if (_apkUpdates) ...[
                            TextFormField(
                              key: const ValueKey('downloadAddress'),
                              controller: _address,
                              enabled: !_saving && !_checking,
                              onChanged: (_) => setState(() {
                                _checked = false;
                                _checkFailed = false;
                                _update = null;
                              }),
                              keyboardType: TextInputType.url,
                              autocorrect: false,
                              enableSuggestions: false,
                              minLines: 2,
                              maxLines: 4,
                              decoration: InputDecoration(
                                labelText: strings.downloadAddress,
                                errorMaxLines: 4,
                                border: const OutlineInputBorder(),
                              ),
                              validator: (value) {
                                try {
                                  UpdateFeed.fromAddress(value?.trim() ?? '');
                                  return null;
                                } on FormatException {
                                  return strings.downloadAddressInvalid;
                                }
                              },
                            ),
                            const SizedBox(height: 24),
                            FilledButton.icon(
                              key: const ValueKey('saveSettings'),
                              onPressed: _saving || _checking ? null : _save,
                              icon: const Icon(Icons.save_outlined),
                              label: Text(strings.save),
                            ),
                          ],
                          ..._searchBlock(strings),
                          const SizedBox(height: 24),
                          Text(
                            _version == null
                                ? strings.installedVersionUnknown
                                : strings.installedVersion(
                                    _version!.name,
                                    _version!.code,
                                  ),
                            key: const ValueKey('installedVersion'),
                          ),
                          if (_apkUpdates) ...[
                            const SizedBox(height: 8),
                            Text(
                              _publicationLoading
                                  ? strings.publicationLoading
                                  : _published == null
                                  ? strings.publicationUnknown
                                  : strings.apkPublished(
                                      '${DateFormat(Localizations.localeOf(context).languageCode == 'de' ? 'dd.MM.yyyy HH:mm:ss' : 'yyyy-MM-dd HH:mm:ss').format(_published!)} ${_published!.timeZoneName}',
                                    ),
                              key: const ValueKey('apkPublication'),
                            ),
                            const SizedBox(height: 16),
                            OutlinedButton.icon(
                              key: const ValueKey('checkUpdates'),
                              onPressed: _checking || _saving || _addressChanged
                                  ? null
                                  : _checkNow,
                              icon: _checking
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.system_update_outlined),
                              label: Text(
                                _checking
                                    ? strings.updateChecking
                                    : strings.checkForUpdates,
                              ),
                            ),
                            if (_addressChanged) ...[
                              const SizedBox(height: 8),
                              Text(
                                strings.updateSaveAddressFirst,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                            if (_checkFailed ||
                                _checked && _update == null) ...[
                              const SizedBox(height: 16),
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  _checkFailed
                                      ? strings.updateCheckFailed
                                      : strings.updateUpToDate,
                                  key: const ValueKey('manualUpdateStatus'),
                                ),
                              ),
                            ],
                            if (_update case final update?) ...[
                              const SizedBox(height: 16),
                              UpdateNotice(
                                update: update,
                                onDownload: () => _download(update),
                                onLater: () => _later(update),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
