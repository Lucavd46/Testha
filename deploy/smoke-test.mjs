#!/usr/bin/env node
// Test de fumée du serveur déployé : santé, HTTPS, inscription, connexion, session, suppression du compte.
// Usage : node deploy/smoke-test.mjs https://api.exemple.fr [code-invitation]
// Crée un compte jetable (@test.invalid) puis le supprime : aucune donnée ne reste sur le serveur.
const [base, invite] = process.argv.slice(2);
if (!base) {
  console.error('Usage : node deploy/smoke-test.mjs <URL_API> [CODE_INVITATION]');
  process.exit(2);
}
const api = `${base.replace(/\/+$/, '')}/api/v1`;
let failures = 0;
const check = (ok, label, detail = '') => {
  console.log(`${ok ? 'OK ' : 'ÉCHEC'}  ${label}${detail ? ` — ${detail}` : ''}`);
  if (!ok) failures++;
};
const call = async (method, path, body, token) => {
  const t0 = Date.now();
  const r = await fetch(path.startsWith('http') ? path : api + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(90_000), // réveil possible d'un serveur endormi
  });
  const text = await r.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch { /* corps non JSON */ }
  return { status: r.status, json, headers: r.headers, ms: Date.now() - t0 };
};

check(base.startsWith('https://') || /localhost|127\.0\.0\.1/.test(base), 'adresse en HTTPS', base);
const health = await call('GET', `${base.replace(/\/+$/, '')}/health`);
check(health.status === 200 && health.json?.db === 'ok', 'santé du serveur et de la base', `${health.status} en ${health.ms} ms`);
check(!health.headers.get('x-powered-by'), 'en-tête x-powered-by absent');
if (base.startsWith('https://')) check(Boolean(health.headers.get('strict-transport-security')), 'en-tête HSTS présent');

const cfg = await call('GET', '/auth/config');
check(cfg.status === 200, 'configuration publique', JSON.stringify(cfg.json));
const inviteRequired = cfg.json?.inviteRequired === true;

const email = `smoke-${Date.now()}@test.invalid`;
const password = `Smoke${Math.random().toString(36).slice(2, 10)}42`;
const reg = { email, password, displayName: 'Test automatique', acceptPrivacy: true, confirmMinAge: cfg.json?.minAge ?? 15 };
if (inviteRequired) {
  const denied = await call('POST', '/auth/register', reg);
  check(denied.status === 403, 'inscription refusée sans code d’invitation', String(denied.status));
  if (!invite) {
    console.log('Code d’invitation requis par le serveur : relancer avec le code en 2e argument.');
    process.exit(1);
  }
}
const created = await call('POST', '/auth/register', { ...reg, ...(invite ? { inviteCode: invite } : {}) });
check(created.status === 201 && created.json?.accessToken, 'inscription', `${created.status} en ${created.ms} ms`);
const dup = await call('POST', '/auth/register', { ...reg, ...(invite ? { inviteCode: invite } : {}) });
// Avec une invitation personnelle à usage unique, le code est déjà consommé : 403 avant même de regarder l’adresse.
check(dup.status === 409 || (inviteRequired && dup.status === 403), 'doublon d’e-mail refusé', String(dup.status));
const badLogin = await call('POST', '/auth/login', { email, password: 'mauvais-mot-de-passe-1' });
check(badLogin.status === 401, 'mauvais mot de passe refusé', String(badLogin.status));
const login = await call('POST', '/auth/login', { email, password });
check(login.status === 200 && login.json?.accessToken, 'connexion', `${login.status} en ${login.ms} ms`);
const token = login.json?.accessToken;
const me = await call('GET', '/me/profile', null, token);
check(me.status === 200, 'route protégée avec le jeton', String(me.status));
const anon = await call('GET', '/me/profile');
check(anon.status === 401, 'route protégée sans jeton refusée', String(anon.status));
const refreshed = await call('POST', '/auth/refresh', { refreshToken: login.json?.refreshToken });
check(refreshed.status === 200 && refreshed.json?.refreshToken, 'renouvellement de session', String(refreshed.status));
const reuse = await call('POST', '/auth/refresh', { refreshToken: login.json?.refreshToken });
// 409 = jeton tout juste remplacé (course entre deux appels), 401 = réutilisation détectée : refusé dans les deux cas.
check(reuse.status === 401 || reuse.status === 409, 'réutilisation d’un ancien jeton refusée', String(reuse.status));
const del = await call('DELETE', '/me', { password }, created.json?.accessToken);
check(del.status === 204, 'suppression du compte de test', String(del.status));

console.log(failures ? `\n${failures} vérification(s) en échec.` : '\nToutes les vérifications ont réussi.');
process.exit(failures ? 1 : 0);
