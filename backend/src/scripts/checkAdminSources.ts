import { GUIDE, type Source } from '../modules/admin/guide';
import { checkSource, type Fetched } from '../modules/admin/sourceCheck';

/**
 * Veille des pages officielles : `npm run check:sources` (option --report : ne jamais échouer).
 * Lecture seule de pages publiques ; aucune donnée d'utilisateur n'est lue ni envoyée.
 */
async function load(url: string): Promise<Fetched> {
  for (let attempt = 1; ; attempt++) {
    try {
      const res = await fetch(url, { headers: { 'user-agent': 'Mozilla/5.0 (compatible; verification-de-sources/1.0)', 'accept-language': 'fr' }, signal: AbortSignal.timeout(20_000) });
      if (res.status >= 500 && attempt < 3) throw new Error(String(res.status));
      const html = (res.headers.get('content-type') ?? '').includes('html') ? await res.text() : null;
      if (html === null) await res.body?.cancel();
      return { status: res.status, html, lastModified: res.headers.get('last-modified') };
    } catch {
      if (attempt >= 3) return { status: 0, html: null, lastModified: null };
      await new Promise((r) => setTimeout(r, attempt * 2000));
    }
  }
}

async function main() {
  const sources = [...new Map(GUIDE.flatMap((g) => g.sources).map((s): [string, Source] => [s.url, s])).values()];
  const results = await Promise.all(sources.map(async (s) => ({ source: s, ...checkSource(s, await load(s.url)) })));
  const mark = { ok: 'INCHANGÉE', changed: 'À RELIRE', unreadable: 'NON VÉRIFIÉE' } as const;
  for (const r of results) console.log(`${mark[r.state].padEnd(13)} ${r.source.label}\n              ${r.detail}\n              ${r.source.url}`);
  const alerts = results.filter((r) => r.state !== 'ok');
  console.log(`\n${results.length - alerts.length} source(s) sur ${results.length} inchangée(s).`);
  if (alerts.length) {
    console.log('Relire ces pages, corriger src/modules/admin/guide.ts si besoin, puis mettre à jour publisherCheckedOn et readOn.');
    if (!process.argv.includes('--report')) process.exitCode = 1;
  }
}

void main();
