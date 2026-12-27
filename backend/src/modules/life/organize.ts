import { addLocalDays, atLocalTime, fmtDayFr, fmtHm, localParts, startOfLocalDay } from '../../lib/tz';
import { parseIntent } from '../planner/intent';
import { getFullProfile } from '../profile/service';
import { overlaps } from '../calendar/conflicts';
import { freeWindows, helperCovers, loadAgendaItems, loadHelpers } from './agenda';

/**
 * Freedom Copilot × Freedom Life : proposer une organisation autour d'une envie.
 *
 * Règles :
 *  - ne modifie RIEN : propose des créneaux, l'utilisateur choisit puis valide un brouillon de plan ;
 *  - les soins prescrits, soins, aides humaines et éléments fixes ne sont jamais déplacés ni chevauchés ;
 *  - tient compte du temps de préparation, des heures choisies et de la pause minimale ;
 *  - si un accompagnement est nécessaire, vérifie les disponibilités DÉCLARÉES des accompagnateurs ;
 *    sans disponibilité déclarée, le dit (jamais de disponibilité supposée).
 */
export interface OrganizationProposal {
  index: number;
  startAt: Date;
  endAt: Date;
  prepStartAt: Date;
  dayLabel: string;
  companion: { status: 'not_needed' | 'available' | 'unknown' | 'none_available'; name: string | null };
  /** Demande à transmettre au Planner pour en faire un brouillon */
  planRequest: string;
}

const MONTHS = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
export const OUTING_COMPANIONS = new Set(['COMPANION', 'RELATIVE', 'CAREGIVER', 'HOME_AIDE']);

export async function proposeOrganization(userId: string, request: string, now = new Date()) {
  const profile = await getFullProfile(userId);
  const tz = profile.timeZone;
  const settings = profile.sensitive.life;
  const intent = parseIntent(request, now, [], tz);
  const duration = intent.durationMinutes;
  const prep = profile.sensitive.prepTimeMinutes ?? 0;
  const helpers = await loadHelpers(userId);
  const companions = helpers.filter((h) => OUTING_COMPANIONS.has(h.role));
  const today = startOfLocalDay(now, tz);
  const days = intent.dateExplicit ? [intent.date] : Array.from({ length: 7 }, (_, i) => addLocalDays(today, i, tz));
  const proposals: OrganizationProposal[] = [];
  const protectedItems: { title: string; startAt: Date }[] = [];
  const step = 15 * 60_000;
  const gap = settings.minBreakMinutes * 60_000;

  for (const day of days) {
    if (proposals.length >= 3) break;
    const next = addLocalDays(day, 1, tz);
    const { items } = await loadAgendaItems(userId, addLocalDays(day, -1, tz), addLocalDays(next, 1, tz), profile, helpers);
    for (const i of items) if ((i.prescribed || i.category === 'CARE' || i.category === 'HUMAN_AID') && i.startAt >= day && i.startAt < next) protectedItems.push({ title: i.title, startAt: i.startAt });
    const windows = freeWindows(day, items, settings, tz, duration + prep, now);
    const preferred = atLocalTime(day, intent.startTime, tz).getTime();
    const candidates: number[] = [];
    for (const w of windows) {
      const first = Math.ceil((w.startAt.getTime() + prep * 60_000 + (w.startAt.getTime() > atLocalTime(day, settings.dayStart, tz).getTime() ? gap : 0)) / step) * step;
      for (let t = first; t + duration * 60_000 <= w.endAt.getTime() - (w.endAt.getTime() < atLocalTime(day, settings.dayEnd, tz).getTime() ? gap : 0); t += step) candidates.push(t);
    }
    candidates.sort((a, b) => Math.abs(a - preferred) - Math.abs(b - preferred));
    for (const t of candidates) {
      const startAt = new Date(t);
      const endAt = new Date(t + duration * 60_000);
      const prepStartAt = new Date(t - prep * 60_000);
      if (items.some((i) => overlaps(i, { startAt: prepStartAt, endAt }))) continue;
      let companion: OrganizationProposal['companion'] = { status: 'not_needed', name: null };
      if (profile.sensitive.needsCompanion) {
        const ok = companions.find((h) => helperCovers(h, { startAt: prepStartAt, endAt }, tz) === 'ok');
        const busy = (hid: string) => items.some((i) => i.helperId === hid && overlaps(i, { startAt: prepStartAt, endAt }));
        if (ok && !busy(ok.id)) companion = { status: 'available', name: ok.name };
        else if (companions.some((h) => h.availabilities.length === 0)) companion = { status: 'unknown', name: null };
        else companion = { status: 'none_available', name: null };
        // Sans accompagnateur disponible déclaré, on cherche d'abord un autre créneau.
        if (companion.status === 'none_available' && candidates.indexOf(t) < candidates.length - 1) continue;
      }
      const p = localParts(startAt, tz);
      const label = intent.categories.length ? intent.activityLabel : request.replace(/\b(quand|puis-je|est-ce que je peux|pourrais-je|trouve(r)?( moi)? un cr[ée]neau( pour)?|cette semaine)\b/gi, '').trim() || 'sortie';
      proposals.push({
        index: proposals.length + 1,
        startAt,
        endAt,
        prepStartAt,
        dayLabel: fmtDayFr(startAt, tz),
        companion,
        planRequest: `${label} le ${p.day} ${MONTHS[p.month - 1]} à ${p.hour}h${String(p.minute).padStart(2, '0')}${intent.companionsLabel ? ` ${intent.companionsLabel}` : ''}`,
      });
      break; // une proposition par jour, pour laisser le choix entre plusieurs jours
    }
    if (intent.dateExplicit && proposals.length) {
      // Jour imposé : jusqu'à 3 créneaux différents ce jour-là.
      for (const t of candidates) {
        if (proposals.length >= 3) break;
        const startAt = new Date(t);
        if (proposals.some((x) => Math.abs(x.startAt.getTime() - t) < duration * 60_000)) continue;
        const endAt = new Date(t + duration * 60_000);
        const prepStartAt = new Date(t - prep * 60_000);
        if (items.some((i) => overlaps(i, { startAt: prepStartAt, endAt }))) continue;
        const base = proposals[0];
        const p = localParts(startAt, tz);
        proposals.push({ ...base, index: proposals.length + 1, startAt, endAt, prepStartAt, planRequest: base.planRequest.replace(/à \d{1,2}h\d{2}/, `à ${p.hour}h${String(p.minute).padStart(2, '0')}`) });
      }
    }
  }

  const fmt = (d: Date) => fmtHm(d, tz);
  const lines: string[] = [];
  if (!proposals.length) {
    lines.push(`Je n’ai pas trouvé de créneau de ${Math.round(duration / 60 * 10) / 10} h${prep ? ` (plus ${prep} min de préparation)` : ''} ${intent.dateExplicit ? intent.dateLabel : 'dans les 7 prochains jours'}, dans vos heures choisies (${settings.dayStart}–${settings.dayEnd}).`);
  } else {
    lines.push(`Pour « ${intent.categories.length ? intent.activityLabel : 'votre envie'} », voici ${proposals.length > 1 ? `${proposals.length} possibilités` : 'une possibilité'} qui respectent votre planning :`);
    for (const p of proposals) {
      const comp = p.companion.status === 'available' ? `, ${p.companion.name} disponible selon ses disponibilités déclarées` : p.companion.status === 'unknown' ? ', disponibilité de votre accompagnateur non renseignée' : p.companion.status === 'none_available' ? ', aucun accompagnateur disponible déclaré' : '';
      lines.push(`${p.index}. ${p.dayLabel}, ${fmt(p.startAt)}–${fmt(p.endAt)}${prep ? ` (préparation dès ${fmt(p.prepStartAt)})` : ''}${comp}`);
    }
  }
  const care = protectedItems.slice(0, 3);
  if (care.length) lines.push(`Vos soins et aides (${care.map((c) => `${c.title} à ${fmt(c.startAt)}`).join(', ')}) restent à leur place : je ne les déplace jamais.`);
  if (proposals.length) lines.push(`Dites « le créneau ${Math.min(2, proposals.length)} » pour en faire un brouillon de plan. Rien n’est ajouté à votre planning sans votre validation.`);
  return { intent, proposals, text: lines.join('\n'), protectedCount: protectedItems.length };
}
