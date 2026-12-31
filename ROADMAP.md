# Roadmap

## Phase 1 — MVP (ce dépôt)

| Fonction | État |
|---|---|
| Authentification (inscription, connexion, refresh rotatif, déconnexion) | ✅ |
| Onboarding personnalisé (6 étapes facultatives) | ✅ |
| Tableau de bord personnalisable | ✅ |
| Carte des lieux (MapLibre/OSM) + liste accessible | ✅ (carte non testée sur appareil) |
| Fiches de lieux avec statuts vérifié / déclaré / inconnu | ✅ |
| Avis, signalements, contributions communautaires | ✅ |
| Planning personnel, routines, détection de conflits | ✅ |
| Assistant IA (local + adaptateurs fournisseurs) | ✅ (adaptateurs externes non testés) |
| Freedom Planner | ✅ |
| Favoris | ✅ |
| Export et suppression des données | ✅ |

### Prochaines étapes Phase 1+
- Tests utilisateurs avec des personnes concernées (TalkBack, VoiceOver, contacteurs) — **indispensable** avant tout lancement.
- Vraies données de lieux : import OpenStreetMap (tags `wheelchair=*`) et partenariat avec des bases existantes (ex. Acceslibre), avec mention de la source.
- Modération des avis et signalements (back-office).
- Calcul d'itinéraire réel pour le trajet (au lieu de l'estimation fixe).
- Gestion multi-fuseaux.

## Phase 2 « Freedom Intelligence » (19/12/2026, PR #1 non fusionnée)

Détail : [P2_CHANGES.md](P2_CHANGES.md).

| Fonction | État |
|---|---|
| Freedom Copilot : outils typés, contexte, questions, scénarios, historique, voix sur l'appareil | ✅ (voix non testée sur appareil réel) |
| Freedom Night : événements réels DATAtourisme, fiches, favoris, « Organiser ma sortie » | ✅ (aucune info PMR ni billetterie dans la source) |
| Alertes de disponibilité de billets | ❌ volontairement : aucune source vérifiable |
| Freedom Move : horaires STAN réels, accessibilité confirmée ou non, heure de retour, obstacles | ✅ (accessibilité des transports quasi absente des données) |
| OpenAPI, modération mobile, sessions, consentements, fuseau, besoins indispensables | ✅ |
| Horizon 2.0 : tableau de bord, pagination, carte regroupée et sombre, icône | ✅ |

### Ensuite
- Notifications FCM sobres · Communauté (profils, groupes, blocage) · Messagerie.
- OpenAgenda (clé à décider), temps réel STAN (SIRI) si publié, profil piéton ou fauteuil routier auto-hébergé.

## Phase 3 « Freedom Life & Community » (20/12/2026, branche `claude/project-thread-w0u6i1`, non fusionnée)
| Module | État |
|---|---|
| Freedom Life : agenda jour/semaine/mois, routines et exceptions, aides et disponibilités déclarées, conflits et résolution, rappels locaux, ICS, partage sélectif, hors ligne, résumé du jour, Copilot | ✅ lot 1 |
| Freedom Pass : carte de besoins, aperçu, QR temporaire, expiration, révocation | ✅ lot 1 |
| Freedom Together (communauté) | 🚧 V1 à V4 développées (PR #6 à #10, non fusionnées) : profils, amis, messages, groupes, sorties, sondages, trajets, partage choisi. Vague 4 : mesures, réexamen, règles, protection des mineurs. Push à venir. |
| Freedom Admin (démarches, coffre-fort — sans documents médicaux réels avant validation juridique) | ⏸ idem |
| Horizon 3.0 · extension Lyon | ⏸ idem |

Ensuite : études et emploi · mode inclusif · partenariats · international.

## Modèle économique (à valider)
Freemium responsable : tout ce qui touche à l'accessibilité reste gratuit. Premium facultatif (personnalisation avancée), offres pour établissements et organisateurs, partenariats associatifs. Jamais de publicité ciblée sur le handicap.

## Suite : bêta privée, puis F16 à F30

État par vague et prochaine action : `docs/CONTINUITE.md`. Verdict de la bêta et suite proposée après les premiers testeurs : `docs/VAGUE8_BETA_PRIVEE.md`. Conditions avant d'inviter quelqu'un : `docs/CHECKLIST_LANCEMENT.md`.
