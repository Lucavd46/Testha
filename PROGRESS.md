# Avancement

_Dernière mise à jour : 19 décembre 2026_

## Fait (MVP Phase 1)
- [x] Analyse du besoin, différenciateur retenu : **Freedom Planner**
- [x] Architecture (API modulaire + app Flutter), design system, backlog Phase 1
- [x] Backend : auth, profil fonctionnel chiffré, lieux, avis, signalements, contributions, favoris, planning, conflits, Freedom Planner, assistant, tableau de bord, export et suppression RGPD
- [x] Base PostgreSQL, migration initiale, données de démonstration fictives identifiées
- [x] App Flutter : connexion, inscription, onboarding, accueil personnalisable, Explorer (liste + carte), fiche lieu, avis/signalements, Freedom Planner, assistant, planning, profil, affichage, confidentialité, favoris
- [x] Tests : 72 backend, 35 Flutter, bout en bout web ↔ API
- [x] APK Android de test compilé
- [x] Dockerfile, docker-compose, CI GitHub Actions
- [x] Documentation

## V2 — en cours (branche `claude/unlimited-v2`)
- [x] Baseline avant modifications : 72/72 backend, 35/35 Flutter
- [x] Test réel de `docker compose` (API + PostgreSQL, seed, connexion démo)
- [x] P0 : 19 corrections d'audit avec tests de non-régression, détail dans [AUDIT_FIXES.md](AUDIT_FIXES.md) — backend 104/104, Flutter 37/37
- [x] Émulateur Android en CI (installation, parcours, captures dont la carte)
- [x] P1 (détail dans [P1_CHANGES.md](P1_CHANGES.md)) :
  - Freedom Score ;
  - modération ;
  - fuseaux horaires et créneaux ;
  - export RGPD complet ;
  - plans expirés refusés ;
  - checklist persistante ;
  - données réelles Nancy / Vandœuvre ([DATA_SOURCES.md](DATA_SOURCES.md)) ;
  - refonte UX/UI « Horizon » avec mode sombre ;
  - E2E étendu (validation, annulation) ;
  - APK ARM64.
- [ ] P1 restant :
  - guides de lancement et de déploiement (Copilot à outils typés, OpenAPI, modération et fuseau horaire : faits en Phase 2).

## Phase 2 « Freedom Intelligence » — livrée sur la branche (non fusionnée)
- [x] Agent 1 : données fictives exclues, concurrence, OpenAPI, modération, sessions, consentements, fuseau, besoins indispensables
- [x] Agent 2 : Copilot à outils typés, local par défaut, historique, voix sur l'appareil
- [x] Agent 3 : Freedom Night (événements réels DATAtourisme, fiches, favoris, « Organiser ma sortie »)
- [x] Agent 4 : Freedom Move (horaires STAN réels, accessibilité confirmée ou non, heure de retour, obstacles, imprévus)
- [x] Agent 5 : Horizon 2.0 (tableau de bord, pagination, carte regroupée et sombre, icône originale)
- [x] Agent 6 : tests backend, Flutter et E2E étendus, APK ARM64
- Détail et limites : [P2_CHANGES.md](P2_CHANGES.md)

## Phase 3 — lot 1 livré sur la branche (non fusionné)
- [x] Freedom Life (backend, app, rappels locaux, hors ligne, Copilot)
- [x] Freedom Pass (carte, QR temporaire, révocation, pages publiques)
- [x] Tests backend, Flutter et E2E Android étendus, APK ARM64
- [ ] Freedom Together, Freedom Admin, Horizon 3.0, Lyon : en attente de validation des parcours Life/Pass
- Détail : [P3_CHANGES.md](P3_CHANGES.md)

## Freedom Together (Codex PR #6 à #9, puis PR #10)
- [x] Échec Android E2E de la PR #9 corrigé
- [x] V4 : discussion de groupe, non lus, notifications locales, sondages, organisation, trajets, partage choisi
- [x] Interface Together modernisée
- [ ] Validation par luca, essais TalkBack et téléphone physique
- Détail : [docs/FREEDOM_TOGETHER_V4.md](docs/FREEDOM_TOGETHER_V4.md)

## Vague 4 (à partir du 25/12/2026)
- [x] Modération Together : mesures graduées, réexamen, règles, 15 ans minimum, séparation mineurs et adultes
- [x] Audit automatique des noms et du focus, défauts corrigés
- [ ] Relecture des règles par luca, essais TalkBack et téléphone physique
- Détail : [docs/VAGUE4_MODERATION.md](docs/VAGUE4_MODERATION.md)

## Bêta privée et feuille de route F8 à F30 (26 et 27/12/2026)
- [x] Bêta privée : [docs/VAGUE8_BETA_PRIVEE.md](docs/VAGUE8_BETA_PRIVEE.md)
- [x] F8 à F30 développées ; état exact par vague : [docs/CONTINUITE.md](docs/CONTINUITE.md) ; preuve par exigence : [docs/MATRICE_F30.md](docs/MATRICE_F30.md)
- [ ] Téléphone réel, TalkBack, contacteur, avis juridique, deux modérateurs, hébergement : [docs/CHECKLIST_LANCEMENT.md](docs/CHECKLIST_LANCEMENT.md)

## À faire ensuite (priorité)
1. Installer l'APK sur un appareil, tester avec TalkBack et un contacteur.
2. Tests utilisateurs avec des personnes concernées.
3. Exécuter le protocole TalkBack sur Galaxy A56 ([docs/TALKBACK_PROTOCOL.md](docs/TALKBACK_PROTOCOL.md)). Étendre les données réelles à Lyon.
4. Analyse juridique des données potentiellement de santé (AIPD, HDS).
5. Notifications, OpenAgenda (clé à décider), temps réel transports si publié.

## Décisions en attente de validation
- Hébergement (France / UE, HDS ou non) et budget associé.
- Choix d'un fournisseur IA externe éventuel (et accord de traitement des données).
- ODbL : publier la base dérivée d'OSM sous ODbL, ou ne pas exposer l'API publiquement (voir [DATA_SOURCES.md](DATA_SOURCES.md)). Les tags d'accessibilité OSM des arrêts STAN sont maintenant utilisés aussi.
- OpenAgenda : créer une clé de compte (ou non) pour élargir l'agenda des sorties.
