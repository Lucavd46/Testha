import { Router, type Response } from 'express';
import rateLimit from 'express-rate-limit';
import { ah, HttpError } from '../../lib/errors';
import { decryptJson } from '../../lib/crypto';
import { fmtDayFr, fmtHm } from '../../lib/tz';
import { getFullProfile } from '../profile/service';
import { loadAgendaItems } from '../life/agenda';
import { buildIcs } from '../life/ics';
import { sharedScheduleView } from '../life/routes';
import { resolveShare } from './service';
import type { RenderedSection } from '../pass/content';

/**
 * Pages et données publiques des partages (sans connexion) : Freedom Pass (/p/:jeton),
 * planning partagé (/s/:jeton), abonnement iCalendar. Jamais indexées, jamais mises en cache.
 */
const limiter = rateLimit({ windowMs: 60_000, limit: 60, standardHeaders: 'draft-7', legacyHeaders: false });

function noStore(res: Response) {
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('X-Robots-Tag', 'noindex, nofollow');
  res.setHeader('Referrer-Policy', 'no-referrer');
}

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

function page(title: string, body: string) {
  return `<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow"><title>${esc(title)}</title>
<style>body{font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;margin:0;background:#f6f5fb;color:#17142b;font-size:1.15rem;line-height:1.5}main{max-width:40rem;margin:0 auto;padding:1.25rem}h1{font-size:1.6rem;margin:.2rem 0 1rem;color:#3a2aa8}h2{font-size:1.2rem;margin:0 0 .4rem}section{background:#fff;border-radius:16px;padding:1rem 1.1rem;margin:0 0 .9rem;border:1px solid #dcd8ef}ul{margin:0;padding-left:1.2rem}li{margin:.25rem 0}.meta{font-size:.95rem;color:#4a4760}footer{font-size:.9rem;color:#4a4760;margin-top:1.4rem}@media (prefers-color-scheme:dark){body{background:#121020;color:#f1effa}section{background:#1d1a31;border-color:#36315a}h1{color:#b9adff}.meta,footer{color:#c4c0dc}}</style></head><body><main>${body}</main></body></html>`;
}

function errorPage(res: Response, e: unknown) {
  const status = e instanceof HttpError ? e.status : 500;
  const msg = e instanceof HttpError ? e.message : 'Une erreur est survenue.';
  res.status(status).type('html').send(page('Partage indisponible', `<h1>Partage indisponible</h1><p>${esc(msg)}</p>`));
}

export const publicPagesRouter = Router();
export const publicApiRouter = Router();
// Limiteur par route : un `router.use` s'appliquerait aussi à toutes les requêtes qui traversent le routeur.

async function passData(token: string) {
  const s = await resolveShare(token, 'PASS');
  const snap = decryptJson<{ rendered: RenderedSection[] }>(s.snapshotEnc, { rendered: [] });
  const tz = (await getFullProfile(s.userId)).timeZone;
  return { sections: snap.rendered, expiresAt: s.expiresAt!, tz };
}

publicApiRouter.get(
  '/pass/:token',
  limiter,
  ah(async (req, res) => {
    noStore(res);
    const d = await passData(String(req.params.token));
    res.json({ sections: d.sections, expiresAt: d.expiresAt, notice: 'Informations partagées volontairement par leur titulaire, pour une durée limitée.' });
  }),
);

publicPagesRouter.get('/p/:token', limiter, async (req, res) => {
  noStore(res);
  try {
    const d = await passData(String(req.params.token));
    const body = [
      '<h1>Freedom Pass</h1>',
      `<p class="meta">Carte partagée volontairement, valable jusqu’au ${esc(fmtDayFr(d.expiresAt, d.tz))} à ${esc(fmtHm(d.expiresAt, d.tz))}.</p>`,
      ...d.sections.map((s) => `<section aria-labelledby="h-${s.key}"><h2 id="h-${s.key}">${esc(s.title)}</h2><ul>${s.lines.map((l) => `<li>${esc(l)}</li>`).join('')}</ul></section>`),
      '<footer>Merci de votre attention. Ces informations ne doivent pas être copiées ni conservées. Le titulaire peut révoquer ce lien à tout moment. UNLIMITED.</footer>',
    ].join('');
    res.type('html').send(page('Freedom Pass', body));
  } catch (e) {
    errorPage(res, e);
  }
});

async function scheduleData(token: string) {
  const s = await resolveShare(token, 'SCHEDULE');
  const scope = s.scope as { categories: string[]; detail: 'busy' | 'titles'; includeLocation?: boolean; days: number };
  const v = await sharedScheduleView(s.userId, scope);
  return { label: s.label, expiresAt: s.expiresAt!, ...v };
}

publicApiRouter.get(
  '/schedule/:token',
  limiter,
  ah(async (req, res) => {
    noStore(res);
    const d = await scheduleData(String(req.params.token));
    res.json({ label: d.label, timeZone: d.timeZone, from: d.from, to: d.to, expiresAt: d.expiresAt, items: d.items });
  }),
);

publicPagesRouter.get('/s/:token', limiter, async (req, res) => {
  noStore(res);
  try {
    const d = await scheduleData(String(req.params.token));
    const byDay = new Map<string, typeof d.items>();
    for (const i of d.items) {
      const k = fmtDayFr(i.startAt, d.timeZone);
      byDay.set(k, [...(byDay.get(k) ?? []), i]);
    }
    const body = [
      `<h1>${esc(d.label ?? 'Planning partagé')}</h1>`,
      `<p class="meta">Partage valable jusqu’au ${esc(fmtDayFr(d.expiresAt, d.timeZone))} à ${esc(fmtHm(d.expiresAt, d.timeZone))}. Seuls les éléments choisis par le titulaire sont visibles.</p>`,
      byDay.size ? [...byDay].map(([day, items]) => `<section><h2>${esc(day)}</h2><ul>${items.map((i) => `<li>${esc(fmtHm(i.startAt, d.timeZone))}–${esc(fmtHm(i.endAt, d.timeZone))} : ${esc(i.title)}${'location' in i && i.location ? ` (${esc(String(i.location))})` : ''}</li>`).join('')}</ul></section>`).join('') : '<section><p>Rien de prévu sur la période partagée.</p></section>',
      '<footer>UNLIMITED. Le titulaire peut révoquer ce lien à tout moment.</footer>',
    ].join('');
    res.type('html').send(page('Planning partagé', body));
  } catch (e) {
    errorPage(res, e);
  }
});

publicApiRouter.get('/ics/:token', limiter, async (req, res) => {
  noStore(res);
  try {
    const token = String(req.params.token).replace(/\.ics$/, '');
    const s = await resolveShare(token, 'ICS_FEED');
    const scope = s.scope as { categories: string[]; detail: 'busy' | 'titles' };
    const from = new Date(Date.now() - 7 * 86400_000);
    const { items } = await loadAgendaItems(s.userId, from, new Date(Date.now() + 62 * 86400_000));
    const cats = new Set(scope.categories);
    res.type('text/calendar; charset=utf-8').send(buildIcs(items.filter((i) => cats.has(i.category as string)), { name: s.label ?? 'UNLIMITED', detail: scope.detail }));
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    res.status(status).type('text/plain').send(e instanceof HttpError ? e.message : 'Erreur');
  }
});
