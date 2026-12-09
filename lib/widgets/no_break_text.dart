import 'package:flutter/material.dart';

/// A label that never splits a word in the middle ("Orde/rs", "Pr/odukto").
///
/// Wraps between words up to [maxLines]; when its longest word is wider than
/// the box, the text shrinks just enough for that word to fit (never below
/// 70%, so it stays readable for older eyes).
class NoBreakText extends StatelessWidget {
  const NoBreakText(this.text, {super.key, this.style, this.maxLines = 2});

  final String text;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(builder: (context, box) {
      var effective = base;
      if (box.maxWidth.isFinite && box.maxWidth > 0) {
        var widest = 0.0;
        for (final word in text.split(RegExp(r'\s+'))) {
          if (word.isEmpty) continue;
          final painter = TextPainter(
            text: TextSpan(text: word, style: base),
            textDirection: Directionality.of(context),
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          if (painter.width > widest) widest = painter.width;
        }
        if (widest > box.maxWidth) {
          final ratio = (box.maxWidth / widest).clamp(0.7, 1.0);
          effective = base.copyWith(fontSize: (base.fontSize ?? 14) * ratio * 0.98);
        }
      }
      return Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: effective);
    });
  }
}
