// Essai de charge de l'API, en local seulement : comptes et données fictifs, aucun service externe.
//
// Usage (API locale en mode production, base jetable) :
//   node tools/load/load.mjs [personnes=50] [secondes=30] [http://localhost:3000]
// Chaque « personne » enchaîne des lectures et écritures courantes, avec une courte pause entre deux gestes.
import { randomUUID } from 'node:crypto';

const [people = 50, seconds = 30] = process.argv.slice(2, 4).map(Number);
const host = process.argv[4] ?? 'http://localhost:3000';
if (!/^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(host)) throw new Error('API locale uniquement.');
const PAUSE = 250;
const samples = new Map();

async function call(name, token, method, path, body) {
  const t0 = performance.now();
  let status = 0;
  let json = null;
  try {
    const res = await fetch(`${host}/api/v1${path}`, { method, headers: { 'content-type': 'application/json', ...(token && { authorization: `Bearer ${token}` }) }, body: body && JSON.stringify(body) });
    status = res.status;
    json = status === 204 ? null : await res.json();
  } catch { /* compté comme erreur ci-dessous */ }
  const s = samples.get(name) ?? { ms: [], errors: {} };
  s.ms.push(performance.now() - t0);
  if (status < 200 || status >= 300) s.errors[status] = (s.errors[status] ?? 0) + 1;
  samples.set(name, s);
  return json;
}

const day = (n) => new Date(Date.now() + n * 86400_000);
async function person(token, until) {
  const steps = [
    () => call('accueil', token, 'GET', '/home'),
    () => call('planning (7 jours)', token, 'GET', `/life/agenda?from=${day(0).toISOString()}&to=${day(7).toISOString()}`),
    () => call('résumé Copilot', token, 'GET', '/copilot/briefing'),
    () => call('lieux', token, 'GET', '/places?dataset=demo&limit=30'),
    () => call('profil', token, 'GET', '/me/profile'),
    // Ajout puis suppression : sinon les comptes partagés accumulent des centaines de conflits irréalistes.
    async () => {
      const e = await call('ajout au planning', token, 'POST', '/calendar', { title: 'Essai', category: 'PERSONAL', startAt: day(3).toISOString(), endAt: new Date(day(3).getTime() + 3600_000).toISOString() });
      if (e?.id) await call('suppression', token, 'DELETE', `/calendar/${e.id}`);
    },
  ];
  for (let i = Math.floor(Math.random() * steps.length); performance.now() < until; i++) {
    await steps[i % steps.length]();
    await new Promise((r) => setTimeout(r, PAUSE * (0.5 + Math.random())));
  }
}

// Quelques comptes partagés : l'inscription est limitée à 30 par quart d'heure et par adresse, et doit le rester.
const tokens = [];
for (let i = 0; i < Math.min(people, 10); i++) {
  const r = await call('préparation', null, 'POST', '/auth/register', { email: `charge-${randomUUID()}@test.invalid`, password: 'EssaiUnlimited2026', displayName: 'Charge', acceptPrivacy: true, confirmMinAge: 15 });
  if (!r?.accessToken) throw new Error('Création des comptes d’essai refusée : relancer l’API locale.');
  tokens.push(r.accessToken);
}
samples.clear();
const start = performance.now();
await Promise.all(Array.from({ length: people }, (_, i) => person(tokens[i % tokens.length], start + seconds * 1000)));
const elapsed = (performance.now() - start) / 1000;

const pct = (a, p) => Math.round(a[Math.min(a.length - 1, Math.floor(a.length * p))]);
const row = (name, ms, errors) => {
  ms.sort((a, b) => a - b);
  const e = Object.entries(errors).map(([k, v]) => `${k}×${v}`).join(' ') || '0';
  console.log(`${name.padEnd(20)} ${String(ms.length).padStart(6)} ${String(pct(ms, 0.5)).padStart(7)} ${String(pct(ms, 0.95)).padStart(7)} ${String(pct(ms, 0.99)).padStart(7)}   ${e}`);
};
console.log(`${people} personnes simultanées, ${Math.round(elapsed)} s\n${'geste'.padEnd(20)} ${'nombre'.padStart(6)} ${'méd. ms'.padStart(7)} ${'p95 ms'.padStart(7)} ${'p99 ms'.padStart(7)}   erreurs`);
const all = { ms: [], errors: {} };
for (const [name, s] of samples) {
  all.ms.push(...s.ms);
  for (const [k, v] of Object.entries(s.errors)) all.errors[k] = (all.errors[k] ?? 0) + v;
  row(name, s.ms, s.errors);
}
row('TOTAL', all.ms, all.errors);
console.log(`${Math.round(all.ms.length / elapsed)} requêtes par seconde`);
