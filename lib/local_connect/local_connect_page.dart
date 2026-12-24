import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../members/members_controller.dart';
import 'local_bluetooth.dart';
import 'self_profile.dart';

class LocalConnectPage extends StatelessWidget {
  const LocalConnectPage({
    super.key,
    required this.members,
    required this.onLogin,
    this.bluetooth,
    this.profiles,
  });
  final MembersController members;
  final VoidCallback onLogin;
  final LocalBluetoothService? bluetooth;
  final SelfProfileApi? profiles;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: members,
    builder: (context, _) {
      final s = AppLocalizations.of(context);
      return Scaffold(
        appBar: AppBar(title: Text(s.localTitle)),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: SizedBox(
                  width: double.infinity,
                  child: members.authenticated
                      ? FilledButton.icon(
                          key: const ValueKey('localStart'),
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => _LocalDiscoveryPage(
                                members: members,
                                bluetooth: bluetooth,
                                profiles: profiles,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.bluetooth_searching),
                          label: Text(s.localStart),
                        )
                      : FilledButton.icon(
                          key: const ValueKey('localLogin'),
                          onPressed: onLogin,
                          icon: const Icon(Icons.login),
                          label: Text(s.localLogin),
                        ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _LocalDiscoveryPage extends StatefulWidget {
  const _LocalDiscoveryPage({
    required this.members,
    this.bluetooth,
    this.profiles,
  });
  final MembersController members;
  final LocalBluetoothService? bluetooth;
  final SelfProfileApi? profiles;

  @override
  State<_LocalDiscoveryPage> createState() => _LocalDiscoveryPageState();
}

class _LocalDiscoveryPageState extends State<_LocalDiscoveryPage>
    with WidgetsBindingObserver {
  late final c = LocalConnectController(
    widget.bluetooth ?? AndroidLocalBluetooth(),
    widget.profiles ?? AppBaseSelfProfile(),
    widget.members,
  );
  bool _mayStart = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  Future<void> _start() async {
    await c.inspect();
    if (mounted && _mayStart && c.error != 'unsupported') await c.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _mayStart = false;
      c.background();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final s = AppLocalizations.of(context);
      final status = switch (c.state) {
        'starting' => s.localStarting,
        'searching' => s.localSearching,
        'connecting' => s.localConnecting,
        'pairing' => s.localPairing,
        'approval' => s.localApprovalHelp,
        'waiting' => s.localWaiting,
        'complete' => s.localComplete,
        _ => '',
      };
      final failure = switch (c.error) {
        null => null,
        'unsupported' => s.localUnsupported,
        'permission' => s.localPermission,
        'bluetooth_off' => s.localBluetoothOff,
        'location_off' => s.localLocationOff,
        'session_timeout' || 'connection_timeout' => s.localTimeout,
        _ => s.localFailed,
      };
      return PopScope<void>(
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            _mayStart = false;
            c.background();
          }
        },
        child: Scaffold(
          appBar: AppBar(title: Text(s.localDiscoveryTitle)),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (c.loading) const LinearProgressIndicator(),
                      if (c.authenticated && c.profileError != null) ...[
                        Text(
                          s.localProfileUnavailable,
                          key: const ValueKey('localProfileError'),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (c.active)
                        FilledButton.icon(
                          key: const ValueKey('localStop'),
                          onPressed: c.stop,
                          icon: const Icon(Icons.stop_circle_outlined),
                          label: Text(s.localStop),
                        )
                      else
                        FilledButton.icon(
                          key: const ValueKey('localStart'),
                          onPressed:
                              c.loading ||
                                  c.commandBusy ||
                                  c.error == 'unsupported'
                              ? null
                              : c.start,
                          icon: const Icon(Icons.bluetooth_searching),
                          label: Text(s.localStart),
                        ),
                      if (status.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            status,
                            key: const ValueKey('localStatus'),
                          ),
                        ),
                      ],
                      if (failure != null) ...[
                        const SizedBox(height: 12),
                        Text(failure, key: const ValueKey('localError')),
                        if (c.error == 'bluetooth_off' ||
                            c.error == 'permission')
                          TextButton(
                            onPressed: c.settings,
                            child: Text(s.localSettings),
                          ),
                      ],
                      if (c.state == 'approval') ...[
                        const SizedBox(height: 16),
                        if (c.selected != null) ...[
                          Text(c.selected!.name),
                          Text(c.selected!.chapter),
                          const SizedBox(height: 12),
                        ],
                        FilledButton(
                          key: const ValueKey('localApprove'),
                          onPressed: c.commandBusy ? null : c.approve,
                          child: Text(s.localApprove),
                        ),
                      ],
                      for (final id in c.peers)
                        ListTile(
                          leading: const Icon(Icons.smartphone),
                          title: Text(
                            s.localPeer(id.substring(0, 4).toUpperCase()),
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: c.state == 'searching' && !c.commandBusy
                              ? () => c.connect(id)
                              : null,
                        ),
                      if (c.received.isNotEmpty) ...[
                        const Divider(height: 32),
                        Text(
                          s.localReceived,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        for (final contact in c.received)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  SelectableText(contact.plainText),
                                  const SizedBox(height: 8),
                                  Text(s.localReceivedHelp),
                                  TextButton.icon(
                                    icon: const Icon(Icons.copy),
                                    label: Text(s.localCopy),
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: contact.plainText),
                                      );
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                              SnackBar(
                                                content: Text(s.localCopied),
                                              ),
                                            );
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
