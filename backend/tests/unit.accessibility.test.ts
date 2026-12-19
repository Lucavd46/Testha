import { describe, expect, it } from 'vitest';
import { accessLevel, checkNeeds, isStale, matchScore } from '../src/modules/places/accessibility';

const a = (key: string, value: string | null, status: 'VERIFIED' | 'DECLARED' | 'UNKNOWN', verifiedAt: Date | null = new Date()) =>
  ({ key, value, status, verifiedAt, source: null }) as any;

describe('accessLevel — ne jamais déclarer accessible sans données', () => {
  it('aucune donnée → unknown', () => expect(accessLevel([])).toBe('unknown'));
  it('entrée inconnue mais toilettes connues → unknown', () =>
    expect(accessLevel([a('ACCESSIBLE_TOILET', 'yes', 'VERIFIED')])).toBe('unknown'));
  it('statut UNKNOWN avec valeur → unknown', () =>
    expect(accessLevel([a('ENTRANCE_STEP_FREE', 'yes', 'UNKNOWN')])).toBe('unknown'));
  it('entrée avec marches → not_accessible', () => expect(accessLevel([a('ENTRANCE_STEP_FREE', 'no', 'DECLARED')])).toBe('not_accessible'));
  it('entrée OK mais toilettes inconnues → partial', () => expect(accessLevel([a('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED')])).toBe('partial'));
  it('tout vérifié → verified_accessible', () =>
    expect(accessLevel([a('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED'), a('ACCESSIBLE_TOILET', 'yes', 'VERIFIED')])).toBe('verified_accessible'));
  it('une info déclarée → declared_accessible', () =>
    expect(accessLevel([a('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED'), a('ACCESSIBLE_TOILET', 'yes', 'DECLARED')])).toBe('declared_accessible'));
  it('vérification ancienne → rétrogradé en declared_accessible', () => {
    const old = new Date(Date.now() - 800 * 86400_000);
    const attrs = [a('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED', old), a('ACCESSIBLE_TOILET', 'yes', 'VERIFIED')];
    expect(isStale(attrs[0])).toBe(true);
    expect(accessLevel(attrs)).toBe('declared_accessible');
  });
});

describe('checkNeeds', () => {
  const attrs = [a('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED'), a('DOOR_WIDTH_CM', '80', 'DECLARED'), a('PMR_SEATING', 'partial', 'DECLARED')];
  it('classe chaque besoin en met / unmet / unknown', () => {
    const r = checkNeeds(attrs, { accessNeeds: ['step_free_entrance', 'wide_door', 'accessible_toilet', 'pmr_seating', 'quiet_space'], minDoorWidthCm: 85 });
    expect(r.map((x) => [x.need, x.result])).toEqual([
      ['step_free_entrance', 'met'],
      ['wide_door', 'unmet'],
      ['accessible_toilet', 'unknown'],
      ['pmr_seating', 'unknown'], // « partiel » n'est jamais compté comme satisfait
      ['quiet_space', 'unknown'], // non couvert par les données : jamais supposé
    ]);
  });
  it('un besoin non satisfait pénalise fortement le score', () => {
    const good = checkNeeds([a('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED')], { accessNeeds: ['step_free_entrance'], minDoorWidthCm: null });
    const bad = checkNeeds([a('ENTRANCE_STEP_FREE', 'no', 'VERIFIED')], { accessNeeds: ['step_free_entrance'], minDoorWidthCm: null });
    expect(matchScore([a('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED')], good)).toBeGreaterThan(matchScore([a('ENTRANCE_STEP_FREE', 'no', 'VERIFIED')], bad) + 10);
  });
});
