import { describe, expect, it } from 'vitest';
import type { LifeRoutine, RoutineException } from '@prisma/client';
import { describeRecurrence, expandLifeRoutines, occursOn } from '../src/modules/life/recurrence';
import { localDateStr, localParts, zoned } from '../src/lib/tz';

const TZ = 'Europe/Paris';
const base = (over: Partial<LifeRoutine> = {}, exceptions: RoutineException[] = []) => ({
  id: 'r1', userId: 'u', title: 'Kiné', category: 'CARE', prescribed: true, isFixed: true, freq: 'WEEKLY', interval: 1,
  byWeekday: [1], byMonthDay: null, startTime: '09:00', durationMinutes: 60, startsOn: '2027-01-04', endsOn: null,
  helperId: null, prepMinutes: 0, reminderMinutes: [], location: null, notes: null, createdAt: new Date(), updatedAt: new Date(),
  ...over, exceptions,
}) as LifeRoutine & { exceptions: RoutineException[] };

const dates = (r: ReturnType<typeof base>, from: string, to: string) =>
  expandLifeRoutines([r], zoned(+from.slice(0, 4), +from.slice(5, 7), +from.slice(8), 0, 0, TZ), zoned(+to.slice(0, 4), +to.slice(5, 7), +to.slice(8), 0, 0, TZ), TZ).map((o) => o.date);

describe('Freedom Life — récurrences', () => {
  it('hebdomadaire, lundi et jeudi, une semaine sur deux', () => {
    const r = base({ byWeekday: [1, 4], interval: 2 });
    expect(dates(r, '2027-01-01', '2027-01-26')).toEqual(['2027-01-04', '2027-01-07', '2027-01-18', '2027-01-21']);
    expect(describeRecurrence(r)).toBe('lundi et jeudi, une semaine sur 2');
  });

  it('semaine comptée depuis le lundi de la date de début (début un mercredi)', () => {
    // Début mercredi 6 janvier, lundi et vendredi, une semaine sur deux : le vendredi 8 est dans la semaine 0.
    const r = base({ byWeekday: [1, 5], interval: 2, startsOn: '2027-01-06' });
    expect(dates(r, '2027-01-01', '2027-01-26')).toEqual(['2027-01-08', '2027-01-18', '2027-01-22']);
  });

  it('mensuelle le 31 : ramenée au dernier jour des mois courts', () => {
    const r = base({ freq: 'MONTHLY', byMonthDay: 31, startsOn: '2027-01-31' });
    expect(dates(r, '2027-01-01', '2027-05-01')).toEqual(['2027-01-31', '2027-02-28', '2027-03-31', '2027-04-30']);
    expect(describeRecurrence(r)).toBe('le 31 de chaque mois');
  });

  it('quotidienne tous les 3 jours, bornée par une date de fin', () => {
    const r = base({ freq: 'DAILY', interval: 3, endsOn: '2027-01-13' });
    expect(dates(r, '2027-01-01', '2027-01-31')).toEqual(['2027-01-04', '2027-01-07', '2027-01-10', '2027-01-13']);
  });

  it('même heure locale de part et d’autre du changement d’heure', () => {
    const r = base({ freq: 'DAILY', startsOn: '2027-03-26' });
    const occ = expandLifeRoutines([r], zoned(2027, 3, 26, 0, 0, TZ), zoned(2027, 3, 30, 0, 0, TZ), TZ);
    expect(occ.map((o) => localParts(o.startAt, TZ).hour)).toEqual([9, 9, 9, 9]);
    // 28 mars 2027 : passage à l'heure d'été, 9 h locale = 7 h UTC (contre 8 h UTC la veille).
    expect(occ.map((o) => o.startAt.getUTCHours())).toEqual([8, 8, 7, 7]);
  });

  it('exceptions : occurrence annulée et occurrence déplacée (même vers un autre jour)', () => {
    const ex = [
      { id: 'e1', routineId: 'r1', date: '2027-01-11', kind: 'SKIP', newStartAt: null, newEndAt: null, createdAt: new Date() },
      { id: 'e2', routineId: 'r1', date: '2027-01-18', kind: 'MOVE', newStartAt: zoned(2027, 1, 19, 14, 0, TZ), newEndAt: zoned(2027, 1, 19, 15, 0, TZ), createdAt: new Date() },
    ] as RoutineException[];
    const r = base({}, ex);
    const occ = expandLifeRoutines([r], zoned(2027, 1, 1, 0, 0, TZ), zoned(2027, 1, 26, 0, 0, TZ), TZ);
    expect(occ.map((o) => o.date)).toEqual(['2027-01-04', '2027-01-18', '2027-01-25']);
    const moved = occ.find((o) => o.date === '2027-01-18')!;
    expect(moved.moved).toBe(true);
    expect(localDateStr(moved.startAt, TZ)).toBe('2027-01-19');
    expect(moved.isFixed).toBe(true);
  });

  it('pas d’occurrence avant la date de début', () => {
    expect(occursOn(base(), '2026-12-28')).toBe(false);
    expect(occursOn(base(), '2027-01-04')).toBe(true);
  });
});
