import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Saisie vocale facultative. La reconnaissance est demandée **sur l'appareil** (`onDevice`) :
/// si le téléphone ne sait pas le faire, on l'indique au lieu d'envoyer la voix à un service tiers.
/// Le texte reconnu est placé dans le champ : rien n'est envoyé sans appui sur « Envoyer ».
class VoiceInputButton extends StatefulWidget {
  final ValueChanged<String> onText;
  /// Appelé au début de la dictée (pour conserver le texte déjà saisi).
  final VoidCallback? onStart;
  const VoiceInputButton({super.key, required this.onText, this.onStart});
  @override
  State<VoiceInputButton> createState() => _VoiceInputButtonState();
}

class _VoiceInputButtonState extends State<VoiceInputButton> {
  final _speech = SpeechToText();
  bool _ready = false;
  bool _listening = false;

  String _explain(String code) => switch (code) {
        'error_language_unavailable' || 'error_language_not_supported' =>
          'La reconnaissance vocale en français sur l’appareil n’est pas installée. Téléchargez la langue « Français » hors connexion dans les réglages vocaux du téléphone.',
        'error_permission' || 'error_insufficient_permissions' => 'Autorisez le micro pour UNLIMITED dans les réglages du téléphone.',
        'error_no_match' || 'error_speech_timeout' => 'Je n’ai rien entendu. Réessayez.',
        _ => 'Saisie vocale indisponible sur cet appareil ($code). Vous pouvez écrire votre message.',
      };

  Future<void> _toggle() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    try {
      if (!_ready) {
        _ready = await _speech.initialize(
          onError: (SpeechRecognitionError e) {
            if (!mounted) return;
            setState(() => _listening = false);
            showMessage(context, _explain(e.errorMsg));
          },
          onStatus: (s) {
            if (mounted && (s == 'done' || s == 'notListening')) setState(() => _listening = false);
          },
        );
      }
      if (!_ready) {
        if (mounted) showMessage(context, 'Saisie vocale indisponible sur cet appareil. Vous pouvez écrire votre message.');
        return;
      }
      if (!mounted) return;
      widget.onStart?.call();
      setState(() => _listening = true);
      await _speech.listen(
        onResult: (r) => widget.onText(r.recognizedWords),
        listenOptions: SpeechListenOptions(localeId: 'fr_FR', onDevice: true, partialResults: true, cancelOnError: true, listenMode: ListenMode.dictation),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _listening = false);
      showMessage(context, 'Saisie vocale indisponible sur cet appareil. Vous pouvez écrire votre message.');
    }
  }

  @override
  void dispose() {
    if (_listening) _speech.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: _listening ? 'Arrêter la dictée' : 'Dicter un message (reconnaissance sur l’appareil)',
        iconSize: 26,
        style: IconButton.styleFrom(minimumSize: Size.square(context.u.iconTap > kPrimaryTap ? context.u.iconTap : kPrimaryTap)),
        isSelected: _listening,
        onPressed: _toggle,
        icon: Icon(_listening ? Icons.stop_circle_rounded : Icons.mic_rounded),
      );
}
