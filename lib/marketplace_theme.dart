// Marketplace visual system, from the approved design artifact:
// near black #0d0d0d, panels #141414 / cards #1e1e1e / #262626, borders
// #333333, white text, muted #a8a8a8, faint #757575, ONE amber accent
// #f79009 (ink #20130a) on primary CTAs, active chips, user chat bubbles
// and badges only. No green anywhere. Buttons never wrap: labels are
// short and every button/chip/badge is single-line by construction.
// Radii follow the Meta Astryx tokens (see Conzyx Theme.kt): inner 6,
// element 10, container 12, page 28. Spacing is a 4px grid.

import 'package:flutter/material.dart';

import 'animations.dart';

class MarketplaceTheme {
  static const bg = Color(0xFF0D0D0D);
  static const panel = Color(0xFF141414);
  static const card = Color(0xFF1E1E1E);
  static const card2 = Color(0xFF262626);
  static const border = Color(0xFF333333);
  static const selectedBorder = Color(0xFF5A5A5A);
  static const text = Colors.white;
  static const muted = Color(0xFFA8A8A8);
  static const faint = Color(0xFF757575);
  static const amber = Color(0xFFF79009);
  static const amberInk = Color(0xFF20130A);

  static ThemeData get theme {
    const scheme = ColorScheme.dark(
      primary: amber,
      onPrimary: amberInk,
      surface: card,
      onSurface: text,
    );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: bg,
      // Every push in the app fades + rises slightly (see animations.dart).
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: FadeSlidePageTransitionsBuilder(),
        TargetPlatform.iOS: FadeSlidePageTransitionsBuilder(),
        TargetPlatform.macOS: FadeSlidePageTransitionsBuilder(),
        TargetPlatform.windows: FadeSlidePageTransitionsBuilder(),
        TargetPlatform.linux: FadeSlidePageTransitionsBuilder(),
      }),
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: text,
        elevation: 0,
      ),
      cardTheme: const CardThemeData(
        color: card,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: card,
        selectedColor: amber,
        labelStyle: const TextStyle(color: Colors.white),
        secondaryLabelStyle: const TextStyle(color: amberInk),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
          side: BorderSide(color: border),
        ),
        showCheckmark: false,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: amber,
          foregroundColor: amberInk,
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: text,
          side: const BorderSide(color: border),
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: amber),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
        filled: true,
        fillColor: card,
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: Color(0xFF0F0F0F),
        selectedItemColor: text,
        unselectedItemColor: faint,
        type: BottomNavigationBarType.fixed,
      ),
      dividerColor: border,
      textTheme: const TextTheme(
        bodyMedium: TextStyle(color: text),
        bodySmall: TextStyle(color: muted),
        titleMedium: TextStyle(color: text),
        titleLarge: TextStyle(color: text),
        headlineMedium: TextStyle(color: text),
      ),
    );
  }
}

/// Single-line amber primary button. Labels are kept short by callers.
class AmberButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const AmberButton({super.key, required this.label, this.onPressed});
  @override
  Widget build(BuildContext context) => AnimatedPress(
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: onPressed,
            child:
                Text(label, softWrap: false, overflow: TextOverflow.ellipsis),
          ),
        ),
      );
}

/// Single-line secondary button.
class GhostButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const GhostButton({super.key, required this.label, this.onPressed});
  @override
  Widget build(BuildContext context) => AnimatedPress(
        child: SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: onPressed,
            child:
                Text(label, softWrap: false, overflow: TextOverflow.ellipsis),
          ),
        ),
      );
}

/// Amber badge (Featured, counts) or grey badge (status, rank).
class MPBadge extends StatelessWidget {
  final String label;
  final bool amber;
  const MPBadge(this.label, {super.key, this.amber = true});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: amber ? MarketplaceTheme.amber : MarketplaceTheme.card2,
          borderRadius: BorderRadius.circular(6),
          border: amber
              ? null
              : Border.all(color: MarketplaceTheme.border),
        ),
        child: Text(
          label,
          softWrap: false,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: amber
                ? MarketplaceTheme.amberInk
                : const Color(0xFFD4D4D4),
          ),
        ),
      );
}

/// Initials avatar (no network images, no invented photos).
class CreatorAvatar extends StatelessWidget {
  final String initials;
  final double size;
  const CreatorAvatar({super.key, required this.initials, this.size = 46});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: MarketplaceTheme.card2,
          borderRadius: BorderRadius.circular(size / 2),
          border: Border.all(color: MarketplaceTheme.border),
        ),
        alignment: Alignment.center,
        child: Text(
          initials,
          style: TextStyle(
            fontSize: size * 0.36,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
      );
}

/// Honest empty state: what is empty and the one real action that fills it.
class EmptyState extends StatelessWidget {
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;
  const EmptyState({
    super.key,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(24),
        child: FadeSlideIn(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(body,
                  style: const TextStyle(color: MarketplaceTheme.muted),
                  textAlign: TextAlign.center),
              if (actionLabel != null) ...[
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: onAction,
                  child: Text(actionLabel!, softWrap: false),
                ),
              ],
            ],
          ),
        ),
      );
}

String inr(double? value) =>
    value == null ? 'TBD' : '\u20b9${value.toStringAsFixed(0)}';

String shortDate(DateTime? d) {
  if (d == null) return 'n/a';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];
  return '${d.day} ${months[d.month - 1]}';
}
