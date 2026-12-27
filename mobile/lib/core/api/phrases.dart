/// Phrases à montrer ou à faire lire (/phrases). La copie du téléphone fait foi ; le serveur garde une sauvegarde.
library;

import 'outing_check.dart' show Json;

/// `home` : affichée sur l'accueil. `hidden` : son texte n'y est pas écrit, seulement son titre.
class Phrase {
  final String id, text;
  final String? label;
  final bool home, hidden;
  const Phrase({required this.id, required this.text, this.label, this.home = false, this.hidden = false});
  Phrase.fromJson(Json j) : id = j['id'] as String, text = j['text'] as String, label = j['label'] as String?, home = j['home'] as bool, hidden = j['hidden'] as bool? ?? false;
  Json toJson() => {'id': id, 'text': text, 'label': label, 'home': home, 'hidden': hidden};
  Phrase copyWith({bool? home}) => Phrase(id: id, text: text, label: label, home: home ?? this.home, hidden: hidden);
}

/// off : silencieux. ask : lue sur demande. auto : lue dès l'affichage.
enum VoiceMode { off, ask, auto }

class PhraseBoard {
  final VoiceMode voice;
  final List<Phrase> phrases;
  const PhraseBoard({this.voice = VoiceMode.ask, required this.phrases});
  PhraseBoard.fromJson(Json j) : voice = VoiceMode.values.asNameMap()[j['voice']] ?? VoiceMode.ask, phrases = [for (final p in j['phrases'] as List) Phrase.fromJson((p as Map).cast())];
  Json toJson() => {'voice': voice.name, 'phrases': [for (final p in phrases) p.toJson()]};
  PhraseBoard copyWith({VoiceMode? voice, List<Phrase>? phrases}) => PhraseBoard(voice: voice ?? this.voice, phrases: phrases ?? this.phrases);
  List<Phrase> get home => [for (final p in phrases) if (p.home) p];

  /// Proposées au départ. Rien n'est enregistré tant que la personne ne change rien.
  static const starter = PhraseBoard(phrases: [
    Phrase(id: 'door', text: 'Pouvez-vous ouvrir la porte ?'),
    Phrase(id: 'time', text: 'Laissez-moi le temps de répondre'),
    Phrase(id: 'reach', text: 'Pouvez-vous attraper quelque chose pour moi ?'),
    Phrase(id: 'show', text: 'Pouvez-vous me montrer l’entrée sans marche ?'),
  ]);
}

typedef SavedPhrases = ({int version, PhraseBoard? board});
SavedPhrases savedPhrases(Json j) => (version: j['version'] as int, board: j['board'] == null ? null : PhraseBoard.fromJson((j['board'] as Map).cast()));
