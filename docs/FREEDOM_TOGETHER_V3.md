# Freedom Together V3 — groupes privés

## Parcours
Together → Mes groupes privés → Créer un groupe → Inviter un contact déjà accepté.
Le destinataire voit uniquement le nom du groupe et son organisateur jusqu'à son acceptation explicite. Après acceptation, il voit les pseudos des membres actifs et les sorties actuelles ou passées. Seul l'organisateur invite, retire des membres, propose, annule ou supprime des sorties. Tous les membres actifs, y compris l'organisateur, peuvent répondre, changer d'avis ou retirer leur réponse. Seuls les totaux de réponses et sa propre réponse sont exposés, sans liste nominative des présences. Une réponse n'est ni une réservation ni une garantie d'accessibilité.

## Confidentialité
- Pas de groupe public ni de recherche de groupe. Pas de messagerie de groupe, de notifications push ou de partage de position dans ce lot.
- Seuls le pseudo, l'identifiant social, le nom du groupe et les données de sortie volontairement saisies sont partagés ; ne pas saisir d'adresse personnelle, ni de donnée médicale.
- Transactions sérialisables pour contrôles d'appartenance, blocages et écritures. Au blocage : une invitation en attente est révoquée en priorité ; sinon le bloqueur quitte les groupes communs à moins d'en être propriétaire (le membre bloqué est alors retiré). Retirer un contact révoque les appartenances/invitations dans les groupes dont l'un des deux est organisateur.
- Suppression du profil/compte, du groupe ou de l'appartenance : cascades SQL sur les données concernées, notamment les réponses. Les groupes et sorties restent privés et leurs textes sont chiffrés au repos par l'extension Prisma. Export JSON des groupes accessibles.
- Limites bêta : 20 groupes par personne (invitations comprises), 20 personnes par groupe, 100 sorties par groupe. Le propriétaire peut supprimer les sorties passées ou annulées.
- Blocage et signalement d'une personne accessibles depuis les membres et l'aperçu d'invitation. Les signalements de profil ne transmettent pas automatiquement les données du groupe.

## Validation
Migration additive, OpenAPI et tests backend d'isolation, invitations, chiffrement, idempotence, réponses, révocation, cascades et absence de modification du planning. Tests Flutter de consentement, RSVP et formulaire 320 dp / 200 %. CI à confirmer sur la PR ; essais sur vrai appareil et TalkBack à programmer avant un pilote public.
