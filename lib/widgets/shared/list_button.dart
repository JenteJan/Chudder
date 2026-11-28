import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';

class ListButton extends ConsumerWidget {
  final String label;
  final Icon icon;
  final VoidCallback onTap;
  final double height;
  const ListButton({required this.label, required this.icon, required this.onTap, this.height = 56, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A navigation entry in the look: its wash and the remote's mark, where the
    // list tile it was took only a faint wash.
    return LookButton(
      role: LookRole.nav,
      onTap: onTap,
      height: null,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height - 10),
        child: Row(
          spacing: 15,
          children: [
            Padding(
              padding: const EdgeInsets.all(3),
              child: icon,
            ),
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: Theme.of(context).textTheme.labelLarge?.fontSize),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
