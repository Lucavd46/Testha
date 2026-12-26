# Vague 8 : bêta privée

Point de départ : `40e4fb7` (PR #15 fusionnée). Serveur relancé avant tout changement : 388/388.

## Audit de départ

**P0** : empêche d'inviter le premier testeur. **P1** : gêne sérieuse pendant la bêta. **P2** : amélioration.

| N° | Priorité | Constat | Origine |
|---|---|---|---|
| A1 | P0 | L'inscription fait accepter une politique que l'application ne montre pas | E4, M15 |
| A2 | P0 | Aucun âge demandé à l'inscription | E5 |
| A3 | P0 | Le retrait d'un accord efface la preuve qu'il avait été donné | E6 |
| A4 | P0 | Marche maximale, préparation, arrêt habituel et heure de retour ne sont ni couverts ni effacés | E7 |
| A5 | P0 | Un seul code d'invitation pour tout le monde : impossible d'en couper un sans couper tous les autres | code |
| A6 | P0 | Mot de passe oublié : le compte est perdu, sans export ni suppression possible | E13 |
| A7 | P0 | Aucun moyen de signaler un bug ou un obstacle depuis l'application | code |
| A8 | P0 | Avis juridique, hébergeur, responsable et contact, deux modérateurs, essais sur téléphone et TalkBack | hors code |
| A9 | P1 | L'export passe par le presse-papiers et montre l'identifiant interne du modérateur | E14, M16 |
| A10 | P1 | Avis et descriptions de signalement visibles avant relecture | E19 |
| A11 | P1 | L'auteur d'un signalement ne sait jamais qu'il a été traité ; motif facultatif dans l'API | E10 |
| A12 | P1 | Un plan mélange vérifié, incertain, manquant et obstacle dans le même texte | code |
| A13 | P1 | Transport, aide ou lieu indisponible : rien ne propose de solution de repli | code |
| A14 | P1 | Accueil : longue liste, « Aujourd'hui » et « Résumé » se répètent, rien sur ce qu'il reste à confirmer | audit v7 |
| A15 | P1 | Together : décisions du groupe dispersées, invitations envoyées peu visibles | code |
| A16 | P1 | Sessions et liens expirés jamais effacés de la base | E12 |
| A17 | P1 | Aucun parcours joué sur deux téléphones en même temps | tests |
| A18 | P1 | Coupure réseau et session expirée : jamais jouées sur émulateur | tests |
| A19 | P2 | Libellés abrégés à 200 %, « (s) » restants, titre du plan répété | audit v7 |
| A20 | P2 | Réexamens et files de lieux sans prise en charge | vague 7 |
| A21 | P2 | Mentions et licences absentes de l'application | E20 |
