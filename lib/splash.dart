import 'dart:async';

import 'package:flutter/material.dart';

import 'marketplace_theme.dart';

/// Branded launch screen: dark brand background, Kya Bro wordmark, amber
/// accent bar. Shown briefly after the native launch screen while the
/// first screen settles. No logo image exists in the repo yet, so the
/// wordmark is text, not an invented mark.
class BrandedSplash extends StatefulWidget {
  final Widget child;
  const BrandedSplash({super.key, required this.child});
  @override
  State<BrandedSplash> createState() => _BrandedSplashState();
}

class _BrandedSplashState extends State<BrandedSplash> {
  bool _done = false;

  @override
  void initState() {
    super.initState();
    Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _done = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;
    return Material(
      color: MarketplaceTheme.bg,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Kya Bro',
              style: TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: 48,
              height: 4,
              decoration: BoxDecoration(
                color: MarketplaceTheme.amber,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Book creators',
              style: TextStyle(
                fontSize: 14,
                color: MarketplaceTheme.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
