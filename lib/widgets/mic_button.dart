import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../services/voice_input/spoken_number.dart';
import '../services/voice_input/voice_input_service.dart';

/// A microphone button: the person says a number or a word instead of typing.
///
/// Give [onNumber] for quantity and price fields ("lima ka sako" -> 5) or
/// [onText] for search fields. Nothing is changed when nothing was understood.
class MicButton extends StatefulWidget {
  const MicButton({super.key, this.onNumber, this.onText, this.size = 56})
      : assert(onNumber != null || onText != null);

  final ValueChanged<double>? onNumber;
  final ValueChanged<String>? onText;
  final double size;

  @override
  State<MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<MicButton> {
  bool _listening = false;
  String _lastWords = '';
  bool _deliveredFinal = false;

  Future<void> _toggle() async {
    final recognizer = speechRecognizer;
    if (_listening) {
      await recognizer.stop();
      if (mounted) setState(() => _listening = false);
      if (!_deliveredFinal && _lastWords.trim().isNotEmpty) {
        _deliveredFinal = true;
        _deliver(_lastWords);
      }
      return;
    }
    final ready = await recognizer.initialize();
    if (!mounted) return;
    if (!ready) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(l10n.voiceInputUnavailable)));
      return;
    }
    _lastWords = '';
    _deliveredFinal = false;
    setState(() => _listening = true);
    await recognizer.listen(
      localeId: currentRecognizerLocale,
      onResult: (words, isFinal) {
        if (words.trim().isNotEmpty) {
          _lastWords = words.trim();
          // For search/text fields, stream partial results live so web
          // browsers that skip finalResult still populate the field.
          if (widget.onText != null && !isFinal) {
            widget.onText!(_lastWords);
          }
        }
        if (!isFinal) return;
        _deliveredFinal = true;
        if (mounted) setState(() => _listening = false);
        _deliver(_lastWords);
      },
      onDone: () {
        if (!mounted) return;
        if (_listening) setState(() => _listening = false);
        if (!_deliveredFinal && _lastWords.trim().isNotEmpty) {
          _deliveredFinal = true;
          _deliver(_lastWords);
        }
      },
    );
  }

  void _deliver(String words) {
    if (widget.onNumber != null) {
      final n = parseSpokenNumber(words);
      if (n != null) {
        widget.onNumber!(n);
      } else if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(l10n.voiceNumberNotHeard)));
      }
      return;
    }
    if (words.trim().isNotEmpty) widget.onText!(words.trim());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: _listening ? l10n.voiceListening : l10n.voiceSpeak,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: IconButton.filled(
          key: const ValueKey('mic-button'),
          style: IconButton.styleFrom(
            backgroundColor: _listening ? scheme.error : scheme.primary,
            foregroundColor: _listening ? scheme.onError : scheme.onPrimary,
          ),
          iconSize: widget.size * 0.5,
          tooltip: _listening ? l10n.voiceListening : l10n.voiceSpeak,
          icon: Icon(_listening ? Icons.mic_rounded : Icons.mic_none_rounded),
          onPressed: _toggle,
        ),
      ),
    );
  }
}
