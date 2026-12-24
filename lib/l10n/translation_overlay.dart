import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'dart:async';

import 'app_strings.dart';
import 'translation_sync.dart';

class TranslationOverlay extends StatefulWidget {
  const TranslationOverlay({
    super.key,
    required this.sync,
    required this.child,
  });
  final TranslationSync sync;
  final Widget child;
  @override
  State<TranslationOverlay> createState() => _TranslationOverlayState();
}

class _TranslationOverlayState extends State<TranslationOverlay>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  (String, String, String, String)? _notificationText;
  Future<void> _nativeTexts(AppLocalizations strings) async {
    try {
      await const MethodChannel('de.koenigsforst.bni_app/translations')
          .invokeMethod<void>('notification', {
            'title': strings.notificationTitle,
            'text': strings.notificationText,
            'foundTitle': strings.foundNotificationTitle,
            'foundText': strings.foundNotificationText,
          });
    } catch (_) {
      /* Other platforms use their bundled native resources. */
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final strings = AppLocalizations.of(context);
    final value = (
      strings.notificationTitle,
      strings.notificationText,
      strings.foundNotificationTitle,
      strings.foundNotificationText,
    );
    if (value != _notificationText) {
      _notificationText = value;
      unawaited(_nativeTexts(strings));
    }
    _updateAnimation();
  }

  @override
  void didUpdateWidget(covariant TranslationOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateAnimation();
  }

  void _updateAnimation() {
    if (!widget.sync.downloading || MediaQuery.disableAnimationsOf(context)) {
      _animation.stop();
    } else if (!_animation.isAnimating) {
      _animation.repeat();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      if (widget.sync.downloading) ...[
        const Positioned.fill(
          child: ModalBarrier(dismissible: false, color: Color(0x88000000)),
        ),
        Positioned.fill(
          child: SafeArea(
            child: Center(
              child: Semantics(
                liveRegion: true,
                label: AppLocalizations.of(context).translationLoading,
                child: Card(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.language, size: 48),
                          AnimatedBuilder(
                            animation: _animation,
                            builder: (context, _) => Transform.translate(
                              offset: Offset(
                                0,
                                MediaQuery.disableAnimationsOf(context)
                                    ? 0
                                    : 8 * _animation.value,
                              ),
                              child: const Icon(Icons.arrow_downward, size: 32),
                            ),
                          ),
                          const Icon(Icons.phone_android, size: 32),
                          const SizedBox(height: 16),
                          Text(
                            AppLocalizations.of(context).translationLoading,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          LinearProgressIndicator(value: widget.sync.progress),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ],
  );
}
