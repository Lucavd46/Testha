import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/launch/app_info.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../auth/your_data_screen.dart' show MissingField, ProvisionalNotice;

const _missing = 'À compléter avant l’ouverture de la bêta';

/// Sources et licences recopiées de DATA_SOURCES.md (à tenir à jour ensemble).
const _sources = [
  (name: 'Acceslibre', what: 'Lieux et accessibilité déclarée. Ministère de la Transition écologique, données téléchargées sur acceslibre.beta.gouv.fr.', licence: 'Licence Ouverte / Etalab 2.0', url: 'https://acceslibre.beta.gouv.fr'),
  (name: 'OpenStreetMap', what: 'Lieux, accessibilité déclarée et arrêts. © les contributeurs d’OpenStreetMap.', licence: 'ODbL 1.0', url: 'https://www.openstreetmap.org/copyright'),
  (name: 'OpenFreeMap', what: 'Fond de carte, à partir des données OpenStreetMap.', licence: 'Données : ODbL 1.0', url: 'https://openfreemap.org'),
  (name: 'Wikimedia Commons', what: 'Photos de lieux. L’auteur et la licence sont écrits sur chaque photo.', licence: 'Propre à chaque photo', url: 'https://commons.wikimedia.org'),
  (name: 'DATAtourisme', what: 'Concerts et sorties.', licence: 'Licence Ouverte / Etalab 2.0', url: 'https://www.datatourisme.fr'),
  (name: 'Réseau STAN (Grand Nancy)', what: 'Horaires théoriques des bus et des trams, publiés sur transport.data.gouv.fr.', licence: 'Licence Ouverte 2.0', url: 'https://transport.data.gouv.fr'),
];

/// « Mentions et licences » : qui édite l'application (à compléter), d'où viennent les données, licences des logiciels.
class LegalScreen extends ConsumerWidget {
  const LegalScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final version = ref.watch(appInfoProvider).value?.app;
    return Scaffold(
      appBar: AppBar(title: const Text('Mentions et licences')),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
        const ProvisionalNotice('Page provisoire, pas encore relue par un juriste.'),
        const SectionHeader('Mentions légales'),
        const GlassCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MissingField('Éditeur de l’application', _missing),
            MissingField('Directeur de la publication', _missing),
            MissingField('Hébergeur', _missing),
            MissingField('Contact', _missing),
          ]),
        ),
        const SectionHeader('D’où viennent les données'),
        Text('Les informations d’accès sont déclarées par ces sources. Elles peuvent être anciennes ou fausses.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        for (final s in _sources)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: GlassCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.name, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: Space.xs),
                Text(s.what),
                const SizedBox(height: Space.xs),
                Text('Licence : ${s.licence}', style: TextStyle(color: p.muted)),
                TextButton.icon(
                  onPressed: () async {
                    if (!await launchUrl(Uri.parse(s.url), mode: LaunchMode.externalApplication) && context.mounted) showMessage(context, 'Impossible d’ouvrir ${s.url}');
                  },
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: actionLabel('Voir le site', s.name),
                ),
              ]),
            ),
          ),
        const SectionHeader('Logiciels'),
        Text('UNLIMITED utilise des logiciels libres. Leurs auteurs et leurs licences sont listés ici.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(
          onPressed: () => showLicensePage(context: context, applicationName: 'UNLIMITED', applicationVersion: version),
          icon: const Icon(Icons.article_rounded),
          label: const Text('Licences des logiciels'),
        ),
      ]),
    );
  }
}
