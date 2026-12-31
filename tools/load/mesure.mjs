// Mesure geste par geste (une requête à la fois), pour comparer deux versions de l'API dans les mêmes conditions.
//
// Usage (API locale en mode production, base jetable avec les données pilotes : npm run import:pilot -- --all) :
//   node tools/load/mesure.mjs [répétitions=30] [http://localhost:3000]
import { randomUUID } from 'node:crypto';

const n = Number(process.argv[2] ?? 30);
const host = process.argv[3] ?? 'http://localhost:3000';
if (!/^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(host)) throw new Error('API locale uniquement.');

async function call(token, method, path, body) {
  const res = await fetch(`${host}/api/v1${path}`, { method, headers: { 'content-type': 'application/json', 'accept-encoding': 'identity', ...(token && { authorization: `Bearer ${token}` }) }, body: body && JSON.stringify(body) });
  const text = await res.text();
  if (!res.ok) throw new Error(`${method} ${path} : ${res.status} ${text.slice(0, 200)}`);
  return { json: text ? JSON.parse(text) : null, bytes: Buffer.byteLength(text) };
}
const register = async (displayName) => (await call(null, 'POST', '/auth/register', { email: `mesure-${randomUUID()}@test.invalid`, password: 'EssaiUnlimited2026', displayName, acceptPrivacy: true, confirmMinAge: 15 })).json.accessToken;

// Une personne à Lyon, en fauteuil, avec un planning ordinaire.
const me = await register('Mesure');
const consent = (await call(me, 'GET', '/me/consents/needs')).json;
await call(me, 'PATCH', '/me/profile', { city: 'Lyon', interests: ['restaurants', 'culture'], needsConsent: consent.current?.version ?? consent.version, sensitive: { accessNeeds: ['step_free_entrance', 'accessible_toilet'] } });
const at = (d, h) => new Date(Math.floor(Date.now() / 86400_000) * 86400_000 + d * 86400_000 + h * 3600_000).toISOString();
for (let d = 1; d <= 7; d++) for (const h of [8, 11, 15]) await call(me, 'POST', '/calendar', { title: `Élément ${d}-${h}`, category: 'PERSONAL', startAt: at(d, h), endAt: at(d, h + 1) });
for (const [title, category] of [['Soin du matin', 'CARE'], ['Aide du soir', 'HUMAN_AID'], ['Étirements', 'PERSONAL']]) {
  await call(me, 'POST', '/life/routines', { title, category, freq: 'DAILY', startTime: '07:00', durationMinutes: 45, startsOn: '2026-01-01' });
}

// Together : 12 groupes avec une amie, et 20 messages non lus dans chacun.
const friend = await register('Amie');
const rules = (await call(me, 'GET', '/together/rules')).json;
const profile = (alias) => ({ alias, acceptPublicProfile: true, birth: { year: 1990, month: 6 }, acceptRules: rules.version });
const a = (await call(me, 'PUT', '/together/me', profile('Mesure A'))).json;
await call(friend, 'PUT', '/together/me', profile('Mesure B'));
await call(friend, 'POST', '/together/invitations', { profileId: a.id });
const link = (await call(me, 'GET', '/together')).json.connections[0];
await call(me, 'POST', `/together/connections/${link.id}/accept`);
const PER_GROUP = 8;
for (let i = 0; i < 12; i++) {
  const g = (await call(friend, 'POST', '/together/groups', { clientId: randomUUID(), name: `Groupe ${i}` })).json;
  await call(friend, 'POST', `/together/groups/${g.id}/invitations`, { profileId: a.id });
  await call(me, 'POST', `/together/groups/${g.id}/accept`);
  if (i < 6) for (let k = 0; k < PER_GROUP; k++) await call(friend, 'POST', `/together/groups/${g.id}/messages`, { clientId: randomUUID(), content: `Message ${k}` });
}

// Trois sorties validées dans les prochains jours : l'accueil doit les relire et dire ce qui reste à confirmer.
for (const d of [2, 4, 6]) {
  const plan = (await call(me, 'POST', '/planner/plans', { intent: `restaurant le ${new Date(Date.now() + d * 86400_000).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long' })} à 20h` })).json;
  if (plan.content.window) await call(me, 'POST', `/planner/plans/${plan.id}/confirm`, { acknowledgeWarnings: true });
}
const alone = await register('Mesure sans sortie');
await call(alone, 'PATCH', '/me/profile', { city: 'Lyon', interests: ['restaurants', 'culture'], needsConsent: consent.current?.version ?? consent.version, sensitive: { accessNeeds: ['step_free_entrance', 'accessible_toilet'] } });

const range = (days) => `from=${new Date().toISOString()}&to=${new Date(Date.now() + days * 86400_000).toISOString()}`;
const gestures = [
  ['accueil, sans sortie', '/home', { who: alone }],
  ['accueil, 3 sorties', '/home'],
  ['création de plan', '/planner/plans', { method: 'POST', body: { intent: 'restaurant demain à 20h' } }],
  ['lieux, Lyon', '/places?city=Lyon&limit=100'],
  ['lieux, sans ville', '/places?limit=100'],
  ['lieux, autour (2 km)', '/places?lat=45.7578&lng=4.832&radiusKm=2&limit=100'],
  ['lieux, zone de carte', '/places?minLat=45.70&maxLat=45.80&minLng=4.78&maxLng=4.90&limit=200'],
  ['lieux, recherche', '/places?city=Lyon&q=caf%C3%A9&limit=30'],
  ['événements', '/events?pageSize=20'],
  ['filtres événements', '/events/facets'],
  ['planning, 7 jours', `/life/agenda?${range(7)}`],
  ['planning, 31 jours', `/calendar?${range(31)}`],
  ['résumé Copilot', '/copilot/briefing'],
  ['Together, accueil', '/together'],
  ['Together, activité', '/together/activity'],
  ['Together, groupes', '/together/groups'],
];
const pct = (xs, p) => xs[Math.min(xs.length - 1, Math.floor(xs.length * p))].toFixed(1).padStart(8);
console.log(`${n} requêtes par geste, une à la fois\n${'geste'.padEnd(24)}  méd. ms   p95 ms       ko`);
for (const [name, path, { who = me, method = 'GET', body } = {}] of gestures) {
  const ms = [];
  let bytes = 0;
  for (let i = -3; i < n; i++) { // trois tours de chauffe, non comptés
    const t0 = performance.now();
    ({ bytes } = await call(who, method, path, body));
    if (i >= 0) ms.push(performance.now() - t0);
  }
  ms.sort((x, y) => x - y);
  console.log(`${name.padEnd(24)} ${pct(ms, 0.5)} ${pct(ms, 0.95)} ${(bytes / 1024).toFixed(0).padStart(8)}`);
}
