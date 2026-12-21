# Reprise Codex — fiabilisation de la bêta

Base : `claude/project-thread-92j9io` (`701f242307b0bf017f70e3d98b89199b8cfe96da`), descendante de l'intégration PR #5.
Ce lot ne déploie aucun serveur et ne fusionne aucune branche.

## Correctifs

- En cas d'erreur de connexion ou de passerelle, les nouvelles tentatives automatiques sont limitées aux lectures. Une action d'écriture (inscription, plan, mise à jour, suppression, etc.) peut déjà avoir été traitée lorsque sa réponse manque.
- Les messages réseau distinguent une réponse manquante d'un échec certain et invitent à vérifier le résultat avant une nouvelle action.
- Le renouvellement des jetons conserve la session locale durant les pannes temporaires et les conflits de rotation 409. Seul un refus explicite `invalid_refresh` efface les jetons. Il reste possible qu'une rotation ait abouti sans que le client ait reçu le nouveau jeton : une reconnexion peut alors être nécessaire.
- Inscription : consigne de mot de passe multiligne, affichage/masquage, correction de la configuration du serveur dans les APK de développement, prévention des soumissions concurrentes et libération des contrôleurs. Le bandeau réseau s'adapte aux écrans étroits.

## Validation

Tests de régression ajoutés dans `mobile/test/network_test.dart` : lecture rejouée, mutations jamais rejouées sur les erreurs réseau testées, renouvellement réussi ou refusé, conservation de la session sur 503/409, inscription à 320 dp et texte 200 %.
La compilation, Flutter analyze, les tests et l'émulateur doivent être confirmés par la CI GitHub ; Flutter n'était pas disponible dans l'environnement de reprise. Aucun test sur un téléphone physique ni avec TalkBack n'a été exécuté.

## Suite proposée

1. Vérifier la CI et le parcours d'inscription sur un Galaxy A56, puis configurer une API de bêta HTTPS joignable (sur décision du propriétaire).
2. Valider Freedom Life / Freedom Pass avec TalkBack, contrôle des partages et données pilotes sourcées.
3. Freedom Together : profils publics facultatifs, invitations entre utilisateurs, blocage et signalement, puis groupes et sorties partagées. Ne pas exposer les besoins d'accessibilité ou routines par défaut.
4. Freedom Admin : sources officielles, datées, aucune recommandation médicale ou garantie de droit. Ensuite Horizon 3.0 et Lyon avec données vérifiables.

Aucun paiement, déploiement ou publication publique n'est engagé.
