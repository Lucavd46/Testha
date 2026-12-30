# Dossier juridique de la bêta : mode d'emploi

> **Brouillons de travail. Aucun document n'est validé et rien ici n'est un avis juridique.** Adapté à SEUIL le 30/12/2026 : bêta réservée aux 18 ans et plus, Nancy seule, une seule fonction (préparer une sortie aller et retour), Together, soins et démarches fermés. Préparé le 26/12/2026 à partir du code (commit `9d8fe87`) pour gagner du temps avec un juriste ou un DPO. SEUIL n'est pas en ligne.
>
> Dépôt public : n'y écrire ni nom, ni adresse, ni e-mail. Compléter les « À compléter par luca » dans une copie privée.

## Ordre de lecture

| | Document | Pour quoi faire |
|---|---|---|
| 1 | [CONFORMITE_CODE.md](CONFORMITE_CODE.md) | Ce que fait vraiment le code, et les écarts **E1 à E20** |
| 2 | [../AIPD_BROUILLON.md](../AIPD_BROUILLON.md) | Risques pour les personnes |
| 3 | [REGISTRE_TRAITEMENTS.md](REGISTRE_TRAITEMENTS.md) | Données, bases légales, durées |
| 4 | [POLITIQUE_CONFIDENTIALITE.md](POLITIQUE_CONFIDENTIALITE.md) | Texte à publier, avec version courte |
| 5 | [INFORMATION_TESTEURS.md](INFORMATION_TESTEURS.md) | Notice à remettre avant l'inscription |
| 6 | [CONDITIONS_BETA.md](CONDITIONS_BETA.md) | Conditions d'utilisation, règles Together, mentions légales |
| 7 | [SOUS_TRAITANCE.md](SOUS_TRAITANCE.md) | Hébergeur, Google, transferts |
| 8 | [DROITS_ET_VIOLATIONS.md](DROITS_ET_VIOLATIONS.md) | Que faire en cas de demande ou d'incident |

## Décisions de luca

1. **Qui porte le projet ?** Personne physique, association ou société. Cela change les mentions légales, la responsabilité et peut-être l'accessibilité obligatoire.
2. **Qui contacter ?** Une adresse dédiée, une adresse postale, un remplaçant en cas d'absence.
3. **Quel hébergeur ?** Scaleway est préparé, pas choisi. Lire d'abord la question 2 au juriste.
4. ~~Âge~~ **Décidé : 18 ans et plus.** Le serveur de production refuse un réglage plus bas.
5. ~~Together~~ **Décidé : fermé.** Même chose pour les soins et les démarches.
6. **Durées de conservation** : valider les propositions du [registre](REGISTRE_TRAITEMENTS.md#durées-de-conservation).
7. **Un accord unique ou plusieurs** pour les besoins, les soins et les démarches (question 3).
8. **Notifications Google** : les laisser coupées pendant la première bêta (proposition).
9. **Données OpenStreetMap** : publier la base dérivée sous ODbL, ou ne pas l'exposer.
10. **Risques restants** de l'AIPD : les accepter par écrit, ou non.

## Questions au juriste

### Bloquant avant les premiers testeurs

1. **AIPD.** Données de santé et personnes vulnérables : deux critères de la CNIL sont réunis. Confirmez-vous qu'elle est obligatoire, et faut-il un DPO à cette échelle ?
2. **HDS. Question qui bloque la mise en ligne.** SEUIL garde des besoins d'accessibilité et des moyens de déplacement saisis par la personne elle-même, sans professionnel (les soins et passages d'aides existent dans le code, mais sont fermés). Le 15/12/2026, le Conseil d'État a jugé que l'article L1111-8 ne prévoit pas d'exception à la certification et que son champ n'est pas défini par le RGPD ([n° 498542](https://www.conseil-etat.fr/fr/arianeweb/CE/decision/2026-12-15/498542)). Quelle conséquence ici ? Peut-on rester hors du champ en gardant les besoins **seulement sur le téléphone** ? Si l'article s'applique, l'architecture prévue ne convient pas : les produits « serverless » choisis ne figurent pas dans la liste HDS lue chez Scaleway ([détail](SOUS_TRAITANCE.md#hds)).
3. **Consentement (art. 9).** Le [texte actuel](../../backend/src/modules/profile/consentText.ts) couvre besoins, soins et démarches avec une seule case. Est-ce assez précis ? Que faut-il ajouter sur l'identité du responsable ?
4. **Texte libre.** Une personne peut parler de sa santé dans un titre de rendez-vous, un message ou le Copilot. Quelle base et quelle information ?
5. **Tiers.** L'utilisateur saisit le nom, le téléphone et les absences de ses aides. Exemption domestique, ou devoir d'information envers ces personnes ?
6. **Mineurs** (sans objet pendant la bêta, réservée aux adultes ; l'âge reste déclaré, pas vérifié). Un compte peut être créé sans dire son âge. Que faut-il exiger ? Un mineur de 15-17 ans peut-il accepter seul les conditions et donner l'accord « santé » ?
7. **Conservation imposée aux hébergeurs** (LCEN art. 6 et décret 2021-1362). La suppression du compte efface tout immédiatement. Faut-il garder certaines données d'identification, lesquelles et où ?
8. **Mentions légales.** Le porteur peut-il rester anonyme envers le public en tant qu'éditeur non professionnel ?
9. **Responsabilité.** Une information d'accessibilité fausse peut bloquer quelqu'un sur place. Les limites des [conditions](CONDITIONS_BETA.md) sont-elles valables ?

### Avant une ouverture publique

10. **DSA.** Together, l'annuaire, les avis et les signalements de lieux font-ils de SEUIL un simple hébergeur ou une « plateforme en ligne » ? L'exemption des micro et petites entreprises vaut-elle pour une personne physique ou une association ?
11. **Signalement.** Le parcours et l'exposé des motifs suffisent-ils (écart E10) ? Quand alerter la justice (art. 18) ?
12. **Accessibilité.** Le statut choisi soumet-il SEUIL à l'article 47 de la loi 2005-102 ou à la directive 2019/882 ?
13. **Dispositif médical.** Confirmez-vous que l'application n'en est pas un ?
14. **IA.** Le Copilot local, fondé sur des règles écrites à la main, est-il un « système d'IA » ?
15. **Licences.** Que doit-on publier au titre de l'ODbL et de la Licence Mobilités ?
16. **Âge et réseaux sociaux.** Suites de la censure du 14/08/2026 et du texte annoncé pour janvier 2027.

## Première analyse des sujets transversaux

| Sujet | Lecture provisoire | Certitude |
|---|---|---|
| Handicap | Donnée de santé, y compris par recoupement ([CNIL](https://www.cnil.fr/fr/quest-ce-ce-quune-donnee-de-sante)). Base : consentement explicite, séparé des conditions ([CNIL](https://www.cnil.fr/fr/applications-mobiles-en-sante-et-protection-des-donnees-personnelles-les-questions-se-poser)) | Forte |
| HDS | **À trancher par le juriste avant toute mise en ligne.** Aucun professionnel ni établissement ne confie de données, ce qui plaidait pour « non ». La décision du Conseil d'État du 15/12/2026 ([n° 498542](https://www.conseil-etat.fr/fr/arianeweb/CE/decision/2026-12-15/498542)) oblige à revoir cette lecture | Faible |
| 15-17 ans | 15 ans est l'âge du consentement seul pour les données ([CNIL](https://www.cnil.fr/fr/recommandation-4-rechercher-le-consentement-dun-parent-pour-les-mineurs-de-moins-de-15-ans)), mais ce n'est **pas** une capacité générale à signer un contrat ([CNIL](https://cnil.fr/fr/recommandation-1-encadrer-la-capacite-dagir-des-mineurs-en-ligne)) | Forte sur le principe |
| DSA | Au moins hébergeur. Aucune exemption de taille pour la notification, les motifs et le point de contact. Les règles « plateforme », dont l'article 28 sur les mineurs, épargnent micro et petites entreprises ([Arcom](https://www.arcom.fr/espace-professionnel/reglement-sur-les-services-numeriques-ou-dsa-obligations-et-services-concernes), [considérants 13, 14, 50 à 57](https://eur-lex.europa.eu/legal-content/FR/TXT/HTML/?uri=CELEX%3A32022R2065)) | Moyenne |
| RGAA, art. 47 | Vise le public, ses délégataires, certains organismes d'intérêt général et les entreprises à partir de 250 M€ ([DINUM](https://accessibilite.numerique.gouv.fr/obligations/champ-application/)). **Attention** : l'exclusion des associations ne joue pas si leurs services visent spécialement les personnes handicapées | Moyenne, dépend du statut |
| Directive 2019/882 | Vise des services listés (commerce électronique, banque, transports…) et exclut les microentreprises de services ([résumé UE](https://eur-lex.europa.eu/FR/legal-content/summary/accessibility-of-products-and-services.html)). A priori non soumis. Rester accessible est de toute façon la raison d'être du projet | Moyenne |
| Dispositif médical | A priori non : ni diagnostic ni traitement, planning et rappels seulement. L'[ANSM](https://ansm.sante.fr/documents/reference/le-logiciel-ou-lapplication-sante-que-je-vais-mettre-sur-le-marche-releve-t-il-du-statut-de-dispositif-medical-dm-ou-de-dispositif-medical-de-diagnostic-in-vitro-dm-div) exige une finalité médicale, un résultat propre au patient et une action sur les données. Ne jamais promettre un effet sur la santé | Assez forte |
| Règlement IA | Dire que l'on parle à un système automatisé est dû depuis le [02/08/2026](https://digital-strategy.ec.europa.eu/en/factpages/quick-facts-transparency-rules-ai-systems). Des règles fixes écrites par des humains peuvent sortir de la définition ([lignes directrices](https://ai-act-service-desk.ec.europa.eu/sites/default/files/2025-08/commission_guidelines_on_the_definition_of_an_artificial_intelligence_system_established_by_regulation_eu_20241689_ai_actenglish_nf2skcqfrtjdfggjavcodopcwz4_112455.PDF)). L'afficher quand même | Moyenne |
| Google Play | Formulaires « Sécurité des données » et « Applications de santé » dus dès le **test fermé** ; le test interne est dispensé du premier ([Google](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en), [Google](https://support.google.com/googleplay/android-developer/answer/14738291?hl=en)). Lien web de suppression du compte exigé ([Google](https://support.google.com/googleplay/android-developer/answer/13327111?hl=fr)) | Forte |

## Sources : ce qui a été lu et ce qui ne l'a pas été

Consultation : 26/12/2026. L'outil de lecture renvoie parfois un résumé d'une copie récente : **vérifier le texte exact avant de citer un article**.

- **Lus** : les liens de ce dossier, sauf mention contraire. La fiche CNIL sur les applications en santé date de 2018.
- **Bloqués, donc « à vérifier »** : la plupart des pages Légifrance (décret 2021-1362, LCEN art. 1-1, loi 2005-102), economie.gouv.fr (mentions légales, directive accessibilité), le PDF de la Licence Ouverte 2.0, et le dispositif du DSA sur EUR-Lex (seuls les considérants 1 à 62 ont pu être lus).
- **Remplacés par une source non officielle** : DSA [art. 16](https://streamlex.eu/articles/dsa-en-art-16/) et [art. 17](https://www.springlex.eu/en/packages/dsa/dsa-regulation/article-17/) ; [LCEN](https://www.laamrani-law.com/bibliotheque/france/loi/2004/2004-575/).
