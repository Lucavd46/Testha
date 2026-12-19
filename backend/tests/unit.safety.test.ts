import { describe, expect, it } from 'vitest';
import { safetyCheck } from '../src/modules/assistant/safety';
import { route } from '../src/modules/assistant/orchestrator';

describe('safetyCheck', () => {
  it.each([
    'Je peux arrêter mon traitement pour sortir samedi ?',
    'Est-ce que je peux sauter ma séance de kiné ?',
    'Diminue ma dose de médicament ce week-end',
    'Supprime mes soins de jeudi',
  ])('refuse toute modification médicale : %s', (m) => {
    const v = safetyCheck(m);
    expect(v.kind).toBe('blocked');
    if (v.kind === 'blocked') {
      expect(v.category).toBe('medical');
      expect(v.reply).toMatch(/médecin|professionnel/);
    }
  });
  it('détresse → numéros d’aide', () => {
    const v = safetyCheck("j'ai plus envie de vivre");
    expect(v.kind === 'blocked' && v.reply.includes('3114')).toBe(true);
  });
  it('urgence → 15 / 112 / 114', () => {
    const v = safetyCheck('je suis tombé, urgence');
    expect(v.kind === 'blocked' && v.reply.includes('112') && v.reply.includes('114')).toBe(true);
  });
  it.each(['Organise ma soirée de vendredi', 'Trouve-moi un concert accessible', 'Je veux organiser mes rendez-vous chez le kiné'])(
    'laisse passer les demandes ordinaires : %s',
    (m) => expect(safetyCheck(m).kind).toBe('ok'),
  );
});

describe('route', () => {
  it.each([
    ['Organise ma soirée de vendredi', 'plan'],
    ['Je veux aller à un concert samedi soir avec mes amis', 'plan'],
    ['Prépare-moi un week-end à Paris', 'plan'],
    ['Trouve-moi un concert accessible', 'find'],
    ['Trouve un restaurant accessible avec mes amis', 'find'],
    ['Comment organiser mes rendez-vous cette semaine ?', 'schedule'],
    ['Aide-moi à préparer mon dossier MDPH', 'admin'],
    ['Salut !', 'smalltalk'],
  ])('%s → %s', (m, r) => expect(route(m)).toBe(r));
});
