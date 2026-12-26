# Demandes de droits et violations de données

> **Brouillon, pas un avis juridique.** Contacts, remplaçant et lieu du registre : À compléter par luca. Ne jamais remplir ces modèles dans le dépôt public.

## A. Répondre à une demande

**Délai : un mois au plus.** Deux mois de plus si la demande est complexe, en prévenant pendant le premier mois. C'est gratuit. La CNIL cite **huit jours** pour des données de santé : le juriste dira si cela vise UNLIMITED ; par prudence, viser huit jours ([CNIL](https://www.cnil.fr/fr/repondre-une-demande-de-droit-dacces)).

1. **Noter** la date, le canal et la demande. Accuser réception.
2. **Vérifier l'identité** simplement : demande faite depuis le compte, ou réponse à un message envoyé à l'e-mail du compte. Pas de pièce d'identité, sauf doute sérieux. Ne jamais demander de justificatif de handicap.
3. **Agir** selon le tableau.
4. **Protéger les tiers** : ne jamais révéler qui a signalé, ni les messages privés d'autrui sans raison.
5. **Répondre** clairement, dans un format accessible. En cas de refus : le motif, et le droit de saisir la CNIL ou un juge.

| Droit | Dans l'application | À la main |
|---|---|---|
| Accès, copie | Profil → Confidentialité et données → Exporter | Ajouter ce que l'export omet : existence de signalements reçus, contexte du Copilot (E14) |
| Correction | Prénom, besoins, planning, démarches | **E-mail** : pas de parcours (E13). Âge Together : `npm run reset-age` |
| Effacement | « Effacer mes besoins, soins et démarches » ou « Supprimer mon compte » | Personne bloquée hors de son compte : suppression par luca, après vérification |
| Retrait d'un accord | Profil → Consentements | Vérifier les plans restants (E7) |
| Limitation, opposition | Non prévu | Au cas par cas, réponse écrite |
| Demande d'une **aide** citée dans un planning | Non prévu | La base ne permet pas de la chercher : le nom est chiffré. Voir avec le juriste (question 5) |
| Parent d'un mineur | Non prévu | Voir avec le juriste (question 6) |

Rappel : une donnée effacée peut rester dans les sauvegardes jusqu'à leur expiration. Après une restauration, refaire les suppressions demandées entre-temps.

## B. Violation de données

Exemples : base copiée, lien de partage lisible par un tiers, clé perdue, message envoyé à la mauvaise personne, téléphone de modérateur volé, données effacées par erreur.

**Le compteur de 72 heures part quand on en prend connaissance** ([CNIL](https://www.cnil.fr/fr/violations-de-donnees-personnelles-les-regles-suivre)).

| Quand | Quoi faire |
|---|---|
| **Tout de suite** | Noter l'heure. Arrêter la fuite : couper le service, révoquer liens et sessions, changer secrets et accès. Garder les preuves, sans les copier partout |
| **Avant 24 h** | Évaluer : quelles données, combien de personnes, chiffrées ou non, clé touchée ou non, mineurs, danger physique |
| **Avant 72 h** | Notifier la CNIL si un risque existe. Une notification incomplète se complète ensuite. Après 72 h, expliquer le retard |
| **Au plus vite** | Prévenir les personnes si le risque est **élevé** : ce qui s'est passé, les conséquences, ce que nous faisons, quoi faire, qui contacter |
| **Toujours** | Remplir le registre interne, même sans notification |
| **Sous 15 jours** (proposition) | Corriger, tester, mettre à jour l'AIPD |

**Repère de gravité.** Des données de handicap, de soins ou de mineurs lisibles : risque élevé, sauf analyse contraire. Des données chiffrées dont la clé n'a pas fui : prévenir les personnes peut ne pas être exigé, mais la notification à la CNIL se vérifie quand même.

### Modèle de message aux personnes
> Le [date], [ce qui s'est passé]. Les informations concernées sont [liste]. Les conséquences possibles sont [liste]. Nous avons [mesures]. Nous vous conseillons de [action]. Pour toute question : [contact].

### Modèle de registre des violations

| Champ | À remplir |
|---|---|
| Numéro, date et heure de découverte, fin de l'incident | |
| Ce qui s'est passé, cause | |
| Données et nombre approximatif d'enregistrements | |
| Personnes et nombre approximatif, dont mineurs | |
| Chiffrement et état de la clé | |
| Conséquences probables, niveau de risque | |
| Mesures prises | |
| CNIL notifiée ? Date, ou raison de ne pas le faire | |
| Personnes prévenues ? Date, ou raison | |
| Leçon et correction, date de clôture | |

### À préparer avant la bêta
- [ ] Accès à la page de notification de la CNIL repéré.
- [ ] Contact d'urgence de l'hébergeur.
- [ ] Une deuxième personne sait couper le service.
- [ ] Un exercice : « un lien Freedom Pass a fuité ».
