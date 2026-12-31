import { deadlines as outingDeadlines, type Live } from '../outing/live';
import { addLocalDays, atLocalTime, fmtDayFr, fmtHm, fromLocalDateStr, localDateStr } from '../../lib/tz';
import { plural } from '../../lib/plural';
import { agendaFor, freeWindows, type AgendaItem } from './agenda';
import { prisma } from '../../lib/prisma';
import { getFullProfile } from '../profile/service';
import { frDate } from '../admin/deadlines';

/**
 * Résumé de la journée, calculé localement (aucun service externe, aucune donnée inventée) :
 * premier engagement, passages d'aides humaines, soins prescrits, temps de préparation,
 * conflits et points d'attention, créneaux libres pour une envie.
 */
export async function daySummary(userId: string, date: string | undefined, now = new Date()) {
  const tz = (await getFullProfile(userId)).timeZone;
  const dayStart = fromLocalDateStr(date ?? localDateStr(now, tz), tz);
  const dayEnd = addLocalDays(dayStart, 1, tz);
  const a = await agendaFor(userId, dayStart, dayEnd, now);
  const fmt = (d: Date) => fmtHm(d, tz);
  // Une aide pas encore trouvée est un point d'attention, pas un élément prévu.
  const main = a.items.filter((i) => i.kind !== 'prep' && !i.toCover);
  const isToday = localDateStr(now, tz) === localDateStr(dayStart, tz);
  const upcoming = isToday ? main.filter((i) => i.endAt > now) : main;
  const care = main.filter((i) => i.prescribed || i.category === 'CARE');
  const aid = main.filter((i) => i.category === 'HUMAN_AID' || i.helperId);
  const preps = a.items.filter((i) => i.kind === 'prep');
  const windows = freeWindows(dayStart, a.allItems, a.settings, tz, 45, isToday ? now : undefined);
  const lines: string[] = [];
  const dayLabel = isToday ? 'Aujourd’hui' : fmtDayFr(dayStart, tz).replace(/^./, (c) => c.toUpperCase());
  if (!main.length) lines.push(`${dayLabel}, rien n’est prévu dans votre planning.`);
  else if (!upcoming.length) lines.push(`${dayLabel}, tout ce qui était prévu est passé.`);
  else {
    const first = upcoming[0];
    lines.push(`${dayLabel} : ${plural(upcoming.length, 'élément')}${isToday ? ' à venir' : ''}. ${isToday && first.startAt <= now ? 'En cours' : 'Premier'} : « ${first.title} » à ${fmt(first.startAt)}.`);
  }
  if (care.length) lines.push(`Soins prévus : ${care.map((c) => `${c.title} (${fmt(c.startAt)})`).join(', ')}. Ils ne sont jamais déplacés par l’application.`);
  const helperVisits = aid.filter((i) => i.helperName);
  if (helperVisits.length) lines.push(`Passages prévus : ${helperVisits.map((i) => `${i.helperName} à ${fmt(i.startAt)}`).join(', ')}.`);
  if (preps.length) lines.push(`Temps de préparation réservé : ${preps.reduce((s, p) => s + (p.endAt.getTime() - p.startAt.getTime()) / 60_000, 0)} min au total.`);
  if (a.conflicts.length) lines.push(`${plural(a.conflicts.length, 'conflit')} à regarder.`);
  if (a.issues.length) lines.push(`${plural(a.issues.length, 'point')} d’attention.`);
  if (windows.length) {
    const longest = [...windows].sort((x, y) => y.endAt.getTime() - y.startAt.getTime() - (x.endAt.getTime() - x.startAt.getTime()))[0];
    lines.push(`Plus long moment libre : ${fmt(longest.startAt)}–${fmt(longest.endAt)}.`);
  } else if (main.length) lines.push('Pas de moment libre de plus de 45 min dans vos heures choisies.');
  const strip = (i: AgendaItem) => ({ id: i.id, kind: i.kind, title: i.title, category: i.category, startAt: i.startAt, endAt: i.endAt, prescribed: i.prescribed, isFixed: i.isFixed, helperName: i.helperName, prepMinutes: i.prepMinutes, toCover: i.toCover });
  return {
    date: localDateStr(dayStart, tz),
    timeZone: tz,
    lines,
    items: a.items.map(strip),
    conflicts: a.conflicts.map((c) => ({ kind: c.kind, message: c.message, resolution: c.resolution })),
    issues: a.issues,
    freeWindows: windows,
    counts: { items: main.length, care: care.length, helperVisits: helperVisits.length, conflicts: a.conflicts.length, issues: a.issues.length },
  };
}

/**
 * Rappels locaux à programmer sur l'appareil (aucune notification n'est envoyée par le serveur).
 * Le titre n'est proposé pour l'écran verrouillé que si l'utilisateur l'a choisi.
 */
export async function remindersFor(userId: string, from: Date, to: Date, now = new Date()) {
  const a = await agendaFor(userId, from, new Date(to.getTime() + 7 * 86400_000), now);
  const tz = a.timeZone;
  const s = a.settings;
  const inQuiet = (d: Date) => {
    if (!s.quietStart || !s.quietEnd) return false;
    const qs = atLocalTime(d, s.quietStart, tz);
    const qe = atLocalTime(d, s.quietEnd, tz);
    return qs < qe ? d >= qs && d < qe : d >= qs || d < qe;
  };
  const out: Array<{ id: string; itemId: string; at: Date; startAt: Date; title: string; publicText: string; minutesBefore: number; kind: 'start' | 'prep' | 'admin' | 'question' | 'outing'; quiet: boolean; important: boolean }> = [];
  for (const it of a.items) {
    if (it.kind === 'prep' || it.kind === 'profile_routine') continue;
    for (const m of it.reminderMinutes) {
      const at = new Date(it.startAt.getTime() - m * 60_000);
      if (at < from || at >= to || at <= now) continue;
      const important = it.prescribed || it.category === 'CARE' || it.category === 'HUMAN_AID';
      out.push({
        id: `${it.id}:${m}`,
        itemId: it.id,
        at,
        startAt: it.startAt,
        title: m === 0 ? `Maintenant : ${it.title}` : `Dans ${m >= 60 && m % 60 === 0 ? `${m / 60} h` : `${m} min`} : ${it.title}`,
        publicText: `Rappel UNLIMITED à ${fmtHm(it.startAt, tz)}`,
        minutesBefore: m,
        kind: 'start',
        // Un soin ou une aide humaine n'est jamais rendu silencieux par les heures calmes.
        quiet: !important && inQuiet(at),
        important,
      });
    }
    if (it.prepMinutes > 0 && it.reminderMinutes.length) {
      const at = new Date(it.startAt.getTime() - it.prepMinutes * 60_000);
      if (at >= from && at < to && at > now) {
        out.push({ id: `${it.id}:prep`, itemId: it.id, at, startAt: it.startAt, title: `Commencer à vous préparer : ${it.title}`, publicText: `Rappel UNLIMITED à ${fmtHm(at, tz)}`, minutesBefore: it.prepMinutes, kind: 'prep', quiet: inQuiet(at), important: false });
      }
    }
  }
  // Freedom Admin : échéances ouvertes des démarches en cours, rappelées N jours avant, à 10 h (heure locale).
  // Texte d'écran verrouillé générique : ni l'organisme ni la nature de la démarche.
  const deadlines = await prisma.adminDeadline.findMany({
    where: { doneAt: null, case: { userId, status: { not: 'CLOSED' } } },
    select: { id: true, label: true, dueOn: true, remindDays: true },
  });
  for (const d of deadlines) {
    const due = atLocalTime(fromLocalDateStr(d.dueOn, tz), '10:00', tz);
    for (const n of d.remindDays) {
      const at = addLocalDays(due, -n, tz);
      if (at < from || at >= to || at <= now) continue;
      out.push({
        id: `admin:${d.id}:${n}`,
        itemId: d.id,
        at,
        startAt: due,
        title: `${n === 0 ? 'Aujourd’hui' : n === 1 ? 'Demain' : `Dans ${n} jours`} : ${d.label} (échéance le ${frDate(d.dueOn)})`,
        publicText: 'Rappel UNLIMITED : une échéance approche',
        minutesBefore: n * 1440,
        kind: 'admin',
        quiet: inQuiet(at),
        important: false,
      });
    }
  }
  // Sortie en cours, si la personne l'a demandé : échéances du déroulé actuel. Un nouveau déroulé remplace les anciennes.
  const live = await prisma.outingSession.findFirst({ where: { userId, state: 'ACTIVE', remindersOn: true }, select: { id: true, step: true, content: true } });
  if (live) {
    for (const d of outingDeadlines(live.content as unknown as Live, live.step, now)) {
      if (d.at < from || d.at >= to) continue;
      out.push({ id: `outing:${live.id}:${d.key}:${+d.at}`, itemId: live.id, at: d.at, startAt: d.at, title: d.text, publicText: `Rappel UNLIMITED à ${fmtHm(d.at, tz)}`, minutesBefore: 0, kind: 'outing', quiet: false, important: false });
    }
  }
  // Réponse attendue d'un lieu : rappel choisi par la personne. Le nom du lieu ne sort pas sur l'écran verrouillé.
  const waiting = await prisma.venueAnswer.findMany({ where: { userId, state: 'ASKED', remindAt: { gte: from, lt: to, gt: now } }, select: { id: true, remindAt: true, content: true } });
  for (const w of waiting) {
    const at = w.remindAt!;
    out.push({ id: `answer:${w.id}`, itemId: w.id, at, startAt: at, title: `Réponse attendue : ${(w.content as unknown as { placeName: string }).placeName}`, publicText: 'Rappel UNLIMITED : une réponse est attendue', minutesBefore: 0, kind: 'question', quiet: inQuiet(at), important: false });
  }
  // Relance d'une demande de place ou d'assistance, à 10 h. Ni le service ni la nature de la demande sur l'écran verrouillé.
  const followUps = await prisma.requestFile.findMany({ where: { userId, followUpOn: { gte: localDateStr(from, tz), lte: localDateStr(to, tz) } }, select: { id: true, title: true, followUpOn: true } });
  for (const f of followUps) {
    const at = atLocalTime(fromLocalDateStr(f.followUpOn!, tz), '10:00', tz);
    if (at < from || at >= to || at <= now) continue;
    out.push({ id: `request:${f.id}`, itemId: f.id, at, startAt: at, title: `Relance prévue : ${f.title}`, publicText: 'Rappel UNLIMITED : une réponse est attendue', minutesBefore: 0, kind: 'question', quiet: inQuiet(at), important: false });
  }
  out.sort((x, y) => x.at.getTime() - y.at.getTime());
  return { timeZone: tz, lockScreenDetails: s.lockScreenDetails, reminders: out };
}
