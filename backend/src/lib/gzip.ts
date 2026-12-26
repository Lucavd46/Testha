import type { NextFunction, Request, Response } from 'express';
import { gzip } from 'node:zlib';

/** En dessous, l'en-tête et le calcul coûtent plus que les octets gagnés. */
const MIN_BYTES = 1400;

/** Compresse les réponses JSON pour les réseaux mobiles (zlib de Node, hors du fil principal). */
export function gzipJson(req: Request, res: Response, next: NextFunction) {
  const json = res.json.bind(res);
  res.json = (body: unknown) => {
    const text = JSON.stringify(body);
    if (text === undefined || text.length < MIN_BYTES || res.getHeader('Content-Encoding')) return json(body);
    res.vary('Accept-Encoding');
    if (!res.get('Content-Type')) res.type('json');
    if (!req.acceptsEncodings('gzip')) return res.send(text);
    gzip(text, { level: 5 }, (err, data) => {
      if (res.headersSent || res.destroyed) return;
      if (err) return void res.send(text);
      res.set('Content-Encoding', 'gzip').send(data);
    });
    return res;
  };
  next();
}
