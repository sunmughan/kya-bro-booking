import 'dart:async';

import 'package:flutter/material.dart';

import 'marketplace_theme.dart';

/// The branded splash visuals: logo fades and scales in, then the
/// wordmark and amber bar. No timer here: callers decide how long the
/// splash stays (see [BrandedSplash] and the startup gate in main.dart).
class SplashView extends StatelessWidget {
  const SplashView({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeOutBack,
            builder: (context, v, child) => Opacity(
              opacity: v,
              child: Transform.scale(scale: 0.85 + 0.15 * v, child: child),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.asset(
                'assets/logo/hamar-creators-logo.png',
                width: 110,
                height: 110,
                fit: BoxFit.cover,
                // A missing asset must never crash the launch screen.
                errorBuilder: (_, _, _) => const SizedBox(
                  width: 110,
                  height: 110,
                  child: Icon(Icons.play_circle_filled,
                      size: 72, color: MarketplaceTheme.amber),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeOutCubic,
            builder: (context, v, child) => Opacity(
              opacity: v,
              child: Transform.translate(
                offset: Offset(0, 12 * (1 - v)),
                child: child,
              ),
            ),
            child: const Text(
              'हमर Creators',
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                letterSpacing: 0.5,
              ),
            ),
          ),
          const SizedBox(height: 8),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 48.0),
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeOutCubic,
            builder: (context, w, _) => Container(
              width: w,
              height: 4,
              decoration: BoxDecoration(
                color: MarketplaceTheme.amber,
                borderRadius: BorderRadius.circular(2),
              ),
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
    );
  }
}

/// Branded launch screen: new हमर Creators logo fades and scales in,
/// then the wordmark and amber bar. Shown briefly after the native
/// launch screen while the first screen settles.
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
    return const Material(
      color: MarketplaceTheme.bg,
      child: SplashView(),
    );
  }
}
