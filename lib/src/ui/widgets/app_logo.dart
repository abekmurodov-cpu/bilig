import 'package:flutter/material.dart';

/// The Bilig logo: cream glasses on a clay tile, the same in light and dark
/// mode.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: Image.asset('assets/logo/logo.png', filterQuality: FilterQuality.medium),
      );
}
