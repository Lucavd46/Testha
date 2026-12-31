// Données de l'exercice de mise à niveau : « create » avec l'ancienne API, « check » avec la nouvelle.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';

const [, , mode, file] = process.argv;
const base = `http://localhost:${process.env.PORT}/api/v1`;
async function call(method, path, token, body, expected = [200, 201, 204]) {
  const r = await fetch(base + path, { method, headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(body ? { 'content-type': 'application/json' } : {}) }, body: body && JSON.stringify(body) });
  const text = await r.text();
  assert.ok([expected].flat().includes(r.status), `${method} ${path} : ${r.status} ${text.slice(0, 300)}`);
  return text ? JSON.parse(text) : null;
}
const day = (n) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
const password = 'TestUnlimited2026';
let done = 0;
const ok = (what) => { done++; console.log(`  ok  ${what}`); };

if (mode === 'create') {
  const email = `upgrade-${Date.now()}@test.invalid`;
  const { accessToken: t, refreshToken } = await call('POST', '/auth/register', null, { email, password, displayName: 'Ancien compte', acceptPrivacy: true, confirmMinAge: Number(process.env.BETA_MIN_AGE ?? 15) });
  const needsConsent = (await call('GET', '/me/consents/needs', t)).version;
  await call('PATCH', '/me/profile', t, { needsConsent, city: 'Paris', mobilityModes: ['electric_wheelchair'], transportPrefs: ['taxi'], sensitive: { accessNeeds: ['step_free_entrance'], minDoorWidthCm: 75 }, onboardingCompleted: true });
  const place = (await call('GET', '/places?q=Lucioles', t)).items[0];
  const draft = await call('POST', '/planner/plans', t, { intent: 'Un restaurant dans 3 jours à 19h30' });
  const confirmed = await call('POST', '/planner/plans', t, { intent: 'Un concert dans 5 jours', placeId: place.id });
  await call('POST', `/planner/plans/${confirmed.id}/confirm`, t, { acknowledgeWarnings: true });
  await call('PUT', `/favorites/${place.id}`, t);
  await call('POST', `/places/${place.id}/reports`, t, { type: 'WORKS', description: 'Travaux devant l’entrée' });
  const read = async (p) => call('GET', p, t);
  writeFileSync(file, JSON.stringify({ email, refreshToken, placeId: place.id, draft: draft.id, confirmed: confirmed.id, profile: await read('/me/profile'), plans: await read('/planner/plans'), schedule: await read(`/calendar?from=${day(0)}T00:00:00.000Z&to=${day(10)}T00:00:00.000Z`) }));
  console.log('  Compte, profil avec besoins, 2 plans, favori et signalement créés par l’ancienne API.');
} else if (mode === 'check') {
  const s = JSON.parse(readFileSync(file, 'utf8'));
  // Session ouverte avant la mise à niveau : elle continue.
  const { accessToken: t } = await call('POST', '/auth/refresh', null, { refreshToken: s.refreshToken });
  ok('session ouverte avant la mise à niveau conservée');
  const { accessToken } = await call('POST', '/auth/login', null, { email: s.email, password });
  assert.ok(accessToken); ok('connexion avec l’ancien mot de passe');
  const profile = await call('GET', '/me/profile', t);
  for (const k of ['displayName', 'city', 'mobilityModes', 'transportPrefs', 'sensitive']) assert.deepEqual(subset(profile[k], s.profile[k]), s.profile[k], k);
  ok('profil et besoins déchiffrés à l’identique');
  const plans = await call('GET', '/planner/plans', t);
  assert.deepEqual(plans.items.map((p) => [p.id, p.status]).sort(), s.plans.items.map((p) => [p.id, p.status]).sort());
  ok('mêmes plans, mêmes états');
  const old = await call('GET', `/planner/plans/${s.confirmed}`, t);
  assert.equal(old.status, 'CONFIRMED');
  const schedule = await call('GET', `/calendar?from=${day(0)}T00:00:00.000Z&to=${day(10)}T00:00:00.000Z`, t);
  assert.equal(JSON.stringify(schedule).split(s.confirmed).length, JSON.stringify(s.schedule).split(s.confirmed).length);
  ok('plan validé et planning inchangés');
  const place = await call('GET', `/places/${s.placeId}`, t);
  assert.ok(place.openReports.some((r) => r.type === 'WORKS' && r.mine && r.observedOn && r.expiresAt));
  ok('ancien signalement lu, avec jour observé et fin prévue');
  assert.ok((await call('GET', '/favorites', t)).items.length >= 1); ok('favori conservé');
  // Les nouvelles fonctions s'appliquent aux anciennes données.
  await call('GET', `/planner/plans/${s.draft}/edit`, t);
  await call('POST', `/planner/plans/${s.draft}/edit`, t, { ops: [{ type: 'friends', add: 1 }], revision: 0 });
  ok('ancien brouillon modifié avec aperçu');
  await call('GET', `/outing-templates/from-plan/${s.confirmed}`, t); ok('ancien plan refaisable');
  await call('GET', '/home', t); ok('accueil chargé');
  const dump = await call('GET', '/me/export', t);
  assert.ok(JSON.stringify(dump).includes(s.confirmed)); ok('export complet');
  console.log(`  ${done} contrôles réussis.`);
}
if (mode === 'back') {
  // L'ancien serveur, remis sur la base migrée : les tables et colonnes ajoutées ne le gênent pas.
  const s = JSON.parse(readFileSync(file, 'utf8'));
  const { accessToken: t } = await call('POST', '/auth/login', null, { email: s.email, password });
  ok('connexion');
  assert.deepEqual(subset(await call('GET', '/me/profile', t), s.profile), s.profile); ok('profil relu à l’identique');
  assert.deepEqual((await call('GET', '/planner/plans', t)).items.map((p) => p.id).sort(), s.plans.items.map((p) => p.id).sort()); ok('plans relus');
  const plan = await call('POST', '/planner/plans', t, { intent: 'Un musée dans 4 jours' });
  assert.ok(plan.id); ok('nouveau plan créé');
  await call('POST', `/places/${s.placeId}/reports`, t, { type: 'OTHER', description: 'Porte lourde' }); ok('nouveau signalement');
  await call('DELETE', '/me', t, { password }); ok('compte supprimé');
  console.log(`  ${done} contrôles réussis.`);
}
/** Champs présents avant ; les nouveaux champs ne comptent pas comme une différence. */
function subset(now, before) {
  if (Array.isArray(before) || before === null || typeof before !== 'object') return now;
  return Object.fromEntries(Object.keys(before).map((k) => [k, subset(now?.[k], before[k])]));
}
