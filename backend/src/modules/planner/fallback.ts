import { createHash } from 'node:crypto';
import type { Plan, Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { HttpError } from '../../lib/errors';
import { accord, plural } from '../../lib/plural';
import { addLocalDays, atLocalTime, fmtHm, startOfLocalDay } from '../../lib/tz';
import { eventVisibility } from '../events/routes';
import { alternativesAt, type Alternative } from '../move/networks';
import { getFullProfile, type FullProfile } from '../profile/service';
import { buildPlan, dayLabel, TRANSPORT_LABEL, type BuildOptions, type PlanAdjustments, type PlanContent } from './engine';

/**
 * « Un imprévu ? » : solutions de repli pour un plan, brouillon ou validé.
 *
 *  - chaque solution est un plan recalculé avec les règles habituelles, sur des lieux, horaires et numéros
 *    déjà connus : rien n'est inventé, et ses points à confirmer sont ceux du plan ;
 *  - une solution qui chevauche un soin, une aide ou un autre engagement non déplaçable est écartée, et c'est dit ;
 *  - rien n'est enregistré ici : voir /fallbacks/apply puis la validation habituelle (planner/routes.ts).
 */
export const ISSUES = ['transport', 'companion', 'place'] as const;
export type Issue = (typeof ISSUES)[number];
type Kind = 'transport' | 'departure' | 'without_companion' | 'place' | 'postpone' | 'combined';

export interface Fallback {
  id: string;
  kind: Kind;
  title: string;
  /** Ce qui change par rapport au plan d'origine. */
  changes: string[];
  toConfirm: string[];
  /** Numéros publiés utiles à cette solution. */
  contacts: { name: string; phone: string; source: string }[];
  window: NonNullable<PlanContent['window']>;
  /** Pour l'application : jamais renvoyé tel quel. */
  content: PlanContent;
  options: BuildOptions;
  intentText: string;
}

const MAX_PLACES = 3;
const MAX_POSTPONED = 2;
const MAX_SOLUTIONS = 6;
const MODE_ORDER = ['adapted_transport', 'taxi', 'car', 'driven_by_relative', 'public_transport'];
const MODE_TITLE: Record<string, string> = {
  public_transport: 'Prendre les transports en commun',
  adapted_transport: 'Réserver le transport adapté',
  taxi: 'Prendre un taxi accessible',
  car: 'Y aller en voiture',
  driven_by_relative: 'Demander à un proche de vous conduire',
};
const isInfoLine = (a: Alternative) => a.id.endsWith('_info');

/** Plans que ce brouillon remplace, de proche en proche (un repli peut lui-même être remplacé). */
export async function replacedPlanIds(userId: string, plan: Pick<Plan, 'id' | 'replacesId'>) {
  const ids: string[] = [];
  let next = plan.replacesId;
  while (next && next !== plan.id && !ids.includes(next) && ids.length < 20) {
    const p = await prisma.plan.findFirst({ where: { id: next, userId }, select: { id: true, replacesId: true } });
    if (!p) break;
    ids.push(p.id);
    next = p.replacesId;
  }
  return ids;
}

interface Variant {
  kind: Kind;
  title: string;
  options: BuildOptions;
  intentText?: string;
  contacts?: Alternative[];
}

/** Aide indispensable : dit par la personne, ou jamais précisé (par prudence). */
function companionEssential(profile: FullProfile) {
  const { needsCompanion, accessNeeds, essentialNeeds } = profile.sensitive;
  if (!needsCompanion && !accessNeeds.includes('companion_allowed')) return null;
  if (essentialNeeds === null) return 'Version sans votre accompagnant·e non proposée : vous n’avez pas indiqué si cette aide est indispensable (Profil › Besoins et routines).';
  return essentialNeeds.includes('companion_allowed') ? 'Version sans votre accompagnant·e non proposée : vous avez indiqué que cette aide est indispensable.' : null;
}

const touchesCare = (c: PlanContent) => c.steps.some((s) => (s.id === 'timing' || s.id === 'routines') && s.status === 'warning');

export async function findFallbacks(userId: string, plan: Plan, asked: Issue[], now = new Date()) {
  const shown = plan.content as unknown as PlanContent;
  if (plan.status === 'CANCELLED') throw new HttpError(409, 'cancelled', 'Ce plan a été annulé');
  if (!shown.place) throw new HttpError(422, 'plan_blocked', 'Ce plan n’a pas encore de lieu : reformulez votre envie');
  const startAt = shown.window ? new Date(shown.window.start) : atLocalTime(new Date(shown.intent.date), shown.intent.startTime, shown.timeZone);
  if (startAt <= now) {
    throw new HttpError(409, 'plan_expired', 'Cette sortie a déjà commencé ou est passée : le plan ne change plus. Pour rentrer, les numéros utiles sont dans « Trajet ».');
  }
  const profile = await getFullProfile(userId);
  const tz = profile.timeZone;
  const isCulture = !!shown.cultureEvent;
  const placeId = shown.place.placeId;
  const place = isCulture ? null : await prisma.place.findUnique({ where: { id: placeId }, select: { id: true, latitude: true, longitude: true } });
  // Lieu ou événement retiré : inutile de proposer d'y aller autrement.
  const eventGone = isCulture && !(await prisma.cultureEvent.findFirst({ where: { id: shown.cultureEvent!.id, ...eventVisibility(now) }, select: { id: true } }));
  const issues = [...new Set<Issue>([...asked, ...((!isCulture && !place) || eventGone ? (['place'] as const) : [])])];
  const has = (i: Issue) => issues.includes(i);

  const previous = shown.adjustments;
  const text = plan.intent;
  const intent = { ...shown.intent, date: new Date(shown.intent.date) };
  const ignorePlanIds = [plan.id, ...(await replacedPlanIds(userId, plan))];
  const mode = shown.travel?.method === 'calculated' ? 'public_transport' : (previous?.transport ?? MODE_ORDER.find((m) => profile.transportPrefs.includes(m)));
  const adjustments: PlanAdjustments = {
    ...previous,
    issues: [...new Set([...(previous?.issues ?? []), ...issues])],
    unavailableTransport: [...new Set([...(previous?.unavailableTransport ?? []), ...(has('transport') && mode ? [mode] : [])])],
    unavailablePlaces: [...new Set([...(previous?.unavailablePlaces ?? []), ...(has('place') && !isCulture ? [placeId] : [])])],
  };
  // Les horaires choisis pour l'ancien trajet ne valent plus pour un autre lieu, un autre mode ou un autre jour.
  const { arriveBy: _a, leaveAfter: _l, ...freeTimes } = adjustments;
  const base: BuildOptions = {
    now,
    intent,
    ignorePlanIds,
    onlyForced: true,
    adjustments: has('place') ? freeTimes : adjustments,
    ...(isCulture ? { cultureEventId: shown.cultureEvent!.id } : { forcePlaceId: placeId, forceEventId: shown.place.event?.id ?? null }),
  };
  const adjust = (o: BuildOptions, a: Partial<PlanAdjustments>): BuildOptions => ({ ...o, adjustments: { ...o.adjustments!, ...a } });
  const excluded: string[] = [];
  let careCount = 0;
  let blockedCount = 0;

  // ── Lieu ─────────────────────────────────────────────────────────────────────
  let bases: Variant[] = [{ kind: 'transport', title: '', options: base }];
  if (has('place')) bases = await otherPlaces();

  // ── Accompagnement ───────────────────────────────────────────────────────────
  const refused = has('companion') ? companionEssential(profile) : null;
  if (refused) excluded.push(refused);
  const companionOk = has('companion') && !refused;
  const hadCompanion = profile.sensitive.needsCompanion || profile.sensitive.accessNeeds.includes('companion_allowed');

  // ── Transport, lieu et accompagnement combinés ───────────────────────────────
  const variants: Variant[] = [];
  if (!refused) {
    for (const b of bases) {
      const alone = companionOk ? adjust(b.options, { withoutCompanion: true }) : b.options;
      const parts = [has('place') ? b.title : null, companionOk ? (hadCompanion ? 'Y aller sans votre accompagnant·e' : 'Y aller sans cette aide') : null].filter((x): x is string => !!x);
      if (!has('transport')) {
        variants.push({ ...b, kind: parts.length > 1 ? 'combined' : has('place') ? 'place' : 'without_companion', title: join(parts), options: alone });
        continue;
      }
      const here = b.options.forcePlaceId === placeId && !b.options.cultureEventId ? place : await positionOf(b.options);
      for (const t of transports(here)) {
        const all = [...parts, t.title];
        variants.push({ ...b, kind: all.length > 1 ? 'combined' : t.kind, title: join(all), options: adjust(alone, t.adj), contacts: t.contacts });
      }
    }
  }
  const [direct, postponed] = await Promise.all([evaluate(variants), postpone()]);
  const solutions = [...direct.slice(0, MAX_SOLUTIONS - Math.min(postponed.length, MAX_POSTPONED)), ...postponed];
  if (careCount) {
    excluded.push(`${plural(careCount, 'solution écartée', 'solutions écartées')} : ${accord(careCount, 'elle tombait', 'elles tombaient')} pendant un soin, une aide ou un engagement non déplaçable. L’application n’y touche pas.`);
  }
  if (blockedCount) excluded.push(`${plural(blockedCount, 'solution écartée', 'solutions écartées')} : un besoin indispensable n’y serait pas satisfait, ou le lieu n’est plus disponible.`);
  return {
    issues,
    placeGone: (!isCulture && !place) || eventGone,
    solutions,
    excluded,
    note: solutions.length
      ? 'Rien n’est changé pour l’instant. Votre choix crée un brouillon à relire ; votre plan et votre planning ne changent que si vous le validez.'
      : 'Aucune solution trouvée avec les informations connues d’UNLIMITED. Vous pouvez reporter cette sortie en créant un plan pour un autre jour, ou l’annuler.',
  };

  /** Recalcule chaque variante et ne garde que ce qui est réellement possible. */
  async function evaluate(list: Variant[], quiet = false): Promise<Fallback[]> {
    const contents = await Promise.all(list.map((v) => buildPlan(userId, v.intentText ?? text, profile, v.options)));
    const out: Fallback[] = [];
    list.forEach((v, i) => {
      const c = contents[i];
      const t = c.travel;
      if (!c.window || !c.place) return void (quiet || blockedCount++);
      if (touchesCare(c)) return void (quiet || careCount++);
      if (new Date(c.window.prepStart) <= now) return;
      if (v.kind === 'postpone' && c.conflictKeys?.length) return;
      if (v.options.adjustments?.transport === 'public_transport' && has('transport')) {
        // Un trajet n'est proposé que s'il est calculé, avec un retour, et sans arrêt déclaré non accessible.
        if (t?.method !== 'calculated' || !t.inbound) return;
        if (c.findings?.some((f) => f.state === 'obstacle' && f.topic === 'Accessibilité du trajet')) return;
      }
      if (v.kind === 'departure' && shown.window && c.window.departure === shown.window.departure && c.window.homeArrival === shown.window.homeArrival) return;
      const busy = c.findings?.find((f) => f.topic === 'Votre planning' && f.state === 'uncertain');
      const id = createHash('sha256')
        .update(JSON.stringify([v.kind, v.title, c.place.placeId, c.place.event?.id ?? null, c.cultureEvent?.id ?? null, c.window.departure, c.window.homeArrival]))
        .digest('hex')
        .slice(0, 12);
      out.push({
        id,
        kind: v.kind,
        title: v.title,
        changes: changes(c),
        toConfirm: [...new Set([...c.feasibilityReasons, ...(busy ? [busy.text] : [])])],
        contacts: (v.contacts ?? []).map((a) => ({ name: a.name, phone: a.phone, source: a.source })),
        window: c.window,
        content: c,
        options: v.options,
        intentText: v.intentText ?? text,
      });
    });
    return out;
  }

  function changes(c: PlanContent) {
    const before = shown.window;
    const w = c.window!;
    const at = (iso: string) => fmtHm(new Date(iso), tz);
    const day = (iso: string) => dayLabel(new Date(iso), tz);
    const out: string[] = [];
    if (c.place!.placeId !== placeId) out.push(`Lieu : ${c.place!.name}, ${c.place!.address || c.place!.city}.`);
    if (!before || day(before.start) !== day(w.start)) out.push(`Jour : ${day(w.start)}.`);
    const chosen = c.adjustments?.transport;
    if (chosen && has('transport')) out.push(`Transport : ${TRANSPORT_LABEL[chosen] ?? chosen}.`);
    const time = (label: string, k: 'departure' | 'start' | 'homeArrival') => {
      const estimated = k !== 'start' && c.travel?.method !== 'calculated' ? ' (estimation)' : '';
      if (before && at(before[k]) !== at(w[k])) out.push(`${label} : ${at(w[k])}${estimated}, au lieu de ${at(before[k])}.`);
      else if (!before) out.push(`${label} : ${at(w[k])}${estimated}.`);
    };
    time('Départ', 'departure');
    time('Début', 'start');
    time('Retour chez vous', 'homeArrival');
    if (c.adjustments?.withoutCompanion && !previous?.withoutCompanion) out.push('Sans votre accompagnant·e.');
    return out.length ? out : ['Horaires inchangés.'];
  }

  function transports(at: { latitude: number | null; longitude: number | null } | null) {
    const lines = at?.latitude != null && at.longitude != null ? alternativesAt({ lat: at.latitude, lon: at.longitude }) : [];
    const adapted = lines.filter((a) => !isInfoLine(a));
    const gone = new Set(adjustments.unavailableTransport);
    const known = new Set([...profile.transportPrefs, 'public_transport', ...(adapted.length ? ['adapted_transport'] : [])]);
    const out: { kind: Kind; title: string; adj: Partial<PlanAdjustments>; contacts?: Alternative[] }[] = MODE_ORDER.filter((m) => known.has(m) && !gone.has(m)).map((m) => ({
      kind: 'transport',
      title: MODE_TITLE[m],
      adj: { transport: m, arriveBy: undefined, leaveAfter: undefined },
      contacts: m === 'adapted_transport' ? adapted : [],
    }));
    // Même réseau, autre départ : seulement si un trajet a réellement été calculé pour ce lieu.
    const t = shown.travel;
    if (t?.method === 'calculated' && !has('place')) {
      const line = { transport: 'public_transport' };
      if (t.outbound) out.push({ kind: 'departure', title: 'Partir plus tôt à l’aller', adj: { ...line, arriveBy: new Date(+new Date(t.outbound.arrival) - 60_000).toISOString(), leaveAfter: previous?.leaveAfter }, contacts: lines.filter(isInfoLine) });
      if (t.inbound) out.push({ kind: 'departure', title: 'Prendre le retour suivant', adj: { ...line, leaveAfter: new Date(+new Date(t.inbound.departure) + 60_000).toISOString(), arriveBy: previous?.arriveBy }, contacts: lines.filter(isInfoLine) });
    }
    return out;
  }

  async function positionOf(o: BuildOptions) {
    if (o.cultureEventId) {
      const e = await prisma.cultureEvent.findUnique({ where: { id: o.cultureEventId }, select: { lat: true, lon: true } });
      return e && { latitude: e.lat, longitude: e.lon };
    }
    return prisma.place.findUnique({ where: { id: o.forcePlaceId! }, select: { latitude: true, longitude: true } });
  }

  /** Autres lieux compatibles de la même ville, et pour une sortie culturelle les autres événements connus ce jour-là. */
  async function otherPlaces(): Promise<Variant[]> {
    const wantsEvent = shown.intent.categories.some((c) => c === 'CONCERT_VENUE' || c === 'FESTIVAL');
    const out: Variant[] = [];
    if (wantsEvent) {
      const day = startOfLocalDay(startAt, tz);
      const where: Prisma.CultureEventWhereInput = {
        AND: [
          eventVisibility(now),
          { startDate: { gte: now > day ? now : day, lt: atLocalTime(addLocalDays(day, 1, tz), '06:00', tz) }, city: { equals: shown.place!.city, mode: 'insensitive' } },
          { NOT: { id: shown.cultureEvent?.id ?? '' } },
        ],
      };
      const events = await prisma.cultureEvent.findMany({ where, orderBy: [{ allDay: 'asc' }, { startDate: 'asc' }], take: 12, select: { id: true, title: true, venueName: true, placeId: true } });
      // Le lieu dit indisponible ne revient pas par un autre événement.
      const lost = new Set<string>([placeId, shown.place!.name.toLowerCase()]);
      for (const e of events.filter((x) => !lost.has(x.placeId ?? '') && !lost.has((x.venueName ?? '').toLowerCase())).slice(0, MAX_PLACES)) {
        out.push({
          kind: 'place',
          title: `Aller voir « ${e.title} »`,
          options: { ...base, forcePlaceId: undefined, forceEventId: undefined, intent: undefined, cultureEventId: e.id },
          intentText: `Organiser ma sortie : ${e.title}`,
        });
      }
    }
    // Même recherche que le Planner : mêmes besoins, même classement, sans les lieux dits indisponibles.
    const search = await buildPlan(userId, text, profile, {
      ...base,
      intent: { ...intent, city: intent.city ?? shown.place!.city },
      cultureEventId: undefined,
      forcePlaceId: undefined,
      forceEventId: undefined,
      onlyForced: false,
      adjustments: { ...freeTimes, unavailablePlaces: [...(freeTimes.unavailablePlaces ?? []), placeId] },
    });
    const found = [search.place, ...search.alternatives].filter((p): p is NonNullable<typeof p> => !!p && p.compatible && p.accessLevel !== 'not_accessible');
    for (const p of found.filter((x) => !wantsEvent || x.event).slice(0, MAX_PLACES)) {
      out.push({ kind: 'place', title: `Autre lieu : ${p.name}${p.event && wantsEvent ? ` : « ${p.event.title} »` : ''}`, options: { ...base, cultureEventId: undefined, forcePlaceId: p.placeId, forceEventId: p.event?.id ?? null } });
    }
    return out;
  }

  /** Même sortie, même heure, un autre jour des sept suivants où rien n'est déjà prévu. */
  async function postpone(): Promise<Fallback[]> {
    // Un concert ne se reporte pas, et un lieu disparu ne revient pas.
    if (isCulture || shown.place!.event || !place) return [];
    const out: Fallback[] = [];
    for (let d = 1; d <= 7 && out.length < MAX_POSTPONED; d++) {
      const day = addLocalDays(intent.date, d, tz);
      const label = dayLabel(day, tz);
      const [s] = await evaluate(
        [{ kind: 'postpone', title: `Reporter au ${label}`, options: { ...base, adjustments: { ...freeTimes, unavailablePlaces: previous?.unavailablePlaces, unavailableTransport: previous?.unavailableTransport }, intent: { ...intent, date: day, dateLabel: label } } }],
        true,
      );
      if (s) out.push(s);
    }
    return out;
  }
}

const join = (parts: string[]) => parts.map((p, i) => (i ? p[0].toLowerCase() + p.slice(1) : p)).join(', et ');
