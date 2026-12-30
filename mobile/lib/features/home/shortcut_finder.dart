import '../../seuil.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/services.dart';

import 'return_clock.dart';

typedef Destination = ({String name, String route, String tags, IconData icon});

const destinations = <Destination>[
  (name: 'Calculer mon heure de départ', route: '/return-clock', tags: 'retour rentrer marge partir heure limite transport', icon: Icons.schedule_rounded),
  (name: 'Afficher une phrase d’aide', route: '/say', tags: 'parler communiquer porte montrer voix', icon: Icons.record_voice_over_rounded),
  (name: 'Trouver une sortie maintenant', route: '/ideas/time', tags: 'libre deux heures temps spontanée', icon: Icons.bolt_rounded),
  (name: 'Préparer un plan', route: '/planner', tags: 'concert restaurant sortie organiser', icon: Icons.edit_calendar_rounded),
  (name: 'Gérer une panne', route: '/equipment/breakdown', tags: 'fauteuil équipement dépannage batterie', icon: Icons.build_rounded),
  (name: 'Organiser une aide humaine', route: '/life/help', tags: 'accompagnant auxiliaire assistance', icon: Icons.people_outline_rounded),
  (name: 'Suivre mes demandes PMR', route: '/requests', tags: 'billets concert réservation assistance train', icon: Icons.confirmation_number_outlined),
  (name: 'Mes voyages', route: '/trips', tags: 'week-end séjour vacances', icon: Icons.luggage_outlined),
  (name: 'Comparer des chambres', route: '/rooms', tags: 'hôtel hébergement nuit', icon: Icons.hotel_rounded),
  (name: 'Visiter un logement', route: '/homes', tags: 'appartement maison location', icon: Icons.home_outlined),
  (name: 'Mes équipements', route: '/equipment', tags: 'fauteuil dimensions matériel', icon: Icons.accessible_rounded),
  (name: 'Mes démarches', route: '/admin', tags: 'papiers mdph documents dossier pièces', icon: Icons.folder_open_rounded),
  (name: 'Mes lieux favoris', route: '/favorites', tags: 'enregistrés préférés', icon: Icons.favorite_border_rounded),
  (name: 'Mon pass', route: '/pass', tags: 'QR code besoins partage', icon: Icons.badge_outlined),
  (name: 'Affichage et accessibilité', route: '/profile/display', tags: 'texte taille contraste sombre thème', icon: Icons.contrast_rounded),
  (name: 'Confidentialité', route: '/profile/privacy', tags: 'données sécurité vie privée', icon: Icons.shield_outlined),
  (name: 'Appareils connectés', route: '/profile/sessions', tags: 'sessions déconnexion sécurité', icon: Icons.devices_rounded),
];

String _plain(String value) => value.toLowerCase()
    .replaceAll(RegExp('[éèêë]'), 'e')
    .replaceAll(RegExp('[àâä]'), 'a')
    .replaceAll(RegExp('[îï]'), 'i')
    .replaceAll(RegExp('[ôö]'), 'o')
    .replaceAll(RegExp('[ùûü]'), 'u')
    .replaceAll('ç', 'c')
    .replaceAll(RegExp('[^a-z0-9]+'), ' ').trim();

List<Destination> findActions(String input) {
  final terms = _plain(input).split(' ');
  return destinations.where((item) {
    final words = _plain('${item.name} ${item.tags}');
    return terms.every(words.contains);
  }).toList();
}

class FindButton extends StatelessWidget {
  const FindButton({super.key, this.beta = false});
  final bool beta;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Rechercher une action',
    icon: const Icon(Icons.search_rounded),
    onPressed: () async {
      final result = await showModalBottomSheet<Destination>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (_) => _Finder(beta),
      );
      if (!context.mounted || result == null) return;
      if (result.route == '/return-clock') {
        showReturnClock(context);
      } else {
        context.push(result.route);
      }
    },
  );
}

class _Finder extends StatefulWidget {
  const _Finder(this.beta);
  final bool beta;
  @override
  State<_Finder> createState() => _FinderState();
}

class _FinderState extends State<_Finder> {
  final input = TextEditingController();
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = findActions(input.text).where((item) => !widget.beta || !frozenPath(item.route)).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .93,
        child: SafeArea(
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(16),
            children: [
              Row(children: [
                Expanded(child: Semantics(header: true, child: Text('Que voulez-vous faire ?', style: Theme.of(context).textTheme.titleLarge))),
                const CloseButton(),
              ]),
              const SizedBox(height: 12),
              TextField(
                controller: input,
                inputFormatters: [LengthLimitingTextInputFormatter(96)],
                textInputAction: TextInputAction.search,
                onSubmitted: (value) {
                  final matches = findActions(value).where((item) => !widget.beta || !frozenPath(item.route)).toList();
                  if (matches.length == 1) Navigator.pop(context, matches.single);
                },
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Rechercher une action',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: input.text.isEmpty ? null : IconButton(
                    tooltip: 'Effacer la recherche',
                    onPressed: () => setState(input.clear),
                    icon: const Icon(Icons.clear_rounded),
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              if (input.text.isNotEmpty)
                Semantics(liveRegion: true, child: Text(items.isEmpty
                    ? 'Aucun résultat. Essayez « retour » ou « aide ».'
                    : '${items.length} résultat${items.length == 1 ? '' : 's'}')),
              for (final item in items)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  leading: Icon(item.icon, color: Theme.of(context).colorScheme.primary),
                  title: Text(item.name),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(context, item),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
