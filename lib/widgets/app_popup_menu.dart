import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

Future<T?> showAppPopupMenu<T>({
  required BuildContext context,
  required BuildContext anchorContext,
  required List<PopupMenuEntry<T>> items,
  double borderRadius = 12,
  double borderWidth = 1,
  BoxConstraints? constraints,
}) {
  final colors = context.colors;
  final renderBox = anchorContext.findRenderObject() as RenderBox;
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;

  final target = Rect.fromPoints(
    renderBox.localToGlobal(Offset.zero, ancestor: overlay),
    renderBox.localToGlobal(renderBox.size.bottomRight(Offset.zero), ancestor: overlay),
  );

  return showMenu<T>(
    context: context,
    color: colors.card,
    elevation: 0,
    constraints: constraints,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(borderRadius),
      side: BorderSide(
        color: colors.cardLight.withValues(alpha: 0.9),
        width: borderWidth,
      ),
    ),
    position: RelativeRect.fromRect(target, Offset.zero & overlay.size),
    items: items,
  );
}