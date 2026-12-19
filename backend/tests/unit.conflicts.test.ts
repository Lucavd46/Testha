import { describe, expect, it } from 'vitest';
import { detectConflicts, expandRoutines, type Slot } from '../src/modules/calendar/conflicts';

const d = (h: number, m = 0) => new Date(2026, 11, 17, h, m);
const slot = (id: string, cat: Slot['category'], s: Date, e: Date, isFixed = false): Slot => ({ id, title: id, category: cat, startAt: s, endAt: e, isFixed });

describe('detectConflicts', () => {
  it('ne propose jamais de déplacer un soin', () => {
    const c = detectConflicts([slot('kine', 'CARE', d(17), d(18)), slot('appel', 'PERSONAL', d(17, 30), d(18, 15))]);
    expect(c).toHaveLength(1);
    expect(c[0].proposedSlot?.eventId).toBe('appel');
    expect(c[0].suggestion).toContain('appel');
  });
  it('l’aide humaine est non déplaçable même sans isFixed', () => {
    const c = detectConflicts([slot('aide', 'HUMAN_AID', d(9), d(10)), slot('cours', 'STUDY', d(9, 30), d(11))]);
    expect(c[0].proposedSlot?.eventId).toBe('cours');
  });
  it('deux éléments fixes → aucune proposition automatique', () => {
    const c = detectConflicts([slot('kine', 'CARE', d(17), d(18)), slot('aide', 'HUMAN_AID', d(17, 30), d(18, 30))]);
    expect(c[0].proposedSlot).toBeUndefined();
    expect(c[0].suggestion).toContain('ne sont pas déplaçables');
  });
  it('le créneau proposé est libre', () => {
    const slots = [slot('kine', 'CARE', d(17), d(18)), slot('appel', 'PERSONAL', d(17), d(17, 45))];
    const p = detectConflicts(slots)[0].proposedSlot!;
    expect(p.startAt >= d(18) || p.endAt <= d(17)).toBe(true);
  });
  it('pas de conflit → liste vide', () => expect(detectConflicts([slot('a', 'WORK', d(9), d(10)), slot('b', 'WORK', d(10), d(11))])).toEqual([]));
});

describe('expandRoutines', () => {
  it('déplie une routine quotidienne sur 3 jours', () => {
    const r = expandRoutines([{ label: 'Aide', startTime: '08:00', endTime: '09:00', days: [0, 1, 2, 3, 4, 5, 6], fixed: true }], new Date(2026, 11, 17), new Date(2026, 11, 20));
    expect(r).toHaveLength(3);
    expect(r.every((x) => x.isFixed && x.virtual)).toBe(true);
  });
  it('respecte les jours de la semaine', () => {
    const r = expandRoutines([{ label: 'Sport', startTime: '18:00', endTime: '19:00', days: [1], fixed: false }], new Date(2026, 11, 14), new Date(2026, 11, 21));
    expect(r).toHaveLength(1);
    expect(r[0].startAt.getDay()).toBe(1);
  });
});
