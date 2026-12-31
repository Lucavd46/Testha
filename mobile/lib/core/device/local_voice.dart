import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Lecture à voix haute par le téléphone lui-même. Une voix qui demande le réseau n'est jamais choisie :
/// le texte lu ne quitte pas l'appareil.
abstract class LocalVoice {
  /// false : aucune voix française sur ce téléphone, ou moteur vocal absent.
  Future<bool> available();
  Future<bool> speak(String text);
  Future<void> stop();
}

class DeviceVoice implements LocalVoice {
  FlutterTts? _tts;
  bool? _ready;
  static const _patience = Duration(seconds: 3);

  @override
  Future<bool> available() async {
    if (_ready == true) return true;
    try {
      final tts = _tts ??= FlutterTts();
      final voices = [for (final v in (await tts.getVoices.timeout(_patience) as List? ?? const [])) (v as Map).cast<Object?, Object?>()];
      final local = voices.where((v) => '${v['locale']}'.toLowerCase().startsWith('fr') && '${v['network_required'] ?? '0'}' != '1').toList();
      if (local.isEmpty) return _ready = false;
      final v = local.firstWhere((v) => '${v['locale']}'.toLowerCase().endsWith('fr'), orElse: () => local.first);
      await tts.setVoice({'name': '${v['name']}', 'locale': '${v['locale']}'}).timeout(_patience);
      return _ready = true;
    } catch (_) {
      // Moteur absent, bloqué ou plateforme sans voix : l'écran suffit.
      return _ready = false;
    }
  }

  @override
  Future<bool> speak(String text) async {
    if (!await available()) return false;
    try {
      await _tts!.stop();
      return await _tts!.speak(text).timeout(_patience, onTimeout: () => 1) != 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _tts?.stop();
    } catch (_) {}
  }
}

final localVoiceProvider = Provider<LocalVoice>((ref) => DeviceVoice());
