import 'package:flutter/widgets.dart';

/// Clips to the box grown by [room]: what overflows the box is still cut,
/// but not the focus mark of a control at its edge. The look grows a focused
/// button by up to 4 pixels a side, and a clip fitted to the box exactly cut
/// the grown mark straight off in a square - the left of the subtitles
/// button in the player bar, the top of the bottom bar's entries.
class FocusMarkClip extends StatelessWidget {
  const FocusMarkClip({required this.child, this.room = const EdgeInsets.all(focusMarkRoom), super.key});

  /// The most a focus mark reaches past its control.
  static const double focusMarkRoom = 6;

  final EdgeInsets room;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(clipper: _RoomClipper(room), child: child);
}

class _RoomClipper extends CustomClipper<Rect> {
  const _RoomClipper(this.room);

  final EdgeInsets room;

  @override
  Rect getClip(Size size) => room.inflateRect(Offset.zero & size);

  @override
  bool shouldReclip(_RoomClipper oldClipper) => oldClipper.room != room;
}
