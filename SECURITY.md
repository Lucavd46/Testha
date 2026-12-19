# Sécurité et confidentialité

## Principes
Privacy by design, collecte minimale, aucune donnée de diagnostic, jamais de ciblage publicitaire à partir d'informations liées au handicap.

## Mesures en place

| Domaine | Mesure |
|---|---|
| Mots de passe | bcrypt (coût 12), 10 caractères min. avec lettre et chiffre ; temps de réponse constant si l'e-mail est inconnu |
| Sessions | JWT d'accès HS256 de 15 min lié à sa session (`sid`, vérifiée à chaque requête) ; refresh token aléatoire de 48 octets stocké **haché** (SHA-256), rotation **atomique** à chaque usage, révocation de la famille en cas de réutilisation ; liste et révocation des sessions par l'utilisateur |
| Données sensibles | Besoins d'accessibilité, accompagnement, routines, **événements du planning, conversations, plans** chiffrés en **AES-256-GCM** côté application (`FIELD_ENCRYPTION_KEY`) ; vérifié par test (le texte clair n'apparaît pas en base) |
| Stockage mobile | Jetons dans Keystore / Keychain (`flutter_secure_storage`) |
| Entrées | Validation Zod de chaque route, corps JSON limité à 100 Ko |
| En-têtes | `helmet`, `x-powered-by` désactivé, CORS configurable |
| Abus | Rate limiting : 30 requêtes / 15 min sur l'authentification, 20 messages / min à l'assistant, 10 signalements / 24 h par compte |
| Isolation | Toutes les requêtes filtrées par `userId` ; testé (un utilisateur ne peut ni lire ni modifier les événements d'un autre) |
| Journaux | pino avec masquage (authorization, mots de passe, jetons, contenus) ; ni corps ni paramètres de recherche journalisés |
| Configuration | Démarrage refusé si variables invalides ; secrets par défaut interdits en production ; aucune valeur de secret affichée |
| RGPD | Consentement explicite à l'inscription (horodaté) ; export JSON (`GET /me/export`) ; effacement des données sensibles ; suppression définitive du compte en cascade (mot de passe requis) |
| IA | Mode local par défaut. IA externe uniquement avec consentement explicite, jamais pour un message contenant des termes de santé, identifiants masqués, historique filtré et borné, budget quotidien ; garde-fous médicaux avant et après le modèle |
| Transport | HTTPS requis en production (serveur : CORS HTTPS ; app : `APP_ENV=prod` impose HTTPS et une liste de serveurs approuvés) ; HTTP autorisé uniquement en debug ou APK de test explicite |
| Conservation | Conversations inactives supprimées après 90 jours (`CONVERSATION_RETENTION_DAYS`) |

## Inventaire des données personnelles

| Donnée | Où | Protection | Envoyée à un tiers ? |
|---|---|---|---|
| E-mail, nom affiché | `User` | Clair (nécessaire à la connexion) | Non |
| Mot de passe | `User.passwordHash` | bcrypt | Non |
| Besoins d'accessibilité, besoins indispensables, largeur de porte, accompagnement, routines, temps de préparation | `Profile.sensitiveEnc` | AES-256-GCM | Non |
| Ville, modes de déplacement, préférences de transport, centres d'intérêt | `Profile` | Clair | Ville et centres d'intérêt seulement, à l'IA externe, si consentement |
| Consentements (confidentialité, IA externe) | `User`, `Profile` | Clair, horodaté | Non |
| Événements du planning (titre, notes, lieu) | `CalendarEvent` | AES-256-GCM (dates et catégorie en clair pour la détection de conflits) | Non |
| Plans (envie, titre, contenu) | `Plan` | AES-256-GCM (date et statut en clair) | Non |
| Conversations et messages | `Conversation`, `ChatMessage` | AES-256-GCM ; supprimées après 90 j d'inactivité | Message courant masqué et historique filtré, à l'IA externe, si consentement et sans terme de santé |
| Avis, signalements, contributions | `Review`, `Report`, `AccessibilityAttribute` | Clair (contenu public ou de modération) | Non |
| Sessions (appareil, dernière utilisation) | `RefreshToken` | Jeton haché | Non |
| Compteur d'appels IA | `AiUsage` | Nombre par jour, sans contenu | Non |

Export complet : `GET /me/export`. Suppression du compte : cascade sur toutes ces tables.

## Avant toute mise en production (non fait)
- **Analyse juridique** (DPO, AIPD) : les besoins d'accessibilité et routines de soins peuvent constituer des **données de santé** au sens du RGPD (art. 9) ; un hébergement certifié HDS peut être requis en France.
- Gestion des clés (KMS), rotation de `FIELD_ENCRYPTION_KEY`, sauvegardes chiffrées.
- Rate limiting distribué (Redis) derrière un équilibreur de charge.
- Audit de sécurité externe et tests d'intrusion.
- Politique de confidentialité et CGU rédigées par un juriste.
- Modération des contenus communautaires (avis, signalements).
- Clé de signature Android dédiée (l'APK de test utilise la clé de debug).
