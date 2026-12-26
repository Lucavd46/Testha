import type { EventCategory } from '@prisma/client';
import type { Routine } from '../profile/service';
import { addLocalDays, atLocalTime, DEFAULT_TZ, fmtHm, localWeekday, startOfLocalDay } from '../../lib/tz';

export interface Slot {
  id: string;
  title: string;
  category: EventCategory | 'ROUTINE';
  startAt: Date;
  endAt: Date;
  isFixed: boolean;
  /** true si l'événement provient d'une routine du profil (non stocké) */
  virtual?: boolean;
}

/** Catégories jamais déplacées automatiquement : soins, aide humaine. */
export const ALWAYS_FIXED: ReadonlyArray<string> = ['CARE', 'HUMAN_AID'];
export const isImmovable = (s: Slot) => s.isFixed || ALWAYS_FIXED.includes(s.category);

/**
 * Déplie les routines du profil en créneaux concrets sur [from, to), dans le fuseau de l'utilisateur.
 * Les jours de la semaine et les heures sont ceux de son fuseau, pas de celui du serveur.
 */
export function expandRoutines(routines: Routine[], from: Date, to: Date, tz: string = DEFAULT_TZ): Slot[] {
  const out: Slot[] = [];
  // On commence la veille : une routine de nuit commencée la veille peut déborder sur [from, to).
  let day = addLocalDays(startOfLocalDay(from, tz), -1, tz);
  while (day < to) {
    const wd = localWeekday(day, tz);
    routines.forEach((r, idx) => {
      if (!r.days.includes(wd)) return;
      const start = atLocalTime(day, r.startTime, tz);
      let end = atLocalTime(day, r.endTime, tz);
      if (end <= start) {
        // Routine passant minuit : fin le lendemain calendaire (et non +24 h, faux lors d'un changement d'heure).
        end = atLocalTime(addLocalDays(day, 1, tz), r.endTime, tz);
      }
      if (end > from && start < to) {
        out.push({ id: `routine-${idx}-${start.toISOString()}`, title: r.label, category: 'ROUTINE', startAt: start, endAt: end, isFixed: r.fixed, virtual: true });
      }
    });
    day = addLocalDays(day, 1, tz);
  }
  return out;
}

export const overlaps = (a: { startAt: Date; endAt: Date }, b: { startAt: Date; endAt: Date }) =>
  a.startAt < b.endAt && b.startAt < a.endAt;

export interface Conflict {
  a: Slot;
  b: Slot;
  suggestion: string;
  /** Créneau alternatif proposé pour l'élément déplaçable, s'il existe */
  proposedSlot?: { eventId: string; startAt: Date; endAt: Date };
}

/** Cherche le premier créneau libre de même durée le même jour (entre 8 h et 23 h). */
export function findFreeSlot(target: Slot, all: Slot[], dayStartHour = 8, dayEndHour = 23, tz: string = DEFAULT_TZ, notBefore?: Date) {
  const duration = target.endAt.getTime() - target.startAt.getTime();
  const dayStart = atLocalTime(target.startAt, `${dayStartHour}:00`, tz);
  const dayEnd = atLocalTime(target.startAt, `${dayEndHour}:00`, tz);
  // Seuls les éléments de cette journée peuvent gêner.
  const others = all.filter((s) => s.id !== target.id && s.startAt < dayEnd && s.endAt > dayStart);
  // Essais par pas de 15 min, en partant de l'heure d'origine puis en élargissant.
  const step = 15 * 60_000;
  const candidates: number[] = [];
  // Jamais de créneau déjà commencé : une proposition dans le passé n'est pas « disponible ».
  const earliest = Math.max(dayStart.getTime(), notBefore ? Math.ceil(notBefore.getTime() / step) * step : -Infinity);
  for (let t = earliest; t + duration <= dayEnd.getTime(); t += step) candidates.push(t);
  candidates.sort((x, y) => Math.abs(x - target.startAt.getTime()) - Math.abs(y - target.startAt.getTime()));
  for (const t of candidates) {
    const slot = { startAt: new Date(t), endAt: new Date(t + duration) };
    if (!others.some((o) => overlaps(o, slot))) return slot;
  }
  return null;
}



/**
 * Détecte les chevauchements et propose une réorganisation qui ne touche
 * jamais aux éléments non déplaçables (soins, aide humaine, routines fixes).
 */
export function detectConflicts(slots: Slot[], tz: string = DEFAULT_TZ, now?: Date): Conflict[] {
  const fmt = (d: Date) => fmtHm(d, tz);
  const sorted = [...slots].sort((x, y) => x.startAt.getTime() - y.startAt.getTime());
  const conflicts: Conflict[] = [];
  for (let i = 0; i < sorted.length; i++) {
    for (let j = i + 1; j < sorted.length && sorted[j].startAt < sorted[i].endAt; j++) {
      const a = sorted[i];
      const b = sorted[j];
      if (!overlaps(a, b)) continue;
      const aFixed = isImmovable(a);
      const bFixed = isImmovable(b);
      if (aFixed && bFixed) {
        conflicts.push({
          a, b,
          suggestion: `« ${a.title} » et « ${b.title} » se chevauchent et ne sont pas déplaçables par l'application. Contactez les personnes concernées pour convenir d'un autre horaire.`,
        });
        continue;
      }
      const movable = !bFixed && !b.virtual ? b : !aFixed && !a.virtual ? a : null;
      const free = movable ? findFreeSlot(movable, sorted, 8, 23, tz, now) : null;
      conflicts.push({
        a, b,
        suggestion: movable && free
          ? `Déplacer « ${movable.title} » de ${fmt(movable.startAt)} à ${fmt(free.startAt)} libérerait le créneau.`
          : movable
            ? `Aucun créneau libre trouvé le même jour pour « ${movable.title} ». Envisagez un autre jour.`
            : `« ${a.title} » et « ${b.title} » se chevauchent. Ajustez manuellement l'un des deux.`,
        proposedSlot: movable && free ? { eventId: movable.id, ...free } : undefined,
      });
    }
  }
  return conflicts;
}
