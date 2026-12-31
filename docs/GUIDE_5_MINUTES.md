# Essayer UNLIMITED en cinq minutes

Tout ce que vous verrez en mode essai est fictif et reste sur le téléphone.

1. **Installer (1 min).** Copiez l'APK de test sur un téléphone Android récent (64 bits), ouvrez-le et acceptez l'installation. Ce n'est pas une version publiée.
2. **Entrer sans compte (30 s).** Sur l'écran de connexion, appuyez sur « Essayer sans compte ».
3. **Préparer une sortie (1 min 30).** Accueil, « Préparer une sortie ». Ouvrez un plan proposé : heure de départ, retour, ce qui est vérifié et ce qui reste à confirmer.
4. **Demander de l'aide sans parler (30 s).** Depuis l'accueil, ouvrez les phrases en grand et montrez l'écran.
5. **Rendre l'écran plus simple (1 min).** Profil, accessibilité : texte plus grand, contraste, mode simplifié.
6. **Dire ce qui bloque (30 s).** Notez l'écran et ce que vous vouliez faire. Aucune capture n'est envoyée toute seule.

En mode essai, ce qui dépend de l'heure ou d'un calcul du serveur (« J'ai 2 heures », voyages, comptes d'un groupe) est refusé avec une explication. Pour tout essayer, il faut un serveur.

## Serveur local, pour tout essayer

Il faut Node 22, PostgreSQL 16 et un ordinateur sur le même réseau.

```bash
cd backend
npm ci
cp .env.example .env      # puis remplir les valeurs ci-dessous
npx prisma migrate deploy
npm run db:seed           # lieux de démonstration, marqués fictifs
npm run build && npm start
```

| Variable | À quoi elle sert |
|---|---|
| `DATABASE_URL` | base PostgreSQL vide |
| `JWT_ACCESS_SECRET`, `JWT_REFRESH_SECRET` | deux textes longs, différents, tirés au hasard |
| `FIELD_ENCRYPTION_KEY` | 64 caractères hexadécimaux (`openssl rand -hex 32`). Perdue, les données chiffrées sont illisibles |
| `TOGETHER_ENABLED` | `true` pour les fonctions entre personnes |
| `CORS_ORIGINS` | adresse du site, si un site est utilisé |
| `TZ` | `Europe/Paris` |

Sur un émulateur, l'application appelle `http://10.0.2.2:3000`. Pour un autre serveur, compilez avec `--dart-define=API_URL=…` ; une version publiée exige une adresse `https`.

Ne mettez aucune vraie donnée de santé dans un serveur d'essai.
