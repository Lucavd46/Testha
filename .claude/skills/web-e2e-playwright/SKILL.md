---
name: web-e2e-playwright
description: Use when a web UI of this repo (Flutter web build or any local page) must be checked end to end in a real browser with the Playwright MCP server, or when writing an automated browser test.
---

# Tests web de bout en bout avec Playwright (UNLIMITED)

Serveur MCP : `playwright` dans `.mcp.json` (`@playwright/mcp` figé, Chromium préinstallé du conteneur cloud `/opt/pw-browsers/chromium`, headless, profil isolé, sorties dans `/tmp/playwright-mcp`).

## Servir l'application

- Page statique ou build existant : `python3 -m http.server 8080 -d <dossier>` en arrière-plan.
- App Flutter web (nécessite Flutter, absent par défaut du conteneur — voir mémoire projet / README) :
  ```bash
  cd mobile && flutter build web --no-web-resources-cdn --dart-define=API_URL=http://localhost:3000
  python3 -m http.server 8080 -d build/web
  ```
  `--no-web-resources-cdn` est obligatoire ici (gstatic.com bloqué par le proxy).
- API : `cd backend && npm run dev` (Postgres requis).

## Piloter le navigateur

`browser_navigate` → `browser_snapshot` → actions par `ref` → snapshot. Pour Flutter web, cliquer d'abord le placeholder d'accessibilité pour exposer l'arbre sémantique.

## Test scripté (sans MCP)

`require('playwright')` fonctionne directement dans le conteneur ; ne pas lancer `playwright install`. Si un projet épingle une autre version de `@playwright/test`, passer `executablePath: '/opt/pw-browsers/chromium'`. Lancer les suites avec `--trace off`.

## Vérification rapide du serveur MCP

```bash
node scripts/claude/mcp-smoke-test.mjs '[{"name":"browser_navigate","arguments":{"url":"http://localhost:8080/"}},{"name":"browser_snapshot","arguments":{}}]' -- npx -y @playwright/mcp@0.0.88 --headless --isolated --no-sandbox --executable-path /opt/pw-browsers/chromium
```
