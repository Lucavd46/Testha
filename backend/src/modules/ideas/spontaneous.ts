import { z } from 'zod';
import { config } from '../../config';
import { HttpError } from '../../lib/errors';
import { addLocalDays, atLocalTime, fmtHm, isoInZone, localDateStr, startOfLocalDay } from '../../lib/tz';
import { isImmovable } from '../calendar/conflicts';
import { loadSlots } from '../calendar/routes';
import { soonestArrival } from '../move/service';
import { findStop } from '../move/transit';
import { personalMargin } from '../outing/reviews';
import { usesWheelchair } from '../places/accessibility';
import { afterStart, type DoorSettings } from '../planner/doorToDoor';
import { ACTIVITY, checkOuting, usualDurations, type OutingCheckInput } from '../planner/outingCheck';
import { getFullProfile, type FullProfile } from '../profile/service';
import { budgetOf, cents, euros, publishedCents, type BudgetView } from './budget';
import { openingAt } from './hours';
import { readNotes } from './notes';
import { gatherCandidates, hm, norm, pretty, tripOf, type Candidate } from './search';

/**
 * « J'ai deux heures » : combien de temps reste-t-il vraiment sur place, et qu'est-ce qui y tient ?
 *
 *  - une durée inconnue reste inconnue : un aller inconnu est demandé, un retour inconnu met l'option à part ;
 *  - chaque option est un vrai calcul porte à porte (planner/outingCheck.ts), repris tel quel par « Vérifier ma sortie » ;
 *  - « ce que cela débloque » est recalculé pour chaque changement proposé, jamais supposé ;
 *  - aucune position n'est lue : le départ et le retour se choisissent à la main.
 */
const MIN = 60_000;
const minutes = (max: number) => z.number().int().min(0).max(max);
const label = z.string().trim().min(1).max(60).nullable().optional();
const stopId = z.string().min(1).max(40).nullable().optional();
export const spontaneousSchema = z
  .object({
    dataset: z.enum(['real', 'demo']).default('real'),
    /** Début du temps libre ; absent : maintenant. */
    startAt: hm.nullable().optional(),
    minutes: z.number().int().min(30).max(720).default(120),
    prepMinutes: minutes(300).optional(),
    transport: z.enum(['public_transport', 'adapted_transport', 'taxi', 'car', 'walking', 'driven_by_relative']).optional(),
    tripMinutes: minutes(360).nullable().optional(),
    /** Absent : comme l'aller, si l'on rentre au point de départ ; null : inconnu. */
    tripBackMinutes: minutes(360).nullable().optional(),
    homeToStopMinutes: minutes(120).nullable().optional(),
    stopToHomeMinutes: minutes(120).nullable().optional(),
    waitMinutes: minutes(180).optional(),
    marginMinutes: minutes(180).optional(),
    minStayMinutes: z.number().int().min(5).max(480).default(45),
    /** Point de départ choisi à la main : un arrêt, ou un simple nom. */
    departStopId: stopId,
    departLabel: label,
    /** Point de retour, s'il diffère du départ. */
    returnElsewhere: z.boolean().default(false),
    returnStopId: stopId,
    returnLabel: label,
    budgetCents: cents.nullable().optional(),
    withCompanion: z.boolean().optional(),
  })
  .strict();
export type SpontaneousInput = z.input<typeof spontaneousSchema>;

export interface FreeWindow {
  /** Temps sur place ; null si une durée manque. Peut être négatif : le trajet seul ne tient pas. */
  onSiteMinutes: number | null;
  startsAt: Date | null;
  leaveBy: Date | null;
  homeBy: Date | null;
}
/** Tout est en instants : un changement d'heure ne fausse pas une durée. */
export function freeWindow(i: { from: Date; to: Date; prep: number; trip: number | null; wait: number; back: number | null; margin: number }): FreeWindow {
  const startsAt = i.trip == null ? null : new Date(i.from.getTime() + (i.prep + i.trip + i.wait) * MIN);
  const homeBy = new Date(i.to.getTime() - i.margin * MIN);
  const leaveBy = i.back == null ? null : new Date(homeBy.getTime() - i.back * MIN);
  return { startsAt, leaveBy, homeBy, onSiteMinutes: startsAt && leaveBy ? Math.floor((leaveBy.getTime() - startsAt.getTime()) / MIN) : null };
}

type Field = 'prepMinutes' | 'homeToStopMinutes' | 'tripMinutes' | 'waitMinutes' | 'minStayMinutes' | 'tripBackMinutes' | 'stopToHomeMinutes' | 'marginMinutes';
/** D'où vient une durée. `calculated` : horaires publiés, différente pour chaque lieu. */
type Source = 'you' | 'profile' | 'last' | 'same' | 'default' | 'calculated' | 'unknown';
interface Assumption {
  field: Field;
  label: string;
  minutes: number | null;
  source: Source;
}
type Why = 'time' | 'departure' | 'return' | 'access' | 'closed' | 'engagement' | 'budget' | 'dismissed';
interface Option {
  key: string;
  title: string;
  venue: string;
  isDemo: boolean;
  favorite: boolean;
  category: string;
  verdict: 'ok' | 'to_confirm';
  leaveHome: string | null;
  leaveStop: string | null;
  startsAt: string;
  leaveBy: string | null;
  home: string | null;
  onSiteMinutes: number | null;
  neededMinutes: number;
  tripMinutes: number | null;
  transport: string;
  returnText: string | null;
  toCheck: string[];
  budget: BudgetView;
  /** Demande exacte pour « Vérifier ma sortie » : rien à ressaisir. */
  check: OutingCheckInput;
}
type Judged = { c: Candidate; out: { filter: Why; text: string; short?: number; budgetCents?: number } | null; option: Option | null; onSite: number | null };

const MAX = 3;
const DEFAULT_WAIT = 15;
const DEFAULT_MARGIN = 10;
const DEFAULT_PREP = 30;
const LABELS: Record<Field, string> = {
  prepMinutes: 'Préparation', homeToStopMinutes: 'Du départ à l’arrêt', tripMinutes: 'Aller', waitMinutes: 'Attente et installation', minStayMinutes: 'Au moins sur place',
  tripBackMinutes: 'Retour', stopToHomeMinutes: 'De l’arrêt au retour', marginMinutes: 'Marge avant la fin',
};
const ASK: Partial<Record<Field, string>> = {
  tripMinutes: 'Combien de temps dure l’aller, de porte à porte ?',
  homeToStopMinutes: 'Combien de temps faut-il jusqu’à votre arrêt ?',
  tripBackMinutes: 'Combien de temps dure le retour ?',
  stopToHomeMinutes: 'Combien de temps faut-il de l’arrêt jusqu’à chez vous ?',
};

export async function findSpontaneous(userId: string, raw: SpontaneousInput, now = new Date(), known?: FullProfile) {
  const input = spontaneousSchema.parse(raw);
  const saved = known ?? (await getFullProfile(userId));
  const tz = saved.timeZone;
  if (!saved.city) throw new HttpError(422, 'city_needed', 'Indiquez votre ville pour trouver des idées près de vous');
  for (const id of [input.departStopId, input.returnStopId]) if (id && !findStop(id)) throw new HttpError(422, 'stop_unknown', 'Cet arrêt n’est plus connu : choisissez-en un autre');
  const [{ settings, notes }, personal] = await Promise.all([readNotes(userId), personalMargin(userId)]);
  const last = await usualDurations(userId, personal?.marginResetAt);
  const local = (d: Date | null) => d && isoInZone(d.toISOString(), tz);
  const budgetCents = input.budgetCents !== undefined ? input.budgetCents : settings.budgetCents;
  const withCompanion = input.withCompanion ?? saved.sensitive.needsCompanion;

  // ── Fenêtre : du temps dit par la personne, borné par ce qui ne bouge pas ──
  const nowMin = new Date(Math.ceil(now.getTime() / MIN) * MIN);
  let from = nowMin;
  if (input.startAt) {
    from = atLocalTime(startOfLocalDay(now, tz), input.startAt, tz);
    // « 00:30 » dit à 23 h : la nuit qui vient. Une heure passée dans la journée reste refusée.
    if (from.getTime() < now.getTime() - 5 * MIN && now.getTime() - from.getTime() > 12 * 3600_000) from = atLocalTime(addLocalDays(startOfLocalDay(now, tz), 1, tz), input.startAt, tz);
    if (from.getTime() < now.getTime() - 5 * MIN) throw new HttpError(422, 'departure_passed', 'Cette heure est déjà passée');
    if (from < nowMin) from = nowMin;
  }
  const { slots } = await loadSlots(userId, from, new Date(from.getTime() + 24 * 3600_000));
  const fixed = slots.filter((s) => isImmovable(s) || !s.virtual).sort((a, b) => +a.startAt - +b.startAt);
  const notices: string[] = [];
  const asked = from;
  for (const s of fixed) if (s.startAt <= from && s.endAt > from) {
    from = s.endAt;
    notices.push(`Le temps commence après « ${s.title} », à ${pretty(from, tz)}.`);
  }
  const next = fixed.find((s) => s.startAt > from) ?? null;
  const wantedEnd = (m: number) => new Date(asked.getTime() + m * MIN);
  const profileEnd = saved.sensitive.returnBy ? afterStart(saved.sensitive.returnBy, from, tz) : null;
  const hardEnd = [next?.startAt, profileEnd].filter((d): d is Date => !!d).sort((a, b) => +a - +b)[0] ?? null;
  const endOf = (m: number) => (hardEnd && hardEnd < wantedEnd(m) ? hardEnd : wantedEnd(m));
  if (hardEnd && hardEnd < wantedEnd(input.minutes)) notices.push(next && +hardEnd === +next.startAt ? `Le temps s’arrête à ${pretty(hardEnd, tz)}, avant « ${next.title} ».` : `Le temps s’arrête à ${pretty(hardEnd, tz)}, votre heure limite de retour.`);

  // ── Hypothèses : chacune dit d'où elle vient ──
  const mode = input.transport ?? saved.transportPrefs[0] ?? 'public_transport';
  const elsewhere = !!(input.departStopId || input.departLabel);
  const departStop = input.departStopId ?? (input.departLabel ? null : saved.sensitive.homeStopId);
  const calculated = mode === 'public_transport' && !!findStop(departStop);
  const returnStop = input.returnElsewhere ? (input.returnStopId ?? null) : null;
  /** Rentrer ailleurs sans arrêt connu : le retour n'a pas d'horaire publié. */
  const backByRoad = !calculated || (input.returnElsewhere && !returnStop);
  const pick = <T extends number | null>(field: Field, ...from: [T | undefined, Source][]): Assumption => {
    const hit = from.find(([v]) => v != null);
    return { field, label: LABELS[field], minutes: hit ? (hit[0] as number) : null, source: hit ? hit[1] : 'unknown' };
  };
  const list: Assumption[] = [
    pick('prepMinutes', [input.prepMinutes, 'you'], [saved.sensitive.prepTimeMinutes, 'profile'], [DEFAULT_PREP, 'default']),
    ...(calculated
      ? [pick('homeToStopMinutes', [input.homeToStopMinutes, 'you'], [input.departStopId ? 0 : (last?.homeToStopMinutes ?? null), input.departStopId ? 'default' : 'last']), { field: 'tripMinutes' as const, label: LABELS.tripMinutes, minutes: null, source: 'calculated' as const }]
      : [pick('tripMinutes', [input.tripMinutes, 'you'])]),
    pick('waitMinutes', [input.waitMinutes, 'you'], [last?.settleMinutes, 'last'], [DEFAULT_WAIT, 'default']),
    { field: 'minStayMinutes', label: LABELS.minStayMinutes, minutes: input.minStayMinutes, source: raw.minStayMinutes === undefined ? 'default' : 'you' },
    ...(backByRoad
      ? [pick('tripBackMinutes', [input.tripBackMinutes, 'you'], [input.returnElsewhere || input.tripBackMinutes === null ? null : (input.tripMinutes ?? null), 'same'])]
      : [
          { field: 'tripBackMinutes' as const, label: LABELS.tripBackMinutes, minutes: null, source: 'calculated' as const },
          pick('stopToHomeMinutes', [input.stopToHomeMinutes, 'you'], [returnStop ? 0 : input.departStopId && !input.returnElsewhere ? 0 : (last?.stopToHomeMinutes ?? null), returnStop || input.departStopId ? 'default' : 'last']),
        ]),
    pick('marginMinutes', [input.marginMinutes, 'you'], [personal?.marginMinutes, 'profile'], [last?.comfortMinutes, 'last'], [DEFAULT_MARGIN, 'default']),
  ];
  const val = (f: Field) => list.find((a) => a.field === f)?.minutes ?? null;
  const missing = list.filter((a) => a.source === 'unknown').map((a) => ({ field: a.field, text: ASK[a.field]!, blocking: a.field === 'tripMinutes' || a.field === 'homeToStopMinutes' }));
  const mustAnswer = missing.some((q) => q.blocking);
  const base = { from, prep: val('prepMinutes')!, wait: val('waitMinutes')! };

  const w = freeWindow({ ...base, to: endOf(input.minutes), trip: val('tripMinutes'), back: backByRoad ? val('tripBackMinutes') : null, margin: val('marginMinutes')! });
  const profile: FullProfile = { ...saved, transportPrefs: [mode], sensitive: { ...saved.sensitive, homeStopId: calculated ? departStop : null } };
  const candidates = mustAnswer || endOf(input.minutes) <= from ? [] : await gatherCandidates({ userId, saved, dataset: input.dataset, from, to: endOf(input.minutes), now });
  const plain = { minutes: input.minutes, margin: val('marginMinutes')!, stay: input.minStayMinutes, budgetCents };
  type Try = typeof plain;
  const judged = await all(candidates, plain);

  const fits = judged.filter((j) => j.option).sort((a, b) => rank(a) - rank(b) || (b.onSite ?? 0) - (a.onSite ?? 0) || a.c.title.localeCompare(b.c.title));
  const good = distinct(fits.filter((j) => j.onSite != null)).map((j) => j.option!);
  const unsure = distinct(fits.filter((j) => j.onSite == null)).map((j) => j.option!);
  const out = judged.filter((j) => j.out);

  return {
    timeZone: tz,
    city: saved.city,
    dataset: input.dataset,
    demoAvailable: config.SHOW_DEMO_DATA,
    transport: mode,
    window: {
      from: local(from)!, to: local(endOf(input.minutes))!, minutes: Math.max(0, Math.floor((+endOf(input.minutes) - +from) / MIN)), askedMinutes: input.minutes,
      /** Connus tout de suite avec des durées dites ; null quand chaque lieu a son propre trajet. */
      onSiteMinutes: w.onSiteMinutes, startsAt: local(w.startsAt), leaveBy: local(w.leaveBy), homeBy: local(w.homeBy),
    },
    notices,
    depart: { label: input.departLabel ?? null, stop: calculated ? findStop(departStop)!.stop.name : null, usual: !elsewhere },
    back: { label: input.returnElsewhere ? (input.returnLabel ?? null) : null, stop: returnStop && calculated ? findStop(returnStop)!.stop.name : null, same: !input.returnElsewhere },
    assumptions: list,
    questions: missing,
    budget: { capCents: budgetCents, withCompanion },
    options: good,
    toCheck: unsure,
    excluded: out.slice(0, 12).map((j) => ({ key: j.c.key, title: j.c.title, venue: j.c.venue, isDemo: j.c.isDemo, filter: j.out!.filter, text: j.out!.text })),
    unlocks: await unlocks(),
    note: 'Rien n’est réservé ni ajouté à votre planning, et aucune position n’est lue. Les horaires et les prix viennent des sources citées ou de vous.',
  };

  async function all(cs: Candidate[], t: Try) {
    const r: Judged[] = [];
    for (let i = 0; i < cs.length; i += 4) r.push(...(await Promise.all(cs.slice(i, i + 4).map((c) => judge(c, t)))));
    return r;
  }
  function rank(j: Judged) {
    const o = j.option!;
    return (o.verdict === 'ok' ? 0 : 8) + (o.budget.state === 'incomplete' ? 2 : 0) + (o.favorite ? 0 : 1);
  }
  /** Des options vraiment différentes : un lieu une seule fois, et des types variés d'abord. */
  function distinct(js: Judged[]) {
    const places = new Set<string>(), kinds = new Set<string>();
    const unique = js.filter((j) => !places.has(norm(j.c.venue)) && !!places.add(norm(j.c.venue)));
    const varied = unique.filter((j) => !kinds.has(j.c.category) && !!kinds.add(j.c.category));
    return [...varied, ...unique.filter((j) => !varied.includes(j))].slice(0, MAX);
  }

  /** Une seule hypothèse à la fois, avec ce qu'elle débloque vraiment : tout est recalculé. */
  async function unlocks() {
    const late = out.filter((j) => j.out!.short != null).sort((a, b) => a.out!.short! - b.out!.short!).slice(0, 8);
    const tries: { field: string; label: string; change: SpontaneousInput; t: Try; on: Judged[] }[] = [];
    const s = late[0]?.out!.short;
    if (s != null) {
      const more = Math.ceil(s / 15) * 15;
      if (input.minutes + more <= 720 && +endOf(input.minutes + more) - +endOf(input.minutes) >= s * MIN) tries.push({ field: 'minutes', label: `Avoir ${more} min de plus`, change: { minutes: input.minutes + more }, t: { ...plain, minutes: input.minutes + more }, on: late });
      const visit = late.find((j) => j.c.kind === 'place' && (j.onSite ?? 0) >= 10);
      if (visit) tries.push({ field: 'minStayMinutes', label: `Rester ${visit.onSite} min au lieu de ${input.minStayMinutes}`, change: { minStayMinutes: visit.onSite! }, t: { ...plain, stay: visit.onSite! }, on: late });
      if (s <= plain.margin) tries.push({ field: 'marginMinutes', label: `Garder ${plain.margin - s} min de marge au lieu de ${plain.margin}`, change: { marginMinutes: plain.margin - s }, t: { ...plain, margin: plain.margin - s }, on: late });
    }
    const dear = out.filter((j) => j.out!.budgetCents != null).slice(0, 8);
    if (dear.length) {
      const cap = Math.min(...dear.map((j) => j.out!.budgetCents!));
      tries.push({ field: 'budgetCents', label: `Monter le budget à ${euros(cap)}`, change: { budgetCents: cap }, t: { ...plain, budgetCents: cap }, on: dear });
    }
    const r = [];
    for (const x of tries) {
      const freed = (await all(x.on.map((j) => j.c), x.t)).filter((j) => j.option);
      if (freed.length) r.push({ field: x.field, label: x.label, change: x.change, count: freed.length, titles: freed.slice(0, 3).map((j) => j.c.title) });
    }
    return r;
  }

  async function judge(c: Candidate, t: Try): Promise<Judged> {
    const no = (filter: Why, text: string, o: { short?: number; onSite?: number | null; budgetCents?: number } = {}): Judged => ({ c, option: null, onSite: o.onSite ?? null, out: { filter, text, short: o.short, budgetCents: o.budgetCents } });
    const note = notes.get(c.key);
    if (note?.dismissed) return no('dismissed', 'Vous avez écarté cette idée.');
    const end = endOf(t.minutes);
    let ready: Date | null;
    if (calculated) {
      const a = soonestArrival(profile, { lat: c.lat, lon: c.lon, name: c.title }, new Date(from.getTime() + (base.prep + val('homeToStopMinutes')!) * MIN));
      ready = a && new Date(Math.ceil(a.getTime() / MIN) * MIN + base.wait * MIN);
      if (!ready) return no('departure', 'Aucun trajet publié trouvé vers ce lieu à ce moment.');
    } else ready = freeWindow({ ...base, to: end, trip: val('tripMinutes'), back: null, margin: t.margin }).startsAt!;
    if (c.startsAt && c.startsAt < ready) return no('departure', `Commence à ${pretty(c.startsAt, tz)}, avant votre arrivée possible à ${pretty(ready, tz)}.`);
    const start = c.startsAt ?? ready;

    // Durée à prévoir : celle de l'événement si elle est publiée ; sinon le minimum choisi par la personne.
    const span = c.startsAt && c.endsAt ? (+c.endsAt - +c.startsAt) / MIN : null;
    const published = span != null && span > 0 && span <= 12 * 60;
    const need = published ? Math.ceil(span) : c.startsAt ? (ACTIVITY[c.category]?.minutes ?? 120) : t.stay;
    const fit = (free: number | null) => `Il reste ${Math.max(0, free ?? 0)} min sur place, il en faut ${need}${c.startsAt && !published ? ' (durée habituelle, non publiée)' : ''}.`;
    const homeBy = +end - t.margin * MIN;
    if (+start + need * MIN > homeBy) {
      const free = Math.floor((homeBy - +start) / MIN);
      return no('time', `${free <= 0 ? 'Le trajet prend déjà tout le temps disponible.' : `${fit(free)} Le retour n’est même pas compté.`}`);
    }
    const door: DoorSettings = {
      prepMinutes: base.prep, settleMinutes: base.wait, comfortMinutes: t.margin, returnBy: fmtHm(end, tz),
      ...(calculated ? { homeToStopMinutes: val('homeToStopMinutes'), ...(input.departStopId ? { departStopId: input.departStopId } : {}) } : { tripMinutes: val('tripMinutes') }),
      ...(backByRoad ? (list.find((a) => a.field === 'tripBackMinutes')!.source === 'same' ? {} : { tripBackMinutes: val('tripBackMinutes') }) : { stopToHomeMinutes: val('stopToHomeMinutes'), ...(returnStop ? { returnStopId: returnStop } : {}) }),
      ...(input.departLabel ? { departLabel: input.departLabel } : {}),
      ...(input.returnElsewhere && input.returnLabel ? { returnLabel: input.returnLabel } : {}),
    };
    const subject: Partial<OutingCheckInput> = c.kind === 'culture' ? { cultureEventId: c.id } : c.kind === 'event' ? { placeId: c.placeId!, eventId: c.id } : { placeId: c.id, date: localDateStr(start, tz), startTime: fmtHm(start, tz) };
    const ask = (leave: Date) => ({ ...subject, transport: mode, door: { ...door, leaveAt: fmtHm(leave, tz) } }) as OutingCheckInput;
    const run = async (leave: Date) => {
      const check = ask(leave);
      const r = await checkOuting(userId, check, new Date(now.getTime() - MIN), profile);
      return { check, answer: r.answer, p: r.built.find((x) => x.mode === mode) ?? r.built[0] };
    };
    let r: Awaited<ReturnType<typeof run>>;
    try {
      r = await run(new Date(+start + need * MIN));
    } catch (e) {
      if (e instanceof HttpError && ['plan_expired', 'not_found', 'place_gone'].includes(e.code)) return no('time', 'Déjà commencé, passé ou retiré de la source.');
      throw e;
    }
    // Un événement de plusieurs jours peut avoir une autre heure que celle attendue : elle fait foi.
    if (+new Date(r.answer.startsAt) !== +start) return no('time', `Commence à ${pretty(new Date(r.answer.startsAt), tz)} : hors du temps choisi.`);
    if (!r.p) return no('return', 'Aucun trajet ni retour calculable.');
    if (input.dataset === 'real' && (c.isDemo || r.answer.place.isDemo)) return no('time', 'Donnée fictive.');

    // ── Temps sur place ──
    const unknownBack = backByRoad ? val('tripBackMinutes') == null : val('stopToHomeMinutes') == null;
    const blocked = (about: string) => r.p.issues.find((i) => i.level === 'blocking' && i.about === about);
    const noReturn = !backByRoad && !r.p.door.latestExit && !r.p.door.backAtStop;
    if (noReturn) return no('return', blocked('return')?.text ?? 'Aucun retour trouvé dans les horaires publiés.');
    if (unknownBack && r.p.door.state === 'late') return no('return', r.p.returnText!);
    let onSite: number | null = null;
    if (!unknownBack) {
      onSite = r.p.door.latestExit ? Math.floor((+new Date(r.p.door.latestExit) - +start) / MIN) : null;
      if (onSite == null || onSite < need) return no('time', onSite == null || onSite <= 0 ? 'Le trajet prend déjà tout le temps disponible.' : fit(onSite), onSite == null ? {} : { short: need - onSite, onSite });
    }
    const toCheck: string[] = [];
    if (c.kind === 'place') {
      const until = new Date(+start + (onSite ?? need) * MIN);
      const o = openingAt(c.openingHours, start, until, tz);
      if (o.state === 'closed') return no('closed', 'Fermé à l’heure d’arrivée, selon la source.');
      if (o.state === 'closes_during') {
        const open = Math.floor((+o.until! - +start) / MIN);
        if (open < need) return no('closed', `Ferme à ${pretty(o.until!, tz)} : ${open} min possibles sur place, il en faut ${need}.`);
        onSite = onSite == null ? null : open;
        toCheck.push(`Ferme à ${pretty(o.until!, tz)}, selon la source.`);
      }
      if (o.state === 'unknown') toCheck.push('Horaires d’ouverture inconnus : à vérifier.');
      if (c.category === 'CINEMA') toCheck.push('Heure et durée de la séance à vérifier.');
      // Rester jusqu'à l'heure limite pour repartir : c'est elle qui est montrée et reprise dans le plan.
      if (onSite != null && onSite > need) r = await run(new Date(+start + onSite * MIN));
    } else toCheck.push(published ? 'Horaire publié par l’organisateur, à revérifier avant de partir.' : 'Durée non publiée : durée habituelle supposée.');

    for (const [about, filter] of [['engagement', 'engagement'], ['access', 'access'], ['departure', 'departure'], ['arrival', 'departure']] as const) {
      const b = blocked(about);
      if (b) return no(filter, b.text);
    }
    if (r.answer.place.accessLevel === 'not_accessible' && usesWheelchair(profile.mobilityModes)) return no('access', 'Non accessible en fauteuil selon les informations connues.');
    if (!unknownBack && r.p.verdict === 'refused') return no('return', r.p.issues.find((i) => i.level === 'blocking')!.text);
    const budget = budgetOf({ capCents: t.budgetCents, reserveCents: settings.reserveCents, withCompanion, own: note?.costs, usual: settings.costs, ticketPublished: publishedCents(c.priceText) });
    if (budget.state === 'over') return no('budget', `Budget : ${budget.text}`, { budgetCents: budget.knownCents });
    if (unknownBack) toCheck.unshift('Durée du retour inconnue : impossible de dire à quelle heure repartir.');
    for (const i of r.p.issues) if (i.level !== 'blocking' && !(unknownBack && i.about === 'return')) toCheck.push(i.text);
    toCheck.push(...r.p.toConfirm.filter((x) => x !== r.p.returnText));
    if (budget.state === 'incomplete') toCheck.push(budget.text);
    const checks = [...new Set(toCheck)];
    const d = r.p.door;
    const z = (x: string | null) => x && isoInZone(x, tz);
    return {
      c, out: null, onSite,
      option: {
        key: c.key, title: c.title, venue: c.venue, isDemo: c.isDemo || r.answer.place.isDemo, favorite: c.favorite, category: c.category,
        verdict: r.p.verdict === 'ok' && !checks.length ? 'ok' : 'to_confirm',
        leaveHome: z(d.leaveHome), leaveStop: z(d.leaveStop), startsAt: local(start)!, leaveBy: onSite == null ? null : local(new Date(+start + onSite * MIN)), home: unknownBack ? null : z(d.home),
        onSiteMinutes: onSite, neededMinutes: need, tripMinutes: tripOf(r.p), transport: r.p.title, returnText: unknownBack ? null : r.p.returnText, toCheck: checks, budget, check: r.check,
      },
    };
  }
}
