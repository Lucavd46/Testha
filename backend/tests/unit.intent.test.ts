import { describe, expect, it } from 'vitest';
import { parseIntent } from '../src/modules/planner/intent';

// Mercredi 16 décembre 2026, 10 h (heure de Paris)
const NOW = new Date(2026, 11, 16, 10, 0);

describe('parseIntent', () => {
  it('concert samedi soir avec des amis', () => {
    const i = parseIntent('Je veux aller à un concert samedi soir avec mes amis', NOW);
    expect(i.categories[0]).toBe('CONCERT_VENUE');
    expect(i.date.getDay()).toBe(6);
    expect(i.date.getDate()).toBe(19);
    expect(i.startTime).toBe('20:00');
    expect(i.withOthers).toBe(true);
    expect(i.companionsLabel).toBe('avec vos amis');
  });
  it('heure explicite et demain', () => {
    const i = parseIntent('Restaurant demain à 21h30', NOW);
    expect(i.categories).toEqual(['RESTAURANT']);
    expect(i.date.getDate()).toBe(17);
    expect(i.startTime).toBe('21:30');
    expect(i.timeExplicit).toBe(true);
  });
  it('déjeuner = midi', () => expect(parseIntent('un déjeuner vendredi', NOW).startTime).toBe('12:30'));
  it('date au format jour mois', () => {
    const i = parseIntent('cinéma le 2 janvier', NOW);
    expect(i.date.getFullYear()).toBe(2027);
    expect(i.date.getMonth()).toBe(0);
    expect(i.categories).toEqual(['CINEMA']);
  });
  it.each([['dans 6 jours', 6], ['dans deux jours', 2], ['dans huit jours', 7], ['dans quinze jours', 14], ['dans une semaine', 7], ['dans 3 semaines', 21], ['dans 1 jour', 1]])('« %s » : jamais compris comme aujourd’hui', (words, days) => {
    const i = parseIntent(`un restaurant ${words} à 19h30`, NOW);
    expect(Math.round((i.date.getTime() - parseIntent('un restaurant ce soir à 19h30', NOW).date.getTime()) / 86_400_000)).toBe(days);
    expect(i.startTime).toBe('19:30');
  });
  it('« samedi en huit » : le samedi d’après', () => {
    const at = (t: string) => parseIntent(t, NOW).date.getTime();
    expect(at('un ciné samedi en huit') - at('un ciné samedi')).toBe(7 * 86_400_000);
  });
  it('ville connue détectée', () => expect(parseIntent('un bar à Lyon ce soir', NOW, ['Paris', 'Lyon']).city).toBe('Lyon'));
  it('envie non reconnue → aucune catégorie, pas d’invention', () => {
    const i = parseIntent('je m’ennuie', NOW);
    expect(i.categories).toEqual([]);
    expect(i.dateExplicit).toBe(false);
  });
  it("« samedi soir » dit un samedi après l'heure : le samedi suivant, jamais dans le passé", () => {
    const satLate = new Date('2026-12-19T22:30:00Z'); // samedi 23 h 30 à Paris
    const r = parseIntent('un concert samedi soir', satLate, [], 'Europe/Paris');
    expect(r.date.toISOString()).toBe('2026-12-25T23:00:00.000Z'); // samedi 26 décembre, minuit local
    const satNoon = new Date('2026-12-19T11:00:00Z');
    expect(parseIntent('un concert samedi soir', satNoon, [], 'Europe/Paris').date.toISOString()).toBe('2026-12-18T23:00:00.000Z');
  });
});
