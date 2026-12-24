import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';

/// Keeps the map and its attribution above a separately scrollable details pane.
/// Only the handle resizes the pane; map gestures and control scrolling stay local.
class ResizableMapLayout extends StatefulWidget {
  const ResizableMapLayout({
    super.key,
    required this.map,
    required this.details,
  });

  final Widget map;
  final Widget details;

  @override
  State<ResizableMapLayout> createState() => _ResizableMapLayoutState();
}

class _ResizableMapLayoutState extends State<ResizableMapLayout> {
  final _panel = GlobalKey();
  double? _height;
  double? _lastExpandedHeight;
  double _dragHeight = 0;

  double get _visibleHeight => _panel.currentContext!.size!.height;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maximum = constraints.maxHeight * .48;
        final minimum = math.min(48.0, maximum);
        final height = _height?.clamp(minimum, maximum);
        final collapsed = height != null && height <= minimum + .5;

        void resize(double requested) => setState(() {
          _height = requested.clamp(minimum, maximum);
        });

        void toggle() {
          if (collapsed) {
            resize(_lastExpandedHeight ?? maximum);
          } else {
            _lastExpandedHeight = _visibleHeight;
            resize(minimum);
          }
        }

        return Column(
          children: [
            Expanded(child: widget.map),
            ConstrainedBox(
              key: _panel,
              constraints: BoxConstraints(maxHeight: height ?? maximum),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    key: const ValueKey('locationPanelHandle'),
                    button: true,
                    expanded: !collapsed,
                    label: collapsed
                        ? strings.locationPanelShow
                        : strings.locationPanelHide,
                    hint: strings.locationPanelResizeHint,
                    onTap: toggle,
                    onIncrease: () => resize(_visibleHeight + 48),
                    onDecrease: () => resize(_visibleHeight - 48),
                    excludeSemantics: true,
                    child: Tooltip(
                      message: strings.locationPanelResizeHint,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragStart: (_) {
                          _dragHeight = _visibleHeight;
                          if (!collapsed) _lastExpandedHeight = _dragHeight;
                        },
                        onVerticalDragUpdate: (event) {
                          _dragHeight = (_dragHeight - event.delta.dy).clamp(
                            minimum,
                            maximum,
                          );
                          resize(_dragHeight);
                        },
                        onVerticalDragEnd: (_) {
                          if (_dragHeight > minimum + 1) {
                            _lastExpandedHeight = _dragHeight;
                          }
                        },
                        child: Material(
                          color: Theme.of(context).colorScheme.surface,
                          child: InkWell(
                            onTap: toggle,
                            child: SizedBox(
                              height: minimum,
                              width: double.infinity,
                              child: Center(
                                child: Container(
                                  width: 48,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: ClipRect(
                      child: ExcludeFocus(
                        excluding: collapsed,
                        child: ExcludeSemantics(
                          excluding: collapsed,
                          child: SingleChildScrollView(
                            key: const ValueKey('locationPanelScroll'),
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: widget.details,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
