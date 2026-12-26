import { describe, expect, it } from 'vitest';
import { checkNeeds } from '../src/modules/places/accessibility';
import { freedomScore } from '../src/modules/places/score';

const now = new Date('2027-01-10T12:00:00Z');
const recent = new Date('2026-11-01T00:00:00Z');
const attr = (key: string, value: string, status: 'VERIFIED' | 'DECLARED', extra: object = {}) =>
  ({ key, value, status, verifiedAt: status === 'VERIFIED' ? recent : null, source: 't', collectedAt: recent, contested: false, updatedAt: recent, ...extra }) as any;
const score = (attrs: any[], accessNeeds: string[], essentialNeeds: string[] | null = null) =>
  freedomScore(attrs, checkNeeds(attrs, { accessNeeds, minDoorWidthCm: null, essentialNeeds } as any, now), now);

describe('Freedom Score', () => {
  it('un besoin indispensable non satisfait n’est jamais compensé', () => {
    const attrs = [attr('ENTRANCE_STEP_FREE', 'no', 'VERIFIED'), attr('ACCESSIBLE_TOILET', 'yes', 'VERIFIED'), attr('ELEVATOR', 'yes', 'VERIFIED'), attr('PMR_PARKING', 'yes', 'VERIFIED')];
    const s = score(attrs, ['step_free_entrance', 'accessible_toilet', 'elevator', 'pmr_parking'], ['step_free_entrance']);
    expect(s.compatibility).toBe('incompatible');
    expect(s.compatibilityScore).toBe(0);
    expect(s.summary).toContain('entrée sans marche');
    // La confiance reste élevée : les données sont fiables, c'est le lieu qui ne convient pas.
    expect(s.confidence).toBe(100);
  });

  it('compatibilité et confiance sont indépendantes', () => {
    const verified = score([attr('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED'), attr('ACCESSIBLE_TOILET', 'yes', 'VERIFIED')], ['step_free_entrance', 'accessible_toilet']);
    const declared = score([attr('ENTRANCE_STEP_FREE', 'yes', 'DECLARED'), attr('ACCESSIBLE_TOILET', 'yes', 'DECLARED')], ['step_free_entrance', 'accessible_toilet']);
    expect(verified.compatibilityScore).toBe(100);
    expect(declared.compatibilityScore).toBe(100);
    expect(verified.confidence).toBe(100);
    expect(declared.confidence).toBe(60);
    expect(declared.confidenceLabel).toBe('moyenne');
  });

  it('un besoin inconnu n’est pas compté comme satisfait et rend le résultat incertain', () => {
    const s = score([attr('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED')], ['step_free_entrance', 'accessible_toilet']);
    expect(s.compatibility).toBe('uncertain');
    expect(s.compatibilityScore).toBe(50);
    expect(s.factors.find((f) => f.need === 'accessible_toilet')!.explanation).toContain('Non compté comme satisfait');
  });

  it('une info contredite ou trop ancienne fait baisser la confiance, pas seulement le score', () => {
    const old = new Date('2020-01-01T00:00:00Z');
    const s = score(
      [attr('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED', { contested: true }), attr('ACCESSIBLE_TOILET', 'yes', 'DECLARED', { collectedAt: old, updatedAt: old })],
      ['step_free_entrance', 'accessible_toilet'],
    );
    expect(s.compatibility).toBe('uncertain');
    expect(s.confidence).toBe(0);
    expect(s.factors[0].explanation).toMatch(/contredite/);
    expect(s.factors[1].explanation).toMatch(/trop ancienne/);
  });

  it('besoin secondaire non satisfait : compatible, score réduit, explication', () => {
    const s = score([attr('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED'), attr('PMR_PARKING', 'no', 'VERIFIED')], ['step_free_entrance', 'pmr_parking'], ['step_free_entrance']);
    expect(s.compatibility).toBe('compatible');
    expect(s.compatibilityScore).toBe(75);
    expect(s.summary).toMatch(/secondaire/);
  });

  it('sans besoin déclaré : pas de score de compatibilité inventé', () => {
    const s = score([attr('ENTRANCE_STEP_FREE', 'yes', 'VERIFIED')], []);
    expect(s.compatibility).toBe('no_needs');
    expect(s.compatibilityScore).toBeNull();
    expect(s.confidence).toBe(25);
  });
});
