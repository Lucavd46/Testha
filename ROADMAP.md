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

## Phase 3
Assistant administratif (MDPH, coffre-fort chiffré) · Études et emploi · Mode inclusive · Partenariats · International.

## Modèle économique (à valider)
Freemium responsable : tout ce qui touche à l'accessibilité reste gratuit. Premium facultatif (personnalisation avancée), offres pour établissements et organisateurs, partenariats associatifs. Jamais de publicité ciblée sur le handicap.
