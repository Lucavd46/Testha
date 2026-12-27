// Construit mobile/assets/demo/snapshot.json : données du « mode essai » de l'application.
//
// Tout est fictif : lieux de démonstration (isDemo), compte et proches inventés. Les réponses sont celles
// de la vraie API locale, enregistrées telles quelles ; rien n'est écrit à la main.
//
// Usage (base de développement jetable, après `npm run db:seed`, API locale démarrée) :
//   node tools/demo/capture.mjs [http://localhost:3000]
import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';

const host = process.argv[2] ?? 'http://localhost:3000';
if (!/^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(host)) throw new Error('API locale uniquement : ce script crée des comptes fictifs.');
const base = `${host}/api/v1`;

async function call(token, method, path, body) {
  const res = await fetch(base + path, { method, headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined });
  const text = await res.text();
  if (!res.ok) throw new Error(`${method} ${path} → ${res.status} ${text}`);
  return text ? JSON.parse(text) : null;
}
const user = (token) => ({ get: (p) => call(token, 'GET', p), post: (p, b = {}) => call(token, 'POST', p, b), put: (p, b = {}) => call(token, 'PUT', p, b), patch: (p, b) => call(token, 'PATCH', p, b) });

const pad = (n) => String(n).padStart(2, '0');
const localDate = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const now = new Date();
const monday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - ((now.getDay() + 6) % 7));
/** Jour de la semaine de capture (0 = lundi) + n semaines, à une heure locale. */
const at = (day, h, m = 0) => new Date(monday.getFullYear(), monday.getMonth(), monday.getDate() + day, h, m);
const iso = (d) => d.toISOString();

async function account(name) {
  const r = await call(null, 'POST', '/auth/register', { email: `essai-${randomUUID()}@test.invalid`, password: 'EssaiUnlimited2026', displayName: name, acceptPrivacy: true, confirmMinAge: 15 });
  return user(r.accessToken);
}

const me = await account('Alex (essai)');
await me.patch('/me/profile', {
  needsConsent: (await me.get('/me/consents/needs')).version,
  city: 'Paris', mobilityModes: ['electric_wheelchair'], transportPrefs: ['adapted_transport', 'taxi'], interests: ['concerts', 'restaurants', 'cinema'], onboardingCompleted: true,
  sensitive: { accessNeeds: ['step_free_entrance', 'accessible_toilet', 'wide_door', 'pmr_seating'], essentialNeeds: ['step_free_entrance', 'accessible_toilet'], minDoorWidthCm: 85, needsCompanion: true, prepTimeMinutes: 45 },
});

// Planning : une aide, trois routines (chaque semaine), quelques rendez-vous répétés sur cinq semaines.
const helper = await me.post('/life/helpers', { name: 'Nadia (fictive)', role: 'CAREGIVER', availabilities: [1, 2, 3, 4, 5].map((weekday) => ({ weekday, startTime: '07:00', endTime: '20:00' })) });
const startsOn = localDate(monday);
await me.post('/life/routines', { title: 'Aide au lever', category: 'HUMAN_AID', freq: 'WEEKLY', byWeekday: [1, 2, 3, 4, 5], startTime: '07:30', durationMinutes: 45, startsOn, helperId: helper.id, reminderMinutes: [15] });
await me.post('/life/routines', { title: 'Kiné', category: 'CARE', prescribed: true, freq: 'WEEKLY', byWeekday: [1, 4], startTime: '09:00', durationMinutes: 60, startsOn, prepMinutes: 15, reminderMinutes: [60] });
await me.post('/life/routines', { title: 'Lecture au calme', category: 'PERSONAL', isFixed: false, freq: 'DAILY', startTime: '18:00', durationMinutes: 30, startsOn, reminderMinutes: [10] });
for (let w = 0; w < 5; w++) {
  await me.post('/calendar', { title: 'Café avec Sam', category: 'PERSONAL', startAt: iso(at(w * 7 + 3, 9, 30)), endAt: iso(at(w * 7 + 3, 10, 30)), location: 'Chez Margot', reminderMinutes: [60] });
  await me.post('/calendar', { title: 'Cours de design', category: 'STUDY', startAt: iso(at(w * 7 + 1, 14)), endAt: iso(at(w * 7 + 1, 16)), prepMinutes: 30, reminderMinutes: [60] });
}

// Sortie préparée par Freedom Planner.
const draft = await me.post('/planner/plans', { intent: 'Je veux aller à un concert samedi prochain soir avec mes amis' });

// « Un imprévu ? » : les solutions réelles pour chaque imprévu seul, et le brouillon que chacune crée.
const fallbacks = {};
for (const issue of ['transport', 'companion', 'place']) {
  const path = `/planner/plans/${draft.id}/fallbacks`;
  const answer = await me.post(path, { issues: [issue] });
  const plans = {};
  for (const s of answer.solutions) {
    const p = await me.post(`${path}/apply`, { issues: [issue], solutionId: s.id });
    plans[s.id] = { ...p, alerts: [] };
    await me.post(`/planner/plans/${p.id}/cancel`);
  }
  fallbacks[issue] = { answer, plans };
}

// « Vérifier ma sortie » : le plan d'essai et chaque lieu fictif, avec les mêmes réponses.
const outingChecks = {};
const door = { leaveAt: '22:15', tripMinutes: 25, comfortMinutes: 15, returnBy: '23:30' };
outingChecks[draft.id] = await me.post('/planner/outing-checks', { planId: draft.id, door: { tripMinutes: 25, comfortMinutes: 15, returnBy: '23:30' } });
for (const p of (await me.get('/places?dataset=demo&limit=100')).items) outingChecks[p.id] = await me.post('/planner/outing-checks', { placeId: p.id, date: localDate(at(12, 12)), startTime: '19:30', door });

// Idées du week-end suivant la capture : lieux fictifs seulement, mêmes calculs que pour les vraies sorties.
await me.put('/ideas/settings', { budgetCents: 4500, reserveCents: null, maxTripMinutes: null, costs: { outbound: 400, inbound: 800, companion: 600, fees: 0 } });
const ideas = await me.post('/ideas/search', { window: 'weekend', dataset: 'demo' });
if (ideas.ideas.some((i) => !i.isDemo)) throw new Error('Une idée réelle est présente dans le mode essai.');

// Freedom Pass, démarche, Copilot.
await me.put('/pass', { identity: { firstName: 'Alex' }, mobility: { modes: ['electric_wheelchair'], details: null }, access: { needs: ['step_free_entrance', 'accessible_toilet'], details: null }, support: { needs: ['help_with_doors'], details: null }, communication: { prefs: ['speak_to_me_directly', 'ask_before_helping'], languages: ['Français'], details: null }, practical: { items: [] } });
const adminCase = await me.post('/admin/cases', { kind: 'AAH', status: 'SUBMITTED', submittedOn: localDate(at(-20, 12)) });
await me.post(`/admin/cases/${adminCase.id}/deadlines`, { label: 'Rappeler l’accueil (essai)', dueOn: localDate(at(8, 12)) });
await me.patch('/copilot/settings', { permissions: { together: true, admin: true } });
await me.post('/copilot/memory', { content: 'Je préfère les sorties en fin d’après-midi', kind: 'PREFERENCE' });

// Freedom Together : une amie, une invitation reçue, un groupe avec sortie, sondage et messages.
const rules = await me.get('/together/rules');
const join = async (u, alias) => (await u.put('/together/me', { alias, interests: ['concerts', 'cinema'], discoverable: true, acceptPublicProfile: true, birth: { year: 1990, month: 6 }, acceptRules: rules.version })).id;
const [sam, lina] = [await account('Sam'), await account('Lina')];
const myId = await join(me, 'Alex essai');
await join(sam, 'Sam essai');
await join(lina, 'Lina essai');
for (const u of [sam, lina]) await u.post('/together/invitations', { profileId: myId });
const friend = (await me.get('/together')).connections.find((c) => c.profile.alias === 'Sam essai');
await me.post(`/together/connections/${friend.id}/accept`);
await sam.post(`/together/connections/${friend.id}/messages`, { clientId: randomUUID(), content: 'Coucou ! Ça te dit un concert bientôt ?' });
await me.post(`/together/connections/${friend.id}/messages`, { clientId: randomUUID(), content: 'Avec plaisir, il me faut une entrée sans marche.' });
await sam.post(`/together/connections/${friend.id}/messages`, { clientId: randomUUID(), content: 'Je crée un groupe pour s’organiser.' });
const group = `/together/groups/${(await sam.post('/together/groups', { clientId: randomUUID(), name: 'Sorties du samedi' })).id}`;
await sam.post(`${group}/invitations`, { profileId: myId });
await me.post(`${group}/accept`);
await sam.post(`${group}/messages`, { clientId: randomUUID(), content: 'Bienvenue ! On vote pour l’activité ?' });
await sam.post(`${group}/polls`, { clientId: randomUUID(), kind: 'ACTIVITY', title: 'On fait quoi samedi ?', multiple: false, options: [{ label: 'Concert' }, { label: 'Cinéma' }] });
const outing = `${group}/outings/${(await sam.post(`${group}/outings`, { clientId: randomUUID(), title: 'Ciné entre amis', location: 'Cinéma Les Lucioles', startAt: iso(at(15, 18)) })).id}`;
await sam.post(`${outing}/tasks`, { clientId: randomUUID(), label: 'Réserver les places PMR' }).catch((e) => console.warn(String(e)));

// ── Lecture : chaque réponse GET est enregistrée par chemin ──
const get = {};
const record = async (path) => (get[path] = await me.get(path));
for (const p of ['/me/profile', '/me/consents/needs', '/auth/privacy', '/me/sessions', '/home', '/favorites', '/planner/plans', `/planner/plans/${draft.id}`, `/planner/plans/${draft.id}/questions`, '/events/facets', '/events/favorites', '/move/source', '/move/obstacles', '/life/routines', '/life/helpers', '/life/shares', '/pass', '/pass/shares', '/pass/suggestions', '/admin/guide', '/admin/cases', `/admin/cases/${adminCase.id}`, '/copilot/settings', '/copilot/memory', '/copilot/briefing', '/together', '/together/rules', '/together/sanctions', '/together/discover', '/together/groups', group, `${group}/messages`, `${group}/polls`, outing, `/together/connections/${friend.id}/thread`, '/together/notifications', '/together/activity']) await record(p);
get['/places'] = await me.get('/places?dataset=demo&limit=100');
for (const p of get['/places'].items) await record(`/places/${p.id}`);
get['/events'] = { ...(await me.get('/events')), items: [], total: 0 };
get['/assistant/conversations'] = { items: [] };
if (get['/places'].items.some((p) => !p.isDemo)) throw new Error('Un lieu réel est présent : le mode essai ne contient que des lieux fictifs.');

// Planning sur cinq semaines, résumés de chaque jour.
const from = at(0, 0);
const agenda = await me.get(`/life/agenda?from=${iso(from)}&to=${iso(at(35, 0))}`);
const days = {};
for (let d = 0; d < 35; d++) days[localDate(at(d, 12))] = await me.get(`/life/day?date=${localDate(at(d, 12))}`);
const reminders = await me.get(`/life/reminders?from=${iso(from)}&to=${iso(at(14, 0))}`);
const reminders2 = await me.get(`/life/reminders?from=${iso(at(14, 0))}&to=${iso(at(28, 0))}`);
reminders.reminders.push(...reminders2.reminders);

// Copilot : réponses réelles à quelques phrases ; l'app dit clairement qu'elle ne connaît que celles-ci.
const chat = [];
for (const [keys, message] of [
  [['restaurant', 'manger'], 'Trouve-moi un restaurant accessible'],
  [['semaine', 'planning', 'journée', 'journee'], 'Ma semaine'],
  [['concert', 'sortie', 'sortir'], 'Je veux aller à un concert samedi prochain soir'],
]) chat.push({ keys, message, response: await me.post('/assistant/messages', { message }) });

// Mots relatifs au jour de capture → date complète, que l'app décale ensuite avec les autres dates.
const dayText = (d) => d.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });
const plain = (v) => {
  if (typeof v === 'string') return v.replace(/· demain$/, `· ${dayText(at(((now.getDay() + 6) % 7) + 1, 12))}`).replace(/^demain$/, dayText(at(((now.getDay() + 6) % 7) + 1, 12)));
  if (Array.isArray(v)) return v.map(plain);
  return v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, plain(x)])) : v;
};
const today = days[localDate(now)];
const cap = (t) => t[0].toUpperCase() + t.slice(1);
today.lines = today.lines.map((l) => l.replace(/^Aujourd’hui/, cap(dayText(now))));

const out = new URL('../../mobile/assets/demo/snapshot.json', import.meta.url);
mkdirSync(new URL('.', out), { recursive: true });
writeFileSync(out, JSON.stringify(plain({ monday: localDate(monday), capturedAt: now.toISOString(), get, agenda, days, reminders, chat, fallbacks, outingChecks, ideas })) + '\n');
console.log(`Enregistré : ${Object.keys(get).length} chemins, ${agenda.items.length} éléments de planning, ${reminders.reminders.length} rappels.`);
