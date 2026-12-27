import 'package:flutter/material.dart';

/// Libellés français des valeurs de l'API.
const categoryLabels = {
  'BAR': 'Bar',
  'NIGHTCLUB': 'Club',
  'RESTAURANT': 'Restaurant',
  'CONCERT_VENUE': 'Salle de concert',
  'FESTIVAL': 'Festival',
  'CINEMA': 'Cinéma',
  'SHOP': 'Commerce',
  'HOTEL': 'Hôtel',
  'SPORT': 'Sport',
  'TOILET': 'Toilettes accessibles',
  'MUSEUM': 'Musée',
  'OTHER': 'Autre',
};

const categoryIcons = {
  'BAR': Icons.local_bar_rounded,
  'NIGHTCLUB': Icons.nightlife_rounded,
  'RESTAURANT': Icons.restaurant_rounded,
  'CONCERT_VENUE': Icons.music_note_rounded,
  'FESTIVAL': Icons.festival_rounded,
  'CINEMA': Icons.movie_rounded,
  'SHOP': Icons.shopping_bag_rounded,
  'HOTEL': Icons.hotel_rounded,
  'SPORT': Icons.sports_basketball_rounded,
  'TOILET': Icons.wc_rounded,
  'MUSEUM': Icons.museum_rounded,
  'OTHER': Icons.place_rounded,
};

const eventCategoryLabels = {
  'APPOINTMENT': 'Rendez-vous',
  'STUDY': 'Études',
  'WORK': 'Travail',
  'HUMAN_AID': 'Aide humaine',
  'CARE': 'Soins',
  'PERSONAL': 'Perso',
  'OUTING': 'Sortie',
  'TRANSPORT': 'Transport',
  'ROUTINE': 'Routine',
};

const eventCategoryIcons = {
  'APPOINTMENT': Icons.event_rounded,
  'STUDY': Icons.school_rounded,
  'WORK': Icons.work_rounded,
  'HUMAN_AID': Icons.handshake_rounded,
  'CARE': Icons.spa_rounded,
  'PERSONAL': Icons.person_rounded,
  'OUTING': Icons.celebration_rounded,
  'TRANSPORT': Icons.directions_bus_rounded,
  'ROUTINE': Icons.repeat_rounded,
};

const accessNeedLabels = {
  'step_free_entrance': 'Entrée sans marche',
  'accessible_toilet': 'Toilettes adaptées',
  'elevator': 'Ascenseur',
  'wide_door': 'Portes larges',
  'pmr_parking': 'Stationnement PMR',
  'pmr_seating': 'Places PMR (concerts, cinéma…)',
  'quiet_space': 'Espace calme',
  'rest_seating': 'Assises pour se reposer',
  'companion_allowed': 'Venir avec un·e accompagnant·e',
};

const mobilityLabels = {
  'manual_wheelchair': 'Fauteuil manuel',
  'electric_wheelchair': 'Fauteuil électrique',
  'scooter': 'Scooter',
  'walking_aid': 'Aide à la marche',
  'walking': 'À pied',
  'other': 'Autre',
};

const transportLabels = {
  'public_transport': 'Transports en commun',
  'adapted_transport': 'Transport adapté',
  'taxi': 'Taxi',
  'car': 'Voiture',
  'walking': 'À pied / en fauteuil',
  'driven_by_relative': 'Un proche me conduit',
};

const interestOptions = ['concerts', 'restaurants', 'bars', 'vie nocturne', 'cinema', 'culture', 'sport', 'shopping', 'voyage'];
const interestLabels = {
  'concerts': 'Concerts',
  'restaurants': 'Restaurants',
  'bars': 'Bars',
  'vie nocturne': 'Vie nocturne',
  'cinema': 'Cinéma',
  'culture': 'Culture',
  'sport': 'Sport',
  'shopping': 'Shopping',
  'voyage': 'Voyage',
};

const reportTypeLabels = {
  'INACCURATE_INFO': 'Information inexacte',
  'OBSTACLE': 'Obstacle',
  'ELEVATOR_OUT_OF_ORDER': 'Ascenseur en panne',
  'WORKS': 'Travaux',
  'CLOSED': 'Lieu fermé',
  'OTHER': 'Autre',
};

const accessLevelLabels = {
  'verified_accessible': 'Accessibilité vérifiée',
  'declared_accessible': 'Accessibilité déclarée',
  'partial': 'Accessibilité partielle',
  'not_accessible': 'Non accessible',
  'unknown': 'Accessibilité inconnue',
};

const weekdayShort = ['Dim', 'Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam'];
const weekdayLong = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi'];

String two(int n) => n.toString().padLeft(2, '0');
String hm(DateTime d) => '${two(d.hour)}:${two(d.minute)}';
String dayLabel(DateTime d) {
  const months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
  return '${weekdayLong[d.weekday % 7]} ${d.day} ${months[d.month - 1]}';
}

/// Première lettre en majuscule, pour commencer une ligne.
String cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
