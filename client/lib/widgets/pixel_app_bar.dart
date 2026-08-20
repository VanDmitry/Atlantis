import 'package:flutter/material.dart';

import '../config/theme.dart';

class PixelAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final String? subtitle;
  final Color? subtitleColor;
  final List<Widget>? actions;

  const PixelAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleColor,
    this.actions,
  });

  @override
  Size get preferredSize => const Size.fromHeight(58);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      title: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title),
          if (subtitle != null)
            Text(
              subtitle!,
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 1,
                fontWeight: FontWeight.normal,
                color: subtitleColor ?? AtlantisColors.textSecondary,
              ),
            ),
        ],
      ),
      actions: actions,
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(2),
        child: SizedBox(
          height: 2,
          child: ColoredBox(color: AtlantisColors.accentGold),
        ),
      ),
    );
  }
}
