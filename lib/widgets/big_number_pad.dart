import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import 'mic_button.dart';

/// The value of a [BigNumberPad]: digits as typed, so "0." and "12.5" can be
/// shown while typing.
class NumberPadValue {
  const NumberPadValue([this.text = '']);
  final String text;

  double? get value => text.isEmpty ? null : double.tryParse(text);

  NumberPadValue press(String key, {required bool allowDecimal, int maxDigits = 7}) {
    if (key == '⌫') {
      return NumberPadValue(text.isEmpty ? '' : text.substring(0, text.length - 1));
    }
    if (key == '.') {
      if (!allowDecimal || text.contains('.')) return this;
      return NumberPadValue(text.isEmpty ? '0.' : '$text.');
    }
    final whole = text.split('.').first;
    if (!text.contains('.') && whole.length >= maxDigits) return this;
    if (text.contains('.') && text.split('.').last.length >= 2) return this; // centavos
    if (text == '0') return NumberPadValue(key);
    return NumberPadValue('$text$key');
  }

  static NumberPadValue fromNumber(double n, {required bool allowDecimal}) {
    if (!allowDecimal || n == n.roundToDouble()) return NumberPadValue(n.round().toString());
    return NumberPadValue(n.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), ''));
  }
}

/// A big on-screen number pad: the main way to enter quantity and price, for
/// people who find the phone keyboard hard. Keys are at least 64 dp, with a
/// microphone to say the number instead.
class BigNumberPad extends StatefulWidget {
  const BigNumberPad({
    super.key,
    required this.onChanged,
    this.initial,
    this.allowDecimal = true,
    this.prefix = '',
    this.suffix = '',
    this.showMic = true,
  });

  final ValueChanged<double?> onChanged;
  final double? initial;
  final bool allowDecimal;

  /// Shown before/after the number, e.g. "₱" and "/ kilo".
  final String prefix;
  final String suffix;
  final bool showMic;

  @override
  State<BigNumberPad> createState() => _BigNumberPadState();
}

class _BigNumberPadState extends State<BigNumberPad> {
  late NumberPadValue _value = widget.initial == null
      ? const NumberPadValue()
      : NumberPadValue.fromNumber(widget.initial!, allowDecimal: widget.allowDecimal);

  void _set(NumberPadValue v) {
    setState(() => _value = v);
    widget.onChanged(v.value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', widget.allowDecimal ? '.' : '', '0', '⌫'];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Container(
                key: const ValueKey('number-pad-display'),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  border: Border.all(color: scheme.outline, width: 2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _value.text.isEmpty ? '${widget.prefix}0${widget.suffix}' : '${widget.prefix}${_value.text}${widget.suffix}',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: _value.text.isEmpty ? scheme.onSurfaceVariant : scheme.onSurface,
                      ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (widget.showMic) ...[
              const SizedBox(width: 12),
              MicButton(
                size: 64,
                onNumber: (n) => _set(NumberPadValue.fromNumber(n, allowDecimal: widget.allowDecimal)),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        for (var row = 0; row < 4; row++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                for (var col = 0; col < 3; col++) ...[
                  if (col > 0) const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 64,
                      child: keys[row * 3 + col].isEmpty
                          ? null
                          : _PadKey(
                              label: keys[row * 3 + col],
                              onTap: () => _set(_value.press(keys[row * 3 + col], allowDecimal: widget.allowDecimal)),
                            ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _PadKey extends StatelessWidget {
  const _PadKey({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isBack = label == '⌫';
    return Semantics(
      button: true,
      label: isBack ? l10n.numberPadDelete : label,
      excludeSemantics: true,
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('pad-$label'),
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox.expand(
            child: Center(
              child: isBack
                  ? Icon(Icons.backspace_outlined, size: 30, color: scheme.onSurface)
                  : Text(label, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            ),
          ),
        ),
      ),
    );
  }
}
