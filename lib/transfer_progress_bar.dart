import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'transfer_ranges.dart';

class TransferProgressBar extends StatefulWidget {
  const TransferProgressBar({
    super.key,
    required this.bytes,
    required this.total,
    required this.ranges,
  });

  final int? bytes;
  final int total;
  final List<TransferRange>? ranges;

  @override
  State<TransferProgressBar> createState() => _TransferProgressBarState();
}

class _TransferProgressBarState extends State<TransferProgressBar> {
  static Future<ui.FragmentProgram>? _program;
  ui.FragmentShader? _shader;
  bool _requested = false;

  @override
  void initState() {
    super.initState();
    _loadShader();
  }

  @override
  void didUpdateWidget(TransferProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadShader();
  }

  Future<void> _loadShader() async {
    if (_requested || widget.ranges == null) return;
    _requested = true;
    try {
      final program = await (_program ??= ui.FragmentProgram.fromAsset(
        'shaders/transfer_ranges.frag',
      ));
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (error) {
      debugPrint('Transfer progress: using Canvas ($error)');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.bytes;
    if (bytes == null) return const LinearProgressIndicator();
    final ranges = widget.ranges;
    final fraction = widget.total == 0 ? 1.0 : bytes / widget.total;
    if (ranges == null || widget.total == 0) {
      return LinearProgressIndicator(value: fraction);
    }

    final colors = Theme.of(context).colorScheme;
    final theme = ProgressIndicatorTheme.of(context);
    return Semantics(
      value: '${(fraction * 100).round()}%',
      child: RepaintBoundary(
        child: SizedBox(
          width: double.infinity,
          height: theme.linearMinHeight ?? 4,
          child: CustomPaint(
            painter: _RangePainter(
              ranges,
              widget.total,
              theme.linearTrackColor ?? colors.surfaceContainerHighest,
              theme.color ?? colors.primary,
              1 / MediaQuery.devicePixelRatioOf(context),
              Directionality.of(context),
              ranges.length <= 16 ? _shader : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _RangePainter extends CustomPainter {
  const _RangePainter(
    this.ranges,
    this.total,
    this.track,
    this.done,
    this.pixel,
    this.direction,
    this.shader,
  );

  final List<TransferRange> ranges;
  final int total;
  final Color track, done;
  final double pixel;
  final TextDirection direction;
  final ui.FragmentShader? shader;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final bounds = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.height / 2),
    );
    final paint = Paint();
    final effect = shader;
    if (effect != null) {
      _color(effect, 0, track);
      _color(effect, 4, done);
      effect
        ..setFloat(8, pixel)
        ..setFloat(9, ranges.length.toDouble());
    } else {
      // Paint every interval even when the shader's uniform array is too small.
      canvas.save();
      canvas.clipRRect(bounds);
      canvas.drawRect(rect, paint..color = track);
      paint.color = done;
    }

    final scale = size.width / total;
    final rtl = direction == TextDirection.rtl;
    for (var i = 0; i < ranges.length; i++) {
      final r = ranges[i];
      final left = (rtl ? total - r.endExclusive : r.start) * scale;
      final right = (rtl ? total - r.start : r.endExclusive) * scale;
      if (effect == null) {
        canvas.drawRect(Rect.fromLTRB(left, 0, right, size.height), paint);
      } else {
        effect
          ..setFloat(10 + i * 2, left)
          ..setFloat(11 + i * 2, right);
      }
    }
    if (effect == null) {
      canvas.restore();
    } else {
      canvas.drawRRect(bounds, paint..shader = effect);
    }
  }

  static void _color(ui.FragmentShader shader, int index, Color color) {
    shader
      ..setFloat(index, color.r * color.a)
      ..setFloat(index + 1, color.g * color.a)
      ..setFloat(index + 2, color.b * color.a)
      ..setFloat(index + 3, color.a);
  }

  @override
  bool shouldRepaint(_RangePainter old) =>
      ranges != old.ranges ||
      total != old.total ||
      track != old.track ||
      done != old.done ||
      pixel != old.pixel ||
      direction != old.direction ||
      shader != old.shader;
}
