import 'package:material_ui/material_ui.dart';

/// Shared typography for the app's two explicitly requested brand placements.
class CrossChAppWordmark extends StatelessWidget {
  const CrossChAppWordmark({super.key});

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'CrossCh'),
          TextSpan(
            text: 'APP',
            style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
      semanticsLabel: 'CrossChAPP',
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurface,
        fontSize: 28,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      ),
    ),
  );
}
