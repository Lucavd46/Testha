import type { EventCategory, HelperRole } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { addLocalDays, atLocalTime, fmtHm, localDateStr, localParts, startOfLocalDay } from '../../lib/tz';
import { getFullProfile, type FullProfile, type LifeSettings } from '../profile/service';
import { ALWAYS_FIXED, expandRoutines, overlaps } from '../calendar/conflicts';
import { expandLifeRoutines, type Occurrence } from './recurrence';
import { helpTitle, needInclude, slotsBetween } from '../help/coverage';

/**
 * Freedom Life : agenda unifié d'une période.
 *
 * Sources : événements saisis, routines récurrentes (avec exceptions), routines héritées du profil,
 * blocs de préparation (temps personnel avant un élément). Analyse :
 *  - conflits deux à deux (chevauchement, préparation qui empiète, aide réservée deux fois) ;
 *  - points d'attention (aide indisponible ou absente selon ce que l'utilisateur a déclaré,
 *    activité hors des heures choisies, pause trop courte, journée trop chargée) ;
 *  - propositions de résolution qui ne déplacent JAMAIS un soin prescrit, un soin, une aide humaine
 *    ou un élément marqué non déplaçable. Rien n'est appliqué sans action explicite de l'utilisateur.
 */
export type ItemKind = 'event' | 'occurrence' | 'profile_routine' | 'prep' | 'help';

export interface AgendaItem {
  id: string;
  kind: ItemKind;
  title: string;
  category: EventCategory | 'ROUTINE' | 'PREP';
  startAt: Date;
  endAt: Date;
  isFixed: boolean;
  prescribed: boolean;
  helperId: string | null;
  helperName: string | null;
  prepMinutes: number;
  reminderMinutes: number[];
  location: string | null;
  notes: string | null;
  planId: string | null;
  routineId?: string;
  occurrenceDate?: string;
  moved?: boolean;
  /** Bloc de préparation : élément auquel il se rattache */
  parentId?: string;
  /** Aide humaine (F16) : besoin d'origine, et sortie qu'elle accompagne */
  needId?: string;
  forPlanId?: string | null;
  /** Aide pas encore trouvée : signalée, jamais comptée comme un engagement. */
  toCover?: 'TO_COVER' | 'PENDING' | 'PROPOSED';
}

export type Target = { type: 'event'; id: string } | { type: 'occurrence'; routineId: string; date: string };

export interface LifeConflict {
  kind: 'overlap' | 'prep' | 'helper_double_booked';
  a: AgendaItem;
  b: AgendaItem;
  message: string;
  resolution?: { target: Target; title: string; startAt: Date; endAt: Date };
}

export interface LifeIssue {
  kind: 'helper_unavailable' | 'helper_absent' | 'outside_hours' | 'short_break' | 'too_many_activities' | 'help_to_cover';
  itemId: string | null;
  date: string;
  message: string;
}

export interface HelperInfo {
  id: string;
  name: string;
  role: HelperRole;
  availabilities: { weekday: number; startTime: string; endTime: string }[];
  absences: { startAt: Date; endAt: Date }[];
}

/** Catégories qui ne comptent pas comme « activité » pour la charge de la journée. */
const NOT_ACTIVITY = new Set(['CARE', 'HUMAN_AID', 'ROUTINE', 'PREP', 'TRANSPORT']);

export const isMovable = (i: AgendaItem) =>
  (i.kind === 'event' || i.kind === 'occurrence') && !i.isFixed && !i.prescribed && !ALWAYS_FIXED.includes(i.category);

export const targetOf = (i: AgendaItem): Target | null =>
  i.kind === 'event' ? { type: 'event', id: i.id } : i.kind === 'occurrence' && i.routineId && i.occurrenceDate ? { type: 'occurrence', routineId: i.routineId, date: i.occurrenceDate } : null;

export async function loadHelpers(userId: string): Promise<HelperInfo[]> {
  const rows = await prisma.helper.findMany({ where: { userId }, include: { availabilities: true, absences: true }, orderBy: { createdAt: 'asc' } });
  return rows.map((h) => ({
    id: h.id,
    name: h.name,
    role: h.role,
    availabilities: h.availabilities.map((a) => ({ weekday: a.weekday, startTime: a.startTime, endTime: a.endTime })),
    absences: h.absences.map((a) => ({ startAt: a.startAt, endAt: a.endAt })),
  }));
}

/** Aides humaines (F16). Par défaut, seulement celles qui sont couvertes : un créneau à couvrir n'est pas un engagement. */
export async function helpItems(userId: string, from: Date, to: Date, tz: string, { reminders = [], open = false, now = new Date() }: { reminders?: number[]; open?: boolean; now?: Date } = {}): Promise<AgendaItem[]> {
  const needs = await prisma.helpNeed.findMany({ where: { userId }, include: needInclude });
  return needs.flatMap((n) => slotsBetween(n, from, to, tz, now)
    .filter((s) => s.state === 'COVERED' || (open && s.state !== 'SKIPPED'))
    .map((s) => ({
      id: `help:${n.id}:${s.date}`, kind: 'help' as const, title: helpTitle(n), category: 'HUMAN_AID' as const, startAt: s.startAt, endAt: s.endAt, isFixed: true, prescribed: false,
      helperId: s.who ? s.who.helperId ?? `member:${s.who.profileId}` : null, helperName: s.who?.name ?? null,
      prepMinutes: 0, reminderMinutes: s.state === 'COVERED' ? reminders : [], location: null, notes: n.note, planId: null,
      needId: n.id, forPlanId: n.planId, occurrenceDate: s.date, moved: s.moved,
      ...(s.state === 'COVERED' || s.state === 'SKIPPED' ? {} : { toCover: s.state }),
    })));
}

export async function loadAgendaItems(userId: string, from: Date, to: Date, profile?: FullProfile, helpers?: HelperInfo[], openHelp = false, now = new Date()) {
  const [prof, events, routines, hs] = await Promise.all([
    profile ?? getFullProfile(userId),
    prisma.calendarEvent.findMany({ where: { userId, startAt: { lt: to }, endAt: { gt: from } }, orderBy: { startAt: 'asc' } }),
    prisma.lifeRoutine.findMany({ where: { userId }, include: { exceptions: true } }),
    helpers ?? loadHelpers(userId),
  ]);
  const tz = prof.timeZone;
  const helperName = new Map(hs.map((h) => [h.id, h.name]));
  const help = await helpItems(userId, from, to, tz, { reminders: prof.sensitive.life.defaultReminderMinutes, open: openHelp, now });
  const items: AgendaItem[] = [
    ...events.map((e) => ({
      id: e.id,
      kind: 'event' as const,
      title: e.title,
      category: e.category,
      startAt: e.startAt,
      endAt: e.endAt,
      isFixed: e.isFixed || e.prescribed || ALWAYS_FIXED.includes(e.category),
      prescribed: e.prescribed,
      helperId: e.helperId,
      helperName: e.helperId ? (helperName.get(e.helperId) ?? null) : null,
      prepMinutes: e.prepMinutes,
      reminderMinutes: e.reminderMinutes,
      location: e.location,
      notes: e.notes,
      planId: e.planId,
    })),
    ...expandLifeRoutines(routines, from, to, tz).map((o: Occurrence) => ({
      id: o.id,
      kind: 'occurrence' as const,
      title: o.title,
      category: o.category,
      startAt: o.startAt,
      endAt: o.endAt,
      isFixed: o.isFixed || ALWAYS_FIXED.includes(o.category),
      prescribed: o.prescribed,
      helperId: o.helperId,
      helperName: o.helperId ? (helperName.get(o.helperId) ?? null) : null,
      prepMinutes: o.prepMinutes,
      reminderMinutes: o.reminderMinutes,
      location: o.location,
      notes: null,
      planId: null,
      routineId: o.routineId,
      occurrenceDate: o.date,
      moved: o.moved,
    })),
    ...expandRoutines(prof.sensitive.routines, from, to, tz).map((r) => ({
      id: r.id,
      kind: 'profile_routine' as const,
      title: r.title,
      category: 'ROUTINE' as const,
      startAt: r.startAt,
      endAt: r.endAt,
      isFixed: r.isFixed,
      prescribed: false,
      helperId: null,
      helperName: null,
      prepMinutes: 0,
      reminderMinutes: [],
      location: null,
      notes: null,
      planId: null,
    })),
    ...help,
  ];
  // Blocs de préparation : temps personnel avant l'élément (jamais déplacé seul).
  const preps: AgendaItem[] = items
    .filter((i) => i.prepMinutes > 0)
    .map((i) => ({
      id: `prep:${i.id}`,
      kind: 'prep' as const,
      title: `Préparation : ${i.title}`,
      category: 'PREP' as const,
      startAt: new Date(i.startAt.getTime() - i.prepMinutes * 60_000),
      endAt: i.startAt,
      isFixed: false,
      prescribed: false,
      helperId: null,
      helperName: null,
      prepMinutes: 0,
      reminderMinutes: [],
      location: null,
      notes: null,
      planId: null,
      parentId: i.id,
    }));
  const all = [...items, ...preps].sort((a, b) => a.startAt.getTime() - b.startAt.getTime() || a.endAt.getTime() - b.endAt.getTime());
  return { items: all, tz, profile: prof, helpers: hs };
}

/** Fenêtre occupée par un élément, préparation comprise. */
const span = (i: AgendaItem) => ({ startAt: new Date(i.startAt.getTime() - i.prepMinutes * 60_000), endAt: i.endAt });

/**
 * Premier créneau libre de même durée le même jour, dans les heures choisies (dayStart–dayEnd),
 * préparation comprise, jamais dans le passé. Par pas de 15 min, au plus près de l'heure d'origine.
 */
export function findFreeSlotFor(target: AgendaItem, all: AgendaItem[], settings: LifeSettings, tz: string, now?: Date, avoid: (s: { startAt: Date; endAt: Date }) => boolean = () => false) {
  const duration = target.endAt.getTime() - target.startAt.getTime();
  const prep = target.prepMinutes * 60_000;
  const dayStart = atLocalTime(target.startAt, settings.dayStart, tz).getTime();
  const dayEndLocal = atLocalTime(target.startAt, settings.dayEnd, tz).getTime();
  const dayEnd = dayEndLocal > dayStart ? dayEndLocal : addLocalDays(atLocalTime(target.startAt, settings.dayEnd, tz), 1, tz).getTime();
  const gap = settings.minBreakMinutes * 60_000;
  // Seuls les éléments de cette journée (préparation et pause comprises) peuvent gêner.
  const others = all.filter((s) => !s.toCover && s.id !== target.id && s.parentId !== target.id && s.startAt.getTime() < dayEnd + gap && s.endAt.getTime() > dayStart - gap);
  const step = 15 * 60_000;
  const earliest = Math.max(dayStart + prep, now ? Math.ceil((now.getTime() + prep) / step) * step : -Infinity);
  const candidates: number[] = [];
  for (let t = Math.ceil(earliest / step) * step; t + duration <= dayEnd; t += step) candidates.push(t);
  candidates.sort((x, y) => Math.abs(x - target.startAt.getTime()) - Math.abs(y - target.startAt.getTime()));
  for (const t of candidates) {
    const slot = { startAt: new Date(t - prep), endAt: new Date(t + duration) };
    const padded = { startAt: new Date(slot.startAt.getTime() - gap), endAt: new Date(slot.endAt.getTime() + gap) };
    if (!others.some((o) => overlaps(o, NOT_ACTIVITY.has(o.category) ? slot : padded)) && !avoid(slot)) return { startAt: new Date(t), endAt: new Date(t + duration) };
  }
  return null;
}

function helperCovers(h: HelperInfo, i: { startAt: Date; endAt: Date }, tz: string): 'ok' | 'absent' | 'unavailable' | 'unknown' {
  if (h.absences.some((a) => overlaps(a, i))) return 'absent';
  if (!h.availabilities.length) return 'unknown';
  const wd = localParts(i.startAt, tz).weekday;
  const ok = h.availabilities.some((a) => {
    if (a.weekday !== wd) return false;
    const s = atLocalTime(i.startAt, a.startTime, tz);
    let e = atLocalTime(i.startAt, a.endTime, tz);
    if (e <= s) e = addLocalDays(e, 1, tz);
    return s <= i.startAt && e >= i.endAt;
  });
  return ok ? 'ok' : 'unavailable';
}

export { helperCovers };

export function analyzeAgenda(items: AgendaItem[], helpers: HelperInfo[], settings: LifeSettings, tz: string, now?: Date) {
  const fmt = (d: Date) => fmtHm(d, tz);
  const conflicts: LifeConflict[] = [];
  const issues: LifeIssue[] = [];
  const byId = new Map(items.map((i) => [i.id, i]));
  const helperById = new Map(helpers.map((h) => [h.id, h]));
  const sorted = [...items].sort((x, y) => x.startAt.getTime() - y.startAt.getTime());

  const propose = (movable: AgendaItem | null) => {
    if (!movable) return undefined;
    const target = targetOf(movable);
    if (!target) return undefined;
    const avoid = (slot: { startAt: Date; endAt: Date }) => {
      if (!movable.helperId) return false;
      const h = helperById.get(movable.helperId);
      return !!h && helperCovers(h, { startAt: new Date(slot.startAt.getTime() + movable.prepMinutes * 60_000), endAt: slot.endAt }, tz) !== 'ok' && h.availabilities.length > 0;
    };
    const free = findFreeSlotFor(movable, sorted, settings, tz, now, avoid);
    return free ? { target, title: movable.title, ...free } : undefined;
  };

  for (let i = 0; i < sorted.length; i++) {
    for (let j = i + 1; j < sorted.length && sorted[j].startAt < sorted[i].endAt; j++) {
      const a = sorted[i];
      const b = sorted[j];
      if (!overlaps(a, b)) continue;
      // Un créneau à couvrir ne gêne rien ; une aide prévue pour une sortie l'accompagne.
      if (a.toCover || b.toCover || (a.forPlanId && a.forPlanId === b.planId) || (b.forPlanId && b.forPlanId === a.planId)) continue;
      // Une préparation et son propre élément ne sont pas en conflit.
      if (a.parentId === b.id || b.parentId === a.id) continue;
      if (a.kind === 'prep' && b.kind === 'prep') continue;
      if (a.kind === 'prep' || b.kind === 'prep') {
        const prep = a.kind === 'prep' ? a : b;
        const other = prep === a ? b : a;
        const parent = byId.get(prep.parentId!)!;
        const movable = isMovable(other) ? other : isMovable(parent) ? parent : null;
        const res = propose(movable);
        conflicts.push({
          kind: 'prep',
          a: parent,
          b: other,
          message: `Votre temps de préparation pour « ${parent.title} » (${parent.prepMinutes} min, dès ${fmt(prep.startAt)}) empiète sur « ${other.title} ».${res ? ` Déplacer « ${res.title} » à ${fmt(res.startAt)} vous laisserait ce temps.` : movable ? '' : ' Aucun des deux n’est déplaçable par l’application : ajustez avec les personnes concernées.'}`,
          resolution: res,
        });
        continue;
      }
      const sameHelper = a.helperId && a.helperId === b.helperId;
      const movable = isMovable(b) ? b : isMovable(a) ? a : null;
      const res = propose(movable);
      const who = sameHelper ? (a.helperName ?? 'la même personne') : null;
      conflicts.push({
        kind: sameHelper ? 'helper_double_booked' : 'overlap',
        a,
        b,
        message: [
          sameHelper ? `${who} est prévu(e) au même moment pour « ${a.title} » et « ${b.title} ».` : `« ${a.title} » (${fmt(a.startAt)}–${fmt(a.endAt)}) et « ${b.title} » (${fmt(b.startAt)}–${fmt(b.endAt)}) se chevauchent.`,
          res
            ? `Déplacer « ${res.title} » à ${fmt(res.startAt)} libérerait le créneau.`
            : movable
              ? `Aucun créneau libre trouvé ce jour-là pour « ${movable.title} » dans vos heures (${settings.dayStart}–${settings.dayEnd}).`
              : 'Ces éléments ne sont pas déplaçables par l’application (soins, aide humaine, éléments fixes) : contactez les personnes concernées.',
        ].join(' '),
        resolution: res,
      });
    }
  }

  // Aides humaines : selon les disponibilités et absences déclarées par l'utilisateur.
  for (const it of sorted) {
    if (!it.helperId || it.kind === 'prep') continue;
    const h = helperById.get(it.helperId);
    if (!h) continue;
    const r = helperCovers(h, it, tz);
    if (r === 'absent') issues.push({ kind: 'helper_absent', itemId: it.id, date: localDateStr(it.startAt, tz), message: `${h.name} est indiqué(e) absent(e) pendant « ${it.title} » (${fmt(it.startAt)}).` });
    else if (r === 'unavailable') issues.push({ kind: 'helper_unavailable', itemId: it.id, date: localDateStr(it.startAt, tz), message: `« ${it.title} » (${fmt(it.startAt)}–${fmt(it.endAt)}) tombe en dehors des disponibilités déclarées de ${h.name}.` });
  }

  const waiting = { TO_COVER: 'personne pour le moment', PENDING: 'réponse attendue', PROPOSED: 'un autre horaire vous est proposé' };
  for (const it of sorted) {
    if (it.toCover) issues.push({ kind: 'help_to_cover', itemId: it.id, date: localDateStr(it.startAt, tz), message: `« ${it.title} » (${fmt(it.startAt)}) reste à couvrir : ${waiting[it.toCover]}.` });
  }

  // Contraintes horaires personnelles (soins, aides et routines non concernés : ils ne sont pas choisis).
  const activities = sorted.filter((i) => i.kind !== 'prep' && !NOT_ACTIVITY.has(i.category));
  for (const it of activities) {
    const ds = atLocalTime(it.startAt, settings.dayStart, tz);
    const de = atLocalTime(it.startAt, settings.dayEnd, tz);
    const late = de > ds && it.endAt > de;
    if (it.startAt < ds || late) {
      issues.push({ kind: 'outside_hours', itemId: it.id, date: localDateStr(it.startAt, tz), message: `« ${it.title} » sort de vos heures choisies (${settings.dayStart}–${settings.dayEnd}).` });
    }
  }
  if (settings.minBreakMinutes > 0) {
    const busy = sorted.filter((i) => i.kind !== 'prep' && i.category !== 'ROUTINE' && !i.toCover);
    for (let k = 1; k < busy.length; k++) {
      const prev = busy[k - 1];
      const cur = busy[k];
      const gap = (span(cur).startAt.getTime() - prev.endAt.getTime()) / 60_000;
      if (gap >= 0 && gap < settings.minBreakMinutes && localDateStr(prev.endAt, tz) === localDateStr(cur.startAt, tz) && (!NOT_ACTIVITY.has(cur.category) || !NOT_ACTIVITY.has(prev.category))) {
        issues.push({ kind: 'short_break', itemId: cur.id, date: localDateStr(cur.startAt, tz), message: `Seulement ${Math.round(gap)} min entre « ${prev.title} » et « ${cur.title} » (pause souhaitée : ${settings.minBreakMinutes} min).` });
      }
    }
  }
  if (settings.maxActivitiesPerDay) {
    const perDay = new Map<string, number>();
    for (const it of activities) perDay.set(localDateStr(it.startAt, tz), (perDay.get(localDateStr(it.startAt, tz)) ?? 0) + 1);
    for (const [date, n] of perDay) {
      if (n > settings.maxActivitiesPerDay) issues.push({ kind: 'too_many_activities', itemId: null, date, message: `${n} activités prévues le ${date.split('-').reverse().join('/')} (maximum souhaité : ${settings.maxActivitiesPerDay}).` });
    }
  }
  return { conflicts, issues };
}

/** Créneaux libres d'une journée (heures choisies, préparations comprises), d'au moins `minMinutes`. */
export function freeWindows(day: Date, items: AgendaItem[], settings: LifeSettings, tz: string, minMinutes = 30, notBefore?: Date) {
  const start = atLocalTime(day, settings.dayStart, tz);
  let end = atLocalTime(day, settings.dayEnd, tz);
  if (end <= start) end = addLocalDays(end, 1, tz);
  let cursor = notBefore && notBefore > start ? notBefore : start;
  const out: { startAt: Date; endAt: Date }[] = [];
  const busy = items.filter((i) => !i.toCover && overlaps(i, { startAt: start, endAt: end })).sort((a, b) => a.startAt.getTime() - b.startAt.getTime());
  for (const b of busy) {
    if (b.startAt > cursor && (b.startAt.getTime() - cursor.getTime()) / 60_000 >= minMinutes) out.push({ startAt: cursor, endAt: b.startAt < end ? b.startAt : end });
    if (b.endAt > cursor) cursor = b.endAt;
  }
  if (end > cursor && (end.getTime() - cursor.getTime()) / 60_000 >= minMinutes) out.push({ startAt: cursor, endAt: end });
  return out;
}

export async function agendaFor(userId: string, from: Date, to: Date, now = new Date()) {
  const profile = await getFullProfile(userId);
  const tz = profile.timeZone;
  // Analyse sur des journées entières : un conflit à cheval sur la borne reste visible.
  const wideFrom = startOfLocalDay(from, tz);
  const wideTo = addLocalDays(startOfLocalDay(new Date(to.getTime() - 1), tz), 1, tz);
  const { items, helpers } = await loadAgendaItems(userId, wideFrom, wideTo, profile, undefined, true, now);
  const settings = profile.sensitive.life;
  const { conflicts, issues } = analyzeAgenda(items, helpers, settings, tz, now);
  const inRange = (i: { startAt: Date; endAt: Date }) => overlaps(i, { startAt: from, endAt: to });
  return {
    timeZone: tz,
    settings,
    items: items.filter(inRange),
    conflicts: conflicts.filter((c) => inRange(c.a) || inRange(c.b)),
    issues: issues.filter((x) => {
      const it = x.itemId ? items.find((i) => i.id === x.itemId) : null;
      return it ? inRange(it) : true;
    }),
    helpers: helpers.map((h) => ({ id: h.id, name: h.name, role: h.role, availabilityDeclared: h.availabilities.length > 0 })),
    allItems: items,
    profile,
  };
}
