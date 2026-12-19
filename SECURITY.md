# Sécurité et confidentialité

## Principes
Privacy by design, collecte minimale, aucune donnée de diagnostic, jamais de ciblage publicitaire à partir d'informations liées au handicap.

## Mesures en place

| Domaine | Mesure |
|---|---|
| Mots de passe | bcrypt (coût 12), 10 caractères min. avec lettre et chiffre ; temps de réponse constant si l'e-mail est inconnu |
| Sessions | JWT d'accès HS256 de 15 min ; refresh token aléatoire de 48 octets stocké **haché** (SHA-256), rotation à chaque usage, **révocation de toutes les sessions** en cas de réutilisation |
| Données sensibles | Besoins d'accessibilité, accompagnement, routines chiffrés en **AES-256-GCM** côté application (`FIELD_ENCRYPTION_KEY`) ; vérifié par test (le texte clair n'apparaît pas en base) |
| Stockage mobile | Jetons dans Keystore / Keychain (`flutter_secure_storage`) |
| Entrées | Validation Zod de chaque route, corps JSON limité à 100 Ko |
| En-têtes | `helmet`, `x-powered-by` désactivé, CORS configurable |
| Abus | Rate limiting : 30 requêtes / 15 min sur l'authentification, 20 messages / min à l'assistant, 10 signalements / 24 h par compte |
| Isolation | Toutes les requêtes filtrées par `userId` ; testé (un utilisateur ne peut ni lire ni modifier les événements d'un autre) |
| Journaux | pino avec masquage (authorization, mots de passe, jetons, contenus) ; ni corps ni paramètres de recherche journalisés |
| Configuration | Démarrage refusé si variables invalides ; secrets par défaut interdits en production ; aucune valeur de secret affichée |
| RGPD | Consentement explicite à l'inscription (horodaté) ; export JSON (`GET /me/export`) ; effacement des données sensibles ; suppression définitive du compte en cascade (mot de passe requis) |
| IA | Aucune donnée sensible envoyée à un fournisseur externe ; mode local par défaut ; garde-fous médicaux avant et après le modèle |
| Transport | HTTPS requis en production ; HTTP autorisé uniquement en debug ou APK de test explicite |

## Avant toute mise en production (non fait)
- **Analyse juridique** (DPO, AIPD) : les besoins d'accessibilité et routines de soins peuvent constituer des **données de santé** au sens du RGPD (art. 9) ; un hébergement certifié HDS peut être requis en France.
- Gestion des clés (KMS), rotation de `FIELD_ENCRYPTION_KEY`, sauvegardes chiffrées.
- Rate limiting distribué (Redis) derrière un équilibreur de charge.
- Audit de sécurité externe et tests d'intrusion.
- Politique de confidentialité et CGU rédigées par un juriste.
- Modération des contenus communautaires (avis, signalements).
- Clé de signature Android dédiée (l'APK de test utilise la clé de debug).
