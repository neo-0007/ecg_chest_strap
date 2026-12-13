// ============================================================================
// ecg_chart.dart - Standard ECG-paper renderer (custom painter, no chart lib).
//
//   Horizontal: 25 mm/s      -> 1 mm = 0.04 s, 5 mm = 0.20 s
//   Vertical  : 10 mm/mV     -> 1 mm = 0.1 mV, 5 mm = 0.5 mV
//   Grid      : 1 mm minor, 5 mm major (stronger). Grid scrolls WITH the trace
//               because its position is derived from the stream time.
//   Window    : windowSeconds (5 / 10 / 15 s) fills the width.
// ============================================================================
import 'package:flutter/material.dart';

import '../ble/ecg_protocol.dart';
import '../ecg/ecg_buffer.dart';

const double kMmPerSecond = 25.0;
const double kMmPerMillivolt = 10.0;

class EcgChart extends StatelessWidget {
  final EcgPlayback playback;
  final double windowSeconds;
  const EcgChart({super.key, required this.playback, required this.windowSeconds});

  @override
  Widget build(BuildContext context) {
    // Roughly +-2.5 mV of vertical range (50 mm) at the chosen width.
    final aspect = windowSeconds * kMmPerSecond / 50.0;
    return AspectRatio(
      aspectRatio: aspect,
      // RepaintBoundary: only the chart repaints each frame, not the whole page.
      child: RepaintBoundary(
        child: CustomPaint(
          painter: EcgPainter(playback: playback, windowSeconds: windowSeconds),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class EcgPainter extends CustomPainter {
  final EcgPlayback playback;
  final double windowSeconds;

  EcgPainter({required this.playback, required this.windowSeconds})
      : super(repaint: playback); // repaint whenever playback ticks (once per frame)

  // Colours: pink paper, black trace.
  static const _paper = Color(0xFFFFF6F6);
  static const _minor = Color(0xFFF3CACA);
  static const _major = Color(0xFFE29A9A);
  static const _zero = Color(0xFFC25555);
  static const _trace = Color(0xFF111111);
  static const _text = Color(0xFF7A3030);

  static const double _leftPad = 44, _bottomPad = 20, _topPad = 6, _rightPad = 6;

  static final Map<String, TextPainter> _tpCache = {};
  static TextPainter _tp(String s, {double size = 10, FontWeight w = FontWeight.normal}) {
    final key = '$s|$size|${w.index}';
    return _tpCache.putIfAbsent(key, () {
      final tp = TextPainter(
        text: TextSpan(text: s, style: TextStyle(color: _text, fontSize: size, fontWeight: w)),
        textDirection: TextDirection.ltr,
      )..layout();
      return tp;
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTRB(_leftPad, _topPad, size.width - _rightPad, size.height - _bottomPad);
    canvas.drawRect(Offset.zero & size, Paint()..color = _paper);

    final buf = playback.buffer;
    final frac = playback.fraction;

    // Scale: the plot width represents windowSeconds * 25 mm.
    final pxPerMm = plot.width / (windowSeconds * kMmPerSecond);
    final pxPerSec = pxPerMm * kMmPerSecond;
    final pxPerSample = pxPerSec / kEcgSampleRateHz;
    final centerY = plot.top + plot.height / 2; // 0 mV baseline
    // Time (s) at the right edge of the plot, in stream time.
    final tRight = buf.totalPushed == 0 ? 0.0 : (buf.totalPushed - 1 + frac) / kEcgSampleRateHz;

    canvas.save();
    canvas.clipRect(plot);

    final minorPaint = Paint()..color = _minor..strokeWidth = 0.6;
    final majorPaint = Paint()..color = _major..strokeWidth = 1.2;

    // ---- vertical grid lines (scroll with time) ----
    final jMin = ((tRight - windowSeconds) / 0.04).ceil() - 1;
    final jMax = (tRight / 0.04).floor() + 1;
    for (int j = jMin; j <= jMax; j++) {
      final x = plot.right - (tRight - j * 0.04) * pxPerSec;
      if (x < plot.left - 1 || x > plot.right + 1) continue;
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), j % 5 == 0 ? majorPaint : minorPaint);
    }
    // ---- horizontal grid lines (fixed; k = mm above/below baseline) ----
    final kMax = (plot.height / 2 / pxPerMm).floor();
    for (int k = -kMax; k <= kMax; k++) {
      final y = centerY + k * pxPerMm;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), k % 5 == 0 ? majorPaint : minorPaint);
    }
    // ---- 0 mV baseline, clearly identifiable ----
    canvas.drawLine(Offset(plot.left, centerY), Offset(plot.right, centerY),
        Paint()..color = _zero..strokeWidth = 1.6);

    // ---- ECG trace: one continuous polyline, no smoothing, no markers ----
    final n = buf.length;
    if (n > 1) {
      final path = Path();
      bool started = false;
      for (int i = 0; i < n; i++) {
        final x = plot.right - (n - 1 - i + frac) * pxPerSample;
        if (x < plot.left - pxPerSample) continue;
        final y = centerY - buf.at(i) * kMmPerMillivolt * pxPerMm;
        if (!started) {
          path.moveTo(x, y);
          started = true;
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = _trace
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true,
      );
    }
    canvas.restore();

    // ---- frame ----
    canvas.drawRect(plot, Paint()
      ..color = _major
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2);

    // ---- Y axis labels (mV), every 10 mm = 1 mV ----
    for (int k = -kMax; k <= kMax; k++) {
      if (k % 10 != 0) continue;
      final mv = -k / kMmPerMillivolt;
      final label = mv == 0 ? '0 mV' : '${mv > 0 ? '+' : ''}${mv.toStringAsFixed(0)}';
      final tp = _tp(label, w: mv == 0 ? FontWeight.bold : FontWeight.normal);
      tp.paint(canvas, Offset(plot.left - tp.width - 4, centerY + k * pxPerMm - tp.height / 2));
    }
    // ---- X axis labels (seconds), every 1 s = 25 mm (scroll with grid) ----
    final sMin = ((tRight - windowSeconds)).ceil();
    final sMax = tRight.floor();
    for (int s = sMin; s <= sMax; s++) {
      if (s < 0) continue;
      final x = plot.right - (tRight - s) * pxPerSec;
      if (x < plot.left || x > plot.right) continue;
      final tp = _tp('$s');
      tp.paint(canvas, Offset(x - tp.width / 2, plot.bottom + 3));
    }
    _tp('Time (s)').paint(canvas, Offset(plot.right - _tp('Time (s)').width - 4, plot.bottom + 3 + 0));

    // ---- calibration / scale indicator ----
    final cal = _tp('25 mm/s    10 mm/mV', size: 11, w: FontWeight.bold);
    cal.paint(canvas, Offset(plot.right - cal.width - 8, plot.top + 4));
  }

  @override
  bool shouldRepaint(covariant EcgPainter old) => old.windowSeconds != windowSeconds;
}
