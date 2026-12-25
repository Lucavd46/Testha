import type { Source } from './guide';

/**
 * Veille des pages officielles de Freedom Admin.
 *
 * Aucune empreinte de page n'est comparée (menus et bandeaux changent sans cesse) : seule compte la date de
 * vérification publiée par l'éditeur. Pour un document sans date publiée, la date du fichier est comparée à
 * notre dernière relecture. L'outil alerte ; la relecture et la correction restent humaines.
 */
export type SourceState = 'ok' | 'changed' | 'unreadable';
export interface Fetched {
  status: number;
  html: string | null;
  lastModified: string | null;
}

const MONTHS = ['janvier', 'fevrier', 'mars', 'avril', 'mai', 'juin', 'juillet', 'aout', 'septembre', 'octobre', 'novembre', 'decembre'];

/** Date « Vérifié le 14 septembre 2026 » ou « Mis à jour le 09/10/2026 » → 2026-09-14. */
export function publishedDate(html: string): string | null {
  const text = html
    .replace(/<[^>]+>/g, ' ')
    .replace(/&nbsp;|&#160;/g, ' ')
    .replace(/&eacute;/g, 'é').replace(/&agrave;/g, 'à').replace(/&ucirc;/g, 'û')
    .normalize('NFD').replace(/[\u0300-\u036f]/g, '')
    .replace(/\s+/g, ' ')
    .toLowerCase();
  const m = /(?:verifie|mis a jour|mise a jour|modifie)e? le :? ?(?:(\d{1,2})(?:er)? ([a-z]+) (\d{4})|(\d{2})\/(\d{2})\/(\d{4}))/.exec(text);
  if (!m) return null;
  const month = m[2] ? MONTHS.indexOf(m[2]) + 1 : Number(m[5]);
  if (month < 1 || month > 12) return null;
  const pad = (n: string | number) => String(n).padStart(2, '0');
  return `${m[3] ?? m[6]}-${pad(month)}-${pad(m[1] ?? m[4])}`;
}

export function checkSource(source: Source, page: Fetched): { state: SourceState; detail: string } {
  if (page.status === 404 || page.status === 410) return { state: 'changed', detail: `page disparue (${page.status})` };
  if (page.status !== 200) return { state: 'unreadable', detail: page.status ? `réponse ${page.status}` : 'site injoignable' };
  if (source.publisherCheckedOn) {
    const found = page.html ? publishedDate(page.html) : null;
    if (!found) return { state: 'unreadable', detail: 'date de vérification introuvable sur la page' };
    return found === source.publisherCheckedOn
      ? { state: 'ok', detail: `toujours datée du ${found}` }
      : { state: 'changed', detail: `datée du ${found}, relue à la version du ${source.publisherCheckedOn}` };
  }
  const modified = page.lastModified ? new Date(page.lastModified) : null;
  if (!modified || Number.isNaN(modified.getTime())) return { state: 'unreadable', detail: 'aucune date publiée : relecture à la main' };
  const day = modified.toISOString().slice(0, 10);
  return day > source.readOn ? { state: 'changed', detail: `fichier modifié le ${day}, relu le ${source.readOn}` } : { state: 'ok', detail: `fichier inchangé depuis le ${day}` };
}
