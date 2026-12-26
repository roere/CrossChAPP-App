import 'own_contact_qr.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'account_status.dart';
import 'account_status_selector.dart';
import 'members_controller.dart';
import 'login_store.dart';
import 'profile_failure_message.dart';
import 'appbase_api.dart';
import 'member_photo.dart';
import 'private_profile_view.dart';
import 'member_directory_widgets.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({
    super.key,
    required this.controller,
    required this.loginStore,
    required this.onOpenChapter,
    this.loadOwnProfile,
    this.statusSource = const LocalAccountStatusSource(),
    this.statusStore,
  });
  final MembersController controller;
  final LoginStore loginStore;
  final VoidCallback onOpenChapter;
  final Future<void> Function()? loadOwnProfile;
  final AccountStatusSource statusSource;
  final AccountStatusStore? statusStore;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _form = GlobalKey<FormState>();
  final _identifier = TextEditingController();
  final _password = TextEditingController();
  bool _rememberLogin = false;
  bool _loginStorageBusy = false;
  bool _loginStorageError = false;
  late bool _wasAuthenticated;
  String? _ownProfileRequestedFor;
  bool _ownProfileScheduled = false;

  @override
  void initState() {
    super.initState();
    _wasAuthenticated = widget.controller.authenticated;
    widget.controller.addListener(_sessionChanged);
    if (!_wasAuthenticated) unawaited(_restoreLogin());
    _scheduleOwnProfile();
  }

  void _sessionChanged() {
    final authenticated = widget.controller.authenticated;
    if (_wasAuthenticated && !authenticated) {
      _ownProfileRequestedFor = null;
      _identifier.clear();
      _password.clear();
      unawaited(_restoreLogin());
    }
    _wasAuthenticated = authenticated;
    _scheduleOwnProfile();
  }

  void _scheduleOwnProfile() {
    final controller = widget.controller;
    if (_ownProfileScheduled ||
        widget.loadOwnProfile == null ||
        !controller.authenticated ||
        controller.busy ||
        _ownProfileRequestedFor == controller.session?.token) {
      return;
    }
    _ownProfileScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ownProfileScheduled = false;
      if (!mounted || !controller.authenticated || controller.busy) return;
      _ownProfileRequestedFor = controller.session!.token;
      unawaited(widget.loadOwnProfile!());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _restoreLogin() async {
    if (_loginStorageBusy) return;
    setState(() => _loginStorageBusy = true);
    try {
      final saved = await widget.loginStore.read();
      if (!mounted || widget.controller.authenticated) return;
      _identifier.text = saved?.identifier ?? '';
      _password.text = saved?.password ?? '';
      _rememberLogin = saved != null;
      _loginStorageError = false;
    } catch (_) {
      if (mounted) _loginStorageError = true;
    } finally {
      if (mounted) setState(() => _loginStorageBusy = false);
    }
  }

  Future<void> _rememberChanged(bool? checked) async {
    if (checked == null || _loginStorageBusy) return;
    setState(() {
      _rememberLogin = checked;
      _loginStorageError = false;
    });
    if (checked) return;
    setState(() => _loginStorageBusy = true);
    try {
      await widget.loginStore.clear();
    } catch (_) {
      if (mounted) {
        _loginStorageError = true;
        _rememberLogin = true;
      }
    } finally {
      if (mounted) setState(() => _loginStorageBusy = false);
    }
  }

  Future<void> _login() async {
    if (_loginStorageBusy || widget.controller.busy) return;
    if (!(_form.currentState?.validate() ?? false)) return;
    final identifier = _identifier.text;
    final password = _password.text;
    final remember = _rememberLogin;
    _password.clear();
    setState(() {
      _loginStorageBusy = true;
      _loginStorageError = false;
    });
    try {
      await widget.controller.login(
        identifier,
        password,
        loadMembers: false,
        onReplacement: (attempt) async {
          if (!mounted) return false;
          return await showDialog<bool>(
                context: context,
                barrierDismissible: false,
                builder: (_) => _ReplacementDialog(attempt: attempt),
              ) ??
              false;
        },
      );
      if (!widget.controller.authenticated) return;
      if (remember) {
        await widget.loginStore.save(SavedLogin(identifier.trim(), password));
      } else {
        await widget.loginStore.clear();
      }
    } catch (_) {
      if (mounted) _loginStorageError = true;
    } finally {
      if (mounted) setState(() => _loginStorageBusy = false);
    }
  }

  void _logout() {
    _identifier.clear();
    _password.clear();
    unawaited(widget.controller.logout());
  }

  @override
  void dispose() {
    widget.controller.cancelReplacement();
    widget.controller.removeListener(_sessionChanged);
    _identifier.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final strings = AppLocalizations.of(context);
      final controller = widget.controller;
      final own = controller.ownMember;
      return Scaffold(
        appBar: AppBar(
          title: Text(strings.myAccount),
          actions: [
            OwnContactQrAction(
              controller: controller,
              loadProfile: widget.loadOwnProfile,
            ),
          ],
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (controller.authenticated) ...[
                      Text(
                        controller.selfProfile?.publicProfile?.name ??
                            controller.name ??
                            '',
                        key: const ValueKey('accountName'),
                        style: Theme.of(context).textTheme.bodyLarge
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      AccountStatusSelector(
                        key: ValueKey(
                          'accountStatus-${controller.session!.accountId}',
                        ),
                        accountId: controller.session!.accountId,
                        source: widget.statusSource,
                        store: widget.statusStore,
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: SizedBox(
                            width: 192,
                            height: 192,
                            child: MemberPhoto(
                              key: ValueKey(
                                'accountPhoto-${controller.session!.accountId}-${own?.id ?? ''}',
                              ),
                              url: own?.photoUrl,
                              revision: own?.updatedAt,
                              retainImageDuringRefresh: true,
                              bytesLoader: own == null
                                  ? null
                                  : () => controller.loadPhoto(own),
                            ),
                          ),
                        ),
                      ),
                      if (controller.selfProfile?.publicProfile
                          case final profile?) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          key: const ValueKey('publicProfilePreview'),
                          onPressed: () => showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            showDragHandle: true,
                            builder: (_) => SafeArea(
                              child: SizedBox(
                                height: MediaQuery.sizeOf(context).height * .85,
                                child: MemberProfileDetails(
                                  member: profile,
                                  loadStatus: own == null
                                      ? null
                                      : () => controller.loadAvailability(own),
                                  loadPhoto: own == null
                                      ? null
                                      : (_) => controller.loadPhoto(own),
                                ),
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.visibility_outlined),
                          label: Text(strings.profilePublicPreview),
                        ),
                      ],
                      if (controller.selfProfile?.privateProfile
                          case final profile?)
                        PrivateProfileView(profile: profile),
                      const SizedBox(height: 16),
                      Text(strings.accountSignedInHelp),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        key: const ValueKey('openMyChapter'),
                        onPressed: _loginStorageBusy
                            ? null
                            : widget.onOpenChapter,
                        icon: const Icon(Icons.people_outline),
                        label: Text(strings.myChapter),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        key: const ValueKey('logout'),
                        onPressed: _loginStorageBusy ? null : _logout,
                        icon: const Icon(Icons.logout),
                        label: Text(strings.logout),
                      ),
                    ] else
                      Form(
                        key: _form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(strings.appBaseLogin),
                            const SizedBox(height: 12),
                            Text(strings.appBaseLoginHelp),
                            const SizedBox(height: 24),
                            TextFormField(
                              key: const ValueKey('loginIdentifier'),
                              controller: _identifier,
                              enabled: !controller.busy && !_loginStorageBusy,
                              autocorrect: false,
                              enableSuggestions: false,
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: strings.loginIdentifier,
                                border: const OutlineInputBorder(),
                                errorMaxLines: 3,
                              ),
                              validator: (value) =>
                                  value == null || value.trim().isEmpty
                                  ? strings.fieldRequired
                                  : null,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              key: const ValueKey('loginPassword'),
                              controller: _password,
                              enabled: !controller.busy && !_loginStorageBusy,
                              obscureText: true,
                              autocorrect: false,
                              enableSuggestions: false,
                              textInputAction: TextInputAction.done,
                              onFieldSubmitted: (_) {
                                if (!controller.busy) unawaited(_login());
                              },
                              decoration: InputDecoration(
                                labelText: strings.password,
                                border: const OutlineInputBorder(),
                                errorMaxLines: 3,
                              ),
                              validator: (value) =>
                                  value == null || value.isEmpty
                                  ? strings.fieldRequired
                                  : null,
                            ),
                            CheckboxListTile(
                              key: const ValueKey('rememberLogin'),
                              value: _rememberLogin,
                              onChanged: controller.busy || _loginStorageBusy
                                  ? null
                                  : (value) =>
                                        unawaited(_rememberChanged(value)),
                              title: Text(strings.rememberLogin),
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: EdgeInsets.zero,
                            ),
                            const SizedBox(height: 24),
                            FilledButton(
                              key: const ValueKey('login'),
                              onPressed: controller.busy || _loginStorageBusy
                                  ? null
                                  : () => unawaited(_login()),
                              child: Text(
                                controller.busy
                                    ? strings.signingIn
                                    : strings.login,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (controller.busy || _loginStorageBusy) ...[
                      const SizedBox(height: 16),
                      const LinearProgressIndicator(),
                    ],
                    if (controller.error case final error?) ...[
                      const SizedBox(height: 16),
                      ProfileFailureMessage(error),
                    ],
                    if (_loginStorageError) ...[
                      const SizedBox(height: 16),
                      Text(strings.loginStorageFailed),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _ReplacementDialog extends StatefulWidget {
  const _ReplacementDialog({required this.attempt});
  final AppLoginAttempt attempt;
  @override
  State<_ReplacementDialog> createState() => _ReplacementDialogState();
}

class _ReplacementDialogState extends State<_ReplacementDialog>
    with WidgetsBindingObserver {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!widget.attempt.valid &&
          mounted &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        Navigator.of(context).pop(false);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) widget.attempt.cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(s.replaceDeviceTitle),
      content: Text(s.replaceDeviceHelp),
      actions: [
        TextButton(
          key: const ValueKey('cancelReplacement'),
          onPressed: () => Navigator.pop(context, false),
          child: Text(s.cancel),
        ),
        FilledButton(
          key: const ValueKey('confirmReplacement'),
          onPressed: () => Navigator.pop(context, widget.attempt.valid),
          child: Text(s.replaceDevice),
        ),
      ],
    );
  }
}
