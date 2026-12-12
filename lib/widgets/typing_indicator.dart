import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

class TypingIndicator extends StatelessWidget {
  final Color? color;
  final double dotSize;
  final double horizontalOffset;

  const TypingIndicator({
    super.key,
    this.color,
    this.dotSize = 7.0,
    this.horizontalOffset = -10.0,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = color ?? Theme.of(context).colorScheme.primary;
    final double width = dotSize * 8.0;
    final double height = dotSize * 5.0;

    return Transform.translate(
      offset: Offset(horizontalOffset, 0),
      child: Lottie.asset(
        'assets/animations/trim.json',
        width: width,
        height: height,
        fit: BoxFit.contain,
        delegates: LottieDelegates(
          values: [
            ValueDelegate.color(
              const ['**'],
              value: activeColor,
            ),
            ValueDelegate.strokeColor(
              const ['**'],
              value: activeColor,
            ),
          ],
        ),
      ),
    );
  }
}