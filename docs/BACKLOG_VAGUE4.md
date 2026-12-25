# Backlog vague 4 (proposition, à arbitrer par luca)

Classé par priorité. Les points marqués **accord** demandent une décision ou une dépense de luca.

## P0 — avant les premiers testeurs
1. **Accord** : avis juridique sur l'hébergement et les données de santé, puis choix de l'hébergeur (Scaleway Paris préparé, voir [DEPLOYMENT.md](DEPLOYMENT.md)). Rien n'est en ligne aujourd'hui.
2. ✅ (accord, vague 5) / brouillon d'AIPD écrit ([AIPD_BROUILLON.md](AIPD_BROUILLON.md)). Consentement explicite et distinct pour les besoins d'accessibilité dans l'accueil (donnée de santé au sens de la CNIL), AIPD, contrat de sous-traitance avec l'hébergeur.
3. Essais réels : téléphone physique (Galaxy A56), TalkBack, Voice Access, contacteur, widget posé sur l'écran d'accueil ([TALKBACK_PROTOCOL.md](TALKBACK_PROTOCOL.md)).
4. Vérifier sur un vrai téléphone la réception des rappels d'échéances de Freedom Admin (programmés depuis la vague 3, testés seulement en tests automatiques).

## P1 — produit
5. Code prêt, accord donné le 25/12 : transports TCL à Lyon. Reste le compte à créer par luca ([TRANSPORTS_LYON.md](TRANSPORTS_LYON.md)).
6. Code prêt, accord donné le 25/12 : notifications push pour Together. Reste le projet Firebase à créer par luca ([NOTIFICATIONS_PUSH.md](NOTIFICATIONS_PUSH.md)). Les échéances restent des rappels locaux, sans Google.
7. Stockage de justificatifs Freedom Admin : seulement après validation juridique et technique (chiffrement de bout en bout, durée de conservation, hébergement).
8. ✅ (vague 5) Copilot : suggestions qui préparent une action (brouillon de déplacement, sortie proposée) toujours confirmées par la personne ; jamais de modification d'un soin prescrit.
9. ✅ (vague 5, non essayé sur téléphone) Widget Android configurable (choix des trois raccourcis) et raccourcis d'application (appui long sur l'icône).
10. ✅ Modération Together : sanctions graduées, recours, règles pour les mineurs ([VAGUE4_MODERATION.md](VAGUE4_MODERATION.md)). Restent : relecture des règles par luca, au moins deux modérateurs, vérification d'âge éventuelle.

## P2 — données et qualité
11. ✅ alerte (vague 5) ; reste la relecture. Relecture semestrielle des sources officielles de Freedom Admin (prochaine : juin 2027) ; alerte quand une page source change.
12. Lyon : enrichir les événements (accessibilité PMR absente de la source) par contribution vérifiée ; davantage de photos Commons.
13. Autres villes : même chaîne (zones.py, import multi-zones), licence et fraîcheur vérifiées par source.
14. iOS : compilation et essais VoiceOver.
15. ✅ en local (vague 5), à refaire chez l'hébergeur choisi. Tests de charge et sauvegardes restaurées pour de vrai (exercice de restauration).
