import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TactileWrapper extends StatefulWidget {
  final VoidCallback? onTap;
  final Widget Function(BuildContext context, bool isActive) builder;
  final Duration minFlashDuration;
  final bool enableHaptics;
  final MouseCursor cursor;

  const TactileWrapper({
    super.key,
    required this.onTap,
    required this.builder,
    this.minFlashDuration = const Duration(milliseconds: 90),
    this.enableHaptics = false,
    this.cursor = SystemMouseCursors.click,
  });

  @override
  State<TactileWrapper> createState() => _TactileWrapperState();
}

class _TactileWrapperState extends State<TactileWrapper> {
  bool _isHovered = false;
  bool _isPressed = false;
  Timer? _releaseTimer;
  DateTime? _pressedAt;

  bool get _isActive => _isHovered || _isPressed;

  void _handleTapDown(TapDownDetails _) {
    if (widget.onTap == null) return;
    _releaseTimer?.cancel();
    _pressedAt = DateTime.now();
    if (!_isPressed) {
      setState(() => _isPressed = true);
    }
  }

  void _handleTapRelease() {
    if (!_isPressed) return;

    final elapsed = _pressedAt != null
        ? DateTime.now().difference(_pressedAt!)
        : widget.minFlashDuration;
    final remaining = widget.minFlashDuration - elapsed;

    if (remaining <= Duration.zero) {
      setState(() => _isPressed = false);
    } else {
      _releaseTimer?.cancel();
      _releaseTimer = Timer(remaining, () {
        if (mounted) setState(() => _isPressed = false);
      });
    }
  }

  @override
  void dispose() {
    _releaseTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDisabled = widget.onTap == null;

    return MouseRegion(
      cursor: isDisabled ? SystemMouseCursors.basic : widget.cursor,
      onEnter: isDisabled ? null : (_) => setState(() => _isHovered = true),
      onExit: isDisabled ? null : (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: isDisabled ? null : _handleTapDown,
        onTapUp: isDisabled ? null : (_) => _handleTapRelease(),
        onTapCancel: isDisabled ? null : _handleTapRelease,
        onTap: isDisabled
            ? null
            : () {
                if (widget.enableHaptics) {
                  HapticFeedback.lightImpact();
                }
                widget.onTap!();
              },
        child: widget.builder(context, !isDisabled && _isActive),
      ),
    );
  }
}