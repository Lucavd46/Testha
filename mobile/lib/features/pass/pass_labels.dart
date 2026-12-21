import '../../core/api/life_models.dart';

/// Libellés du Freedom Pass, identiques à ceux du serveur (aperçu, lien public et carte hors ligne).
const passMobility = {
  'manual_wheelchair': 'Je me déplace en fauteuil roulant manuel',
  'electric_wheelchair': 'Je me déplace en fauteuil roulant électrique',
  'scooter': 'Je me déplace en scooter de mobilité',
  'walking_aid': 'Je marche avec une aide (canne, déambulateur…)',
  'walking': 'Je marche, avec des limites de distance ou d’effort',
  'other': 'Autre mode de déplacement',
};
const passAccess = {
  'step_free_entrance': 'Une entrée sans marche',
  'accessible_toilet': 'Des toilettes accessibles',
  'elevator': 'Un ascenseur',
  'wide_door': 'Des portes assez larges',
  'pmr_parking': 'Une place de stationnement PMR',
  'pmr_seating': 'Un emplacement réservé (place PMR)',
  'quiet_space': 'Un espace calme',
  'rest_seating': 'Des sièges pour me reposer',
  'companion_allowed': 'Que mon accompagnant puisse entrer avec moi',
};
const passSupport = {
  'companion_present': 'Je suis accompagné(e) : merci de nous accueillir ensemble',
  'help_with_doors': 'Aide pour ouvrir les portes',
  'help_carrying': 'Aide pour porter mes affaires',
  'help_reading': 'Aide pour lire un document ou un panneau',
  'help_paying': 'Aide pour payer ou utiliser un terminal',
  'guide_in_venue': 'Être guidé(e) dans le lieu',
  'seat_while_waiting': 'Pouvoir m’asseoir en attendant',
  'quiet_waiting_place': 'Attendre dans un endroit calme',
  'priority_queue': 'Accès à une file prioritaire si elle existe',
};
const passComm = {
  'speak_to_me_directly': 'Adressez-vous directement à moi',
  'speak_slowly': 'Parlez lentement et clairement',
  'face_me': 'Placez-vous face à moi quand vous parlez',
  'write_it_down': 'Écrivez si je vous le demande',
  'sign_language': 'Je communique en langue des signes (LSF)',
  'simple_words': 'Utilisez des phrases courtes et des mots simples',
  'give_me_time': 'Laissez-moi le temps de répondre',
  'ask_before_helping': 'Demandez-moi avant de m’aider',
  'no_touch_without_asking': 'Ne touchez ni moi ni mon fauteuil / mon aide sans me demander',
  'visual_support': 'Montrez-moi (images, gestes, plan) si possible',
};
const passSectionTitles = {
  'identity': 'Prénom',
  'mobility': 'Mobilité',
  'access': 'Accessibilité des lieux : j’ai besoin de',
  'support': 'Accompagnement',
  'communication': 'Pour communiquer avec moi',
  'practical': 'Informations pratiques',
};
const passSections = ['identity', 'mobility', 'access', 'support', 'communication', 'practical'];

/// Rendu local (hors ligne) de la carte, même ordre et mêmes phrases que le serveur.
List<PassSection> renderPassLocally(PassContent c, [List<String> sections = passSections]) {
  final out = <PassSection>[];
  for (final k in passSections) {
    if (!sections.contains(k)) continue;
    final lines = switch (k) {
      'identity' => [if (c.firstName != null && c.firstName!.trim().isNotEmpty) c.firstName!.trim()],
      'mobility' => [...c.mobilityModes.map((m) => passMobility[m] ?? m), if (c.mobilityDetails?.trim().isNotEmpty ?? false) c.mobilityDetails!.trim()],
      'access' => [...c.accessNeeds.map((m) => passAccess[m] ?? m), if (c.accessDetails?.trim().isNotEmpty ?? false) c.accessDetails!.trim()],
      'support' => [...c.supportNeeds.map((m) => passSupport[m] ?? m), if (c.supportDetails?.trim().isNotEmpty ?? false) c.supportDetails!.trim()],
      'communication' => [
          ...c.commPrefs.map((m) => passComm[m] ?? m),
          if (c.languages.isNotEmpty) 'Langues : ${c.languages.join(', ')}',
          if (c.commDetails?.trim().isNotEmpty ?? false) c.commDetails!.trim(),
        ],
      _ => [for (final p in c.practical) '${p.label} : ${p.value}'],
    };
    if (lines.isNotEmpty) out.add(PassSection.fromJson({'key': k, 'title': passSectionTitles[k], 'lines': lines}));
  }
  return out;
}

const sensitiveCategoryLabels = {
  'health': 'santé',
  'disability_detail': 'détail de handicap ou de reconnaissance administrative',
  'identifier': 'identifiant ou numéro de dossier',
  'biometric': 'donnée biométrique',
  'justice': 'information judiciaire',
  'religion': 'religion',
  'politics': 'opinion politique',
  'sexuality': 'vie sexuelle',
  'ethnicity': 'origine',
  'union': 'appartenance syndicale',
};
