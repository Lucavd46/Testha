import { execFileSync } from 'node:child_process';
import { cpSync, mkdtempSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { Prisma, PrismaClient } from '@prisma/client';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';

/**
 * F30 : la base d'avant la bêta privée (fin de la vague 7), remplie de lignes synthétiques dans CHAQUE table, reçoit toutes les migrations suivantes.
 * Aucune ligne ne doit disparaître, aucune valeur ne doit changer. Une base neuve est créée puis supprimée ; les autres ne sont pas touchées.
 */
const LAST_BEFORE = '20261226090000_wave7_moderation';
const base = process.env.TEST_DATABASE_URL ?? 'postgresql://postgres:postgres@localhost:5432/unlimited_test';
const name = `migration_${randomUUID().slice(0, 8)}`;
const url = (() => { const u = new URL(base); u.pathname = `/${name}`; return u.toString(); })();
const admin = new PrismaClient({ datasourceUrl: base });
let db: PrismaClient;
let dir: string;

const deploy = (schema: string) => execFileSync('npx', ['prisma', 'migrate', 'deploy', '--schema', schema], { env: { ...process.env, DATABASE_URL: url }, stdio: 'pipe' });
beforeAll(async () => {
  await admin.$executeRawUnsafe(`CREATE DATABASE "${name}"`);
  dir = mkdtempSync(join(tmpdir(), 'f30-'));
  cpSync('prisma', dir, { recursive: true });
  for (const m of readdirSync(join(dir, 'migrations'))) if (/^\d/.test(m) && m > LAST_BEFORE) rmSync(join(dir, 'migrations', m), { recursive: true });
  deploy(join(dir, 'schema.prisma'));
  db = new PrismaClient({ datasourceUrl: url });
}, 60_000);
afterAll(async () => {
  await db?.$disconnect();
  await admin.$executeRawUnsafe(`DROP DATABASE IF EXISTS "${name}" WITH (FORCE)`);
  await admin.$disconnect();
  if (dir) rmSync(dir, { recursive: true, force: true });
});

type Col = { table: string; name: string; type: string; udt: string; nullable: boolean };
const columns = () => db.$queryRaw<Col[]>`SELECT c.table_name AS "table", c.column_name AS "name", c.data_type AS "type", c.udt_name AS "udt", c.is_nullable = 'YES' AS "nullable" FROM information_schema.columns c JOIN information_schema.tables t USING (table_schema, table_name) WHERE c.table_schema = 'public' AND t.table_type = 'BASE TABLE' AND c.table_name <> '_prisma_migrations' ORDER BY 1, c.ordinal_position`;
/** Clés étrangères, colonnes appariées dans l'ordre ; une clé peut porter sur deux colonnes (un membre et son groupe). */
const links = () => db.$queryRaw<{ table: string; target: string; names: string[]; keys: string[] }[]>`SELECT s.relname AS "table", t.relname AS "target",
  (SELECT array_agg(a.attname::text ORDER BY k.i) FROM unnest(c.conkey) WITH ORDINALITY k(n, i) JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.n) AS "names",
  (SELECT array_agg(a.attname::text ORDER BY k.i) FROM unnest(c.confkey) WITH ORDINALITY k(n, i) JOIN pg_attribute a ON a.attrelid = c.confrelid AND a.attnum = k.n) AS "keys"
  FROM pg_constraint c JOIN pg_class s ON s.oid = c.conrelid JOIN pg_class t ON t.oid = c.confrelid WHERE c.contype = 'f' ORDER BY array_length(c.conkey, 1), c.conname`;

/** Règles écrites dans la base (CHECK), que les valeurs génériques ne respectent pas. */
const fix: Record<string, (row: Record<string, unknown>) => void> = {
  TogetherConnection: (r) => { [r.lowId, r.highId] = [r.lowId as string, r.highId as string].sort(); r.requestedBy = r.lowId; },
};

describe('F30 — migrations sur données synthétiques', () => {
  it('de la vague 7 à aujourd’hui : aucune ligne perdue, aucune valeur modifiée', async () => {
    const cols = await columns(), fks = await links();
    const enums = new Map((await db.$queryRaw<{ name: string; value: string }[]>`SELECT DISTINCT ON (t.typname) t.typname AS "name", e.enumlabel AS "value" FROM pg_type t JOIN pg_enum e ON e.enumtypid = t.oid ORDER BY t.typname, e.enumsortorder`).map((e) => [e.name, e.value]));
    const tables = [...new Set(cols.map((c) => c.table))];
    expect(tables.length).toBeGreaterThan(40);

    // Trois lignes par table, les parents d'abord. Les liens facultatifs sont remplis quand leur cible existe déjà.
    const rows = new Map<string, Record<string, unknown>[]>();
    const value = (c: Col, n: number) => {
      if (c.type === 'ARRAY') return [];
      if (c.type === 'USER-DEFINED') return enums.get(c.udt);
      if (c.type === 'boolean') return true;
      if (/int|numeric|double|real/.test(c.type)) return 1 + n;
      if (/timestamp|^date/.test(c.type)) return '2026-12-01T10:00:00Z';
      if (/json/.test(c.type)) return { fictif: 'é « ’ »' };
      if (c.type === 'bytea') return '\\x00';
      return c.name === 'id' ? randomUUID() : `${c.table}.${c.name} fictif é’ ${n}`;
    };
    let left = tables;
    while (left.length) {
      const ready = left.filter((t) => fks.filter((f) => f.table === t && f.target !== t && f.names.every((n) => !cols.find((c) => c.table === t && c.name === n)!.nullable)).every((f) => rows.has(f.target)));
      expect(ready, `tables liées en boucle : ${left.join(', ')}`).not.toEqual([]);
      for (const t of ready) {
        const made: Record<string, unknown>[] = [];
        for (const n of [0, 1, 2]) {
          const row: Record<string, unknown> = {}, used = new Map<string, number>();
          for (const c of cols.filter((x) => x.table === t)) row[c.name] = value(c, n);
          for (const f of fks.filter((x) => x.table === t)) {
            // Deux liens vers la même table visent deux lignes différentes : une personne ne se bloque pas elle-même.
            const nth = f.names.length > 1 ? 0 : (used.get(f.target) ?? 0);
            if (f.names.length === 1) used.set(f.target, nth + 1);
            f.names.forEach((name, i) => { row[name] = rows.get(f.target)?.[(n + nth) % 3][f.keys[i]] ?? null; });
          }
          fix[t]?.(row);
          // Postgres convertit lui-même chaque valeur au type de sa colonne.
          await db.$executeRaw(Prisma.sql`INSERT INTO ${Prisma.raw(`"${t}"`)} SELECT * FROM jsonb_populate_record(NULL::${Prisma.raw(`"${t}"`)}, ${JSON.stringify(row)}::jsonb)`).catch((e) => { throw new Error(`${t} : ${JSON.stringify(e.meta ?? e.message)}`); });
          made.push(row);
        }
        rows.set(t, made);
      }
      left = left.filter((t) => !ready.includes(t));
    }
    const read = async () => {
      const out: Record<string, unknown> = {};
      for (const t of tables) {
        const list = cols.filter((c) => c.table === t).map((c) => `"${c.name}"`).join(', ');
        out[t] = await db.$queryRawUnsafe(`SELECT to_jsonb(x) AS "row" FROM (SELECT ${list} FROM "${t}") x ORDER BY to_jsonb(x)::text`);
      }
      return out;
    };
    /** Lignes d'avant qui manquent ou diffèrent après. Une migration peut en ajouter, jamais en changer. */
    const lost = (before: Record<string, unknown>, after: Record<string, unknown>) => Object.entries(before).flatMap(([t, list]) => {
      const now = new Set((after[t] as unknown[]).map((r) => JSON.stringify(r)));
      return (list as unknown[]).filter((r) => !now.has(JSON.stringify(r))).map((r) => `${t} ${JSON.stringify(r)}`);
    });
    const before = await read();
    expect(Object.entries(before).filter(([, r]) => (r as unknown[]).length !== 3).map(([t]) => t)).toEqual([]);

    deploy('prisma/schema.prisma');
    const after = await read();
    expect(lost(before, after)).toEqual([]);
    // Ce que les migrations déduisent des anciennes données : accords et retraits, tâches prises, date d'observation.
    expect([await db.consentRecord.count({ where: { granted: true } }), await db.consentRecord.count({ where: { granted: false } })]).toEqual([3, 3]);
    expect([await db.togetherOutingTask.count({ where: { wasTaken: true } }), await db.obstacleReport.count({ where: { observedOn: new Date('2026-12-01') } })]).toEqual([3, 3]);

    // Les colonnes ajoutées aux anciennes tables ont une valeur utilisable, et le client d'aujourd'hui relit chaque table.
    for (const m of Prisma.dmmf.datamodel.models.filter((x) => tables.includes(x.dbName ?? x.name))) {
      const model = (db as any)[m.name[0].toLowerCase() + m.name.slice(1)];
      expect(await model.count(), m.name).toBeGreaterThan(0);
      await model.findMany();
    }
    // Rejouer le déploiement ne fait rien.
    deploy('prisma/schema.prisma');
    expect(await read()).toEqual(after);
  }, 90_000);
});
