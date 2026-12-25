import { describe, expect, it } from 'vitest';
import type { Source } from '../src/modules/admin/guide';
import { checkSource, publishedDate } from '../src/modules/admin/sourceCheck';

const page = (html: string) => ({ status: 200, html, lastModified: null });
const source: Source = { label: 'Page test', url: 'https://exemple.invalid', publisherCheckedOn: '2026-09-14', readOn: '2026-12-24' };

describe('veille des pages officielles', () => {
  it('lit la date publiée, balises et accents compris', () => {
    expect(publishedDate('<p>V&eacute;rifi&eacute; le <b>14&nbsp;septembre 2026</b></p>')).toBe('2026-09-14');
    expect(publishedDate('<span>Vérifié le 1er août 2026 - Direction</span>')).toBe('2026-08-01');
    expect(publishedDate('Mis à jour le 09/10/2026')).toBe('2026-10-09');
    expect(publishedDate('Vérifié le 3 brumaire 2026')).toBeNull();
    expect(publishedDate('<p>Aucune date</p>')).toBeNull();
  });

  it('même date : inchangée ; autre date ou page disparue : à relire', () => {
    expect(checkSource(source, page('Vérifié le 14 septembre 2026')).state).toBe('ok');
    expect(checkSource(source, page('Vérifié le 2 janvier 2027')).state).toBe('changed');
    expect(checkSource(source, { status: 404, html: null, lastModified: null }).state).toBe('changed');
  });

  it('ne prétend jamais avoir vérifié une page illisible', () => {
    expect(checkSource(source, page('<p>Accès refusé</p>')).state).toBe('unreadable');
    expect(checkSource(source, { status: 403, html: null, lastModified: null }).state).toBe('unreadable');
    expect(checkSource(source, { status: 0, html: null, lastModified: null }).state).toBe('unreadable');
  });

  it('document sans date publiée : date du fichier comparée à la relecture', () => {
    const pdf = { ...source, publisherCheckedOn: null };
    expect(checkSource(pdf, { status: 200, html: null, lastModified: 'Mon, 10 Jun 2024 08:00:00 GMT' }).state).toBe('ok');
    expect(checkSource(pdf, { status: 200, html: null, lastModified: 'Fri, 01 Jan 2027 08:00:00 GMT' }).state).toBe('changed');
    expect(checkSource(pdf, { status: 200, html: null, lastModified: null }).state).toBe('unreadable');
  });
});
