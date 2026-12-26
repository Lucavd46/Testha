import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { gunzipSync } from 'node:zlib';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { alternativesAt, networkAt, NETWORKS } from '../src/modules/move/networks';
import { buildSnapshot, earliestArrival, searchStops, setTransitSnapshots, transitSnapshot, type RawSnapshot, type Snapshot } from '../src/modules/move/transit';
import { buildPlan } from '../src/modules/planner/engine';
import { getFullProfile } from '../src/modules/profile/service';
import { needsConsent, newUser } from './helpers';

/**
 * Réseau ENTIÈREMENT FICTIF, placé à Lyon : arrêts, lignes et horaires inventés pour le test.
 * Il passe par le vrai script d'import. Les vraies données TCL demandent un compte (docs/TRANSPORTS_LYON.md).
 */
const day = (from: number, to: number, step: number, fn: (t: number) => string[]) => {
  const out: string[] = [];
  for (let t = from; t <= to; t += step) out.push(...fn(t));
  return out;
};
const hms = (min: number) => `${String(Math.floor(min / 60)).padStart(2, '0')}:${String(min % 60).padStart(2, '0')}:00`;
const trips: string[] = [];
const times: string[] = [];
const run = (id: string, route: string, stops: [string, number][], wheelchair: string, service = 'S') => {
  trips.push(`${route},${service},${id},Direction ${stops.at(-1)![0]},${wheelchair}`);
  stops.forEach(([s, t], i) => times.push(`${id},${hms(t)},${hms(t)},${s},${i + 1}`));
  return [];
};
day(6 * 60, 25 * 60, 10, (t) => [...run(`M${t}`, 'RM', [['F1', t], ['F2', t + 4], ['F3', t + 9]], '1'), ...run(`N${t}`, 'RM', [['F3', t], ['F2', t + 5], ['F1', t + 9]], '1')]);
day(6 * 60, 22 * 60, 20, (t) => run(`B${t}`, 'RB', [['F4', t], ['F5', t + 12]], ''));
// Un passage sans horaire publié : ignoré, jamais estimé.
trips.push('RB,S,TROU,Direction F5,');
times.push(`TROU,05:00:00,05:00:00,F4,1`, `TROU,,,F1,2`, `TROU,05:15:00,05:15:00,F5,3`);

const files: Record<string, string[]> = {
  'agency.txt': ['agency_name,agency_url,agency_timezone', 'Réseau fictif de test,https://exemple.invalid,Europe/Paris'],
  'stops.txt': [
    'stop_id,stop_name,stop_lat,stop_lon,location_type,parent_station,wheelchair_boarding',
    'P1,Station fictive,45.7500,4.8300,1,,',
    'F1,Fictif Rivière,45.7500,4.8300,0,P1,1',
    'F2,Fictif Halles,45.7600,4.8450,0,,1',
    'F3,Fictif Parc,45.7700,4.8600,0,,2',
    'F4,Fictif Halles (bus),45.7605,4.8455,0,,',
    'F5,Fictif Hôpital,45.7450,4.8900,0,,',
  ],
  'routes.txt': ['route_id,route_short_name,route_long_name,route_type,route_color', 'RM,Z,Métro fictif,1,112233', 'RB,Z9,Bus fictif,3,'],
  // Ni feed_info, ni calendar, ni transfers : facultatifs dans la norme GTFS.
  'calendar_dates.txt': ['service_id,date,exception_type', ...['20270111', '20270112', '20270113'].map((d) => `S,${d},1`)],
  'trips.txt': ['route_id,service_id,trip_id,trip_headsign,wheelchair_accessible', ...trips],
  'stop_times.txt': ['trip_id,arrival_time,departure_time,stop_id,stop_sequence', ...times],
};

const dir = mkdtempSync(path.join(tmpdir(), 'gtfs-fictif-'));
const script = path.join(__dirname, '..', '..', 'tools', 'transit', 'build_transit.py');
const importGtfs = (name: string, content: Record<string, string[]>) => {
  for (const [f, lines] of Object.entries(content)) writeFileSync(path.join(dir, f), lines.join('\n') + '\n');
  execFileSync('python3', ['-I', '-c', 'import sys,zipfile,os\nz=zipfile.ZipFile(sys.argv[2],"w")\nfor f in sys.argv[3:]: z.write(os.path.join(sys.argv[1],f),f)\nz.close()', dir, path.join(dir, `${name}.zip`), ...Object.keys(content)]);
  return execFileSync('python3', ['-I', script, path.join(dir, `${name}.zip`), '-', path.join(dir, `${name}.json.gz`), 'tcl'], { encoding: 'utf8', stdio: 'pipe' });
};

const tcl = NETWORKS.find((n) => n.id === 'tcl')!;
const opts = { speedKmh: 3, maxWalkMinutes: 10, transferBufferS: 240 };
let raw: RawSnapshot;
let lyon: Snapshot;
let log = '';
let placeId = '';

beforeAll(async () => {
  log = importGtfs('fictif', files);
  raw = JSON.parse(gunzipSync(readFileSync(path.join(dir, 'fictif.json.gz'))).toString('utf8'));
  lyon = buildSnapshot(raw, tcl);
  setTransitSnapshots([transitSnapshot('stan')!, lyon]);
  placeId = (await prisma.place.create({
    data: { name: `Test Lyon ${Date.now()}`, category: 'RESTAURANT', address: '1 rue du Test', city: 'Lyon', latitude: 45.7702, longitude: 4.8602, origin: 'COMMUNITY' },
  })).id;
});
afterAll(async () => {
  setTransitSnapshots();
  rmSync(dir, { recursive: true });
  await prisma.place.delete({ where: { id: placeId } });
});

describe('Import d’un GTFS de type TCL', () => {
  it('accepte l’absence des fichiers facultatifs et déduit la période des jours de circulation', () => {
    expect(raw.source).toMatchObject({ name: 'GTFS TCL (SYTRAL Mobilités)', licence: 'Licence Mobilités', validFrom: '20270111', validTo: '20270113', feedVersion: null });
    expect(raw.stops.map((s) => s.id)).toEqual(['F1', 'F2', 'F3', 'F4', 'F5']);
  });

  it('ignore un passage sans horaire publié et le signale', () => {
    expect(log).toContain('1 passage(s) sans horaire publié');
    const trou = raw.trips.find((t) => t[5][0] === 5 * 3600)!;
    expect(raw.patterns[trou[4]]).toEqual([3, 4]);
  });

  it('refuse un fichier dont des passages seraient perdus sans le dire', () => {
    expect(() => importGtfs('frequences', { ...files, 'frequencies.txt': ['trip_id,start_time,end_time,headway_secs', 'M360,06:00:00,07:00:00,300'] })).toThrow(/frequencies\.txt non pris en charge/);
  });
});

describe('Deux réseaux côte à côte', () => {
  it('chaque point trouve son réseau ; ailleurs, aucun numéro d’une autre ville', () => {
    expect(networkAt({ lat: 48.69, lon: 6.18 })?.id).toBe('stan');
    expect(networkAt({ lat: 45.76, lon: 4.85 })?.id).toBe('tcl');
    expect(alternativesAt({ lat: 45.76, lon: 4.85 }).map((a) => a.id)).toEqual(['optibus', 'tcl_info']);
    expect(alternativesAt({ lat: 48.85, lon: 2.35 })).toEqual([]);
  });

  it('identifiants TCL préfixés, arrêts de Nancy inchangés', () => {
    expect(lyon.stops.every((s) => s.id.startsWith('tcl:') && s.network === 'TCL')).toBe(true);
    expect(transitSnapshot('stan')!.stops.every((s) => !s.id.includes('tcl:') && s.network === 'STAN')).toBe(true);
  });

  it('métro puis bus, correspondance à pied, accessibilité seulement déclarée', () => {
    const at = (name: string) => { const s = searchStops(lyon, name)[0]; return { lat: s.lat, lon: s.lon, label: s.name }; };
    const j = earliestArrival(lyon, at('Fictif Rivière'), at('Fictif Hôpital'), new Date('2027-01-11T14:00:00+01:00'), opts)!;
    const rides = j.legs.filter((l) => l.kind === 'ride');
    expect(rides.map((r: any) => [r.mode, r.line])).toEqual([['metro', 'Z'], ['bus', 'Z9']]);
    expect(j.legs.some((l) => l.kind === 'transfer')).toBe(true);
    expect((rides[0] as any).from).toMatchObject({ accessibility: 'declared_accessible_gtfs', accessibilitySource: 'GTFS TCL' });
    expect(j.accessibility).toBe('partially_declared');
    expect(j.accessibilityNotes.join(' ')).toMatch(/non renseignée pour : .*Hôpital/);
  });

  it('un arrêt déclaré non accessible est annoncé comme tel', () => {
    const j = earliestArrival(lyon, { lat: 45.75, lon: 4.83, label: 'A' }, { lat: 45.77, lon: 4.86, label: 'B' }, new Date('2027-01-11T14:00:00+01:00'), opts)!;
    expect(j.accessibility).not.toBe('confirmed');
    expect(j.accessibilityNotes[0]).toContain('Arrêt déclaré non accessible : Fictif Parc');
  });

  it('après minuit : les courses de la veille au soir sont trouvées', () => {
    const j = earliestArrival(lyon, { lat: 45.75, lon: 4.83, label: 'A' }, { lat: 45.77, lon: 4.86, label: 'B' }, new Date('2027-01-12T00:25:00+01:00'), opts)!;
    expect(j.legs.find((l) => l.kind === 'ride')).toMatchObject({ departure: '2027-01-11T23:30:00.000Z' });
  });

  it('API : arrêts des deux réseaux, trajet et numéros de Lyon, source propre à la personne', async () => {
    const u = await newUser();
    const stops = (await u.get('/api/v1/move/stops?q=par')).body.items;
    expect(new Set(stops.map((s: any) => s.network))).toEqual(new Set(['STAN', 'TCL']));
    expect((await u.patch('/api/v1/me/profile', { ...needsConsent, sensitive: { homeStopId: 'tcl:F1' } })).status).toBe(200);
    const src = (await u.get('/api/v1/move/source')).body;
    expect(src.transit.network).toBe('TCL');
    expect(src.networks.map((n: any) => n.network)).toEqual(['STAN', 'TCL']);
    const r = await u.post('/api/v1/move/journeys', { from: { home: true }, to: { placeId }, departAt: '2027-01-11T14:00:00+01:00' });
    expect(r.status).toBe(200);
    expect(r.body.source).toMatchObject({ network: 'TCL', licence: 'Licence Mobilités' });
    expect(r.body.journey.legs.some((l: any) => l.kind === 'ride')).toBe(true);
    expect(r.body.alternatives.map((a: any) => a.id)).toEqual(['optibus', 'tcl_info']);
  });

  it('de Nancy à Lyon : aucun trajet inventé', async () => {
    const u = await newUser();
    const nancy = searchStops(transitSnapshot('stan')!, 'Gare')[0];
    const r = await u.post('/api/v1/move/journeys', { from: { stopId: nancy.id }, to: { placeId }, departAt: '2027-01-11T14:00:00+01:00' });
    expect(r.status).toBe(200);
    expect(r.body.journey).toBeNull();
  });

  it('un plan à Lyon cite le bon réseau et les bons numéros', async () => {
    const u = await newUser();
    await u.patch('/api/v1/me/profile', { ...needsConsent, city: 'Lyon', transportPrefs: ['public_transport'], mobilityModes: ['manual_wheelchair'], sensitive: { homeStopId: 'tcl:F1' } });
    const c = await buildPlan(u.userId, 'restaurant lundi 19h', await getFullProfile(u.userId), { forcePlaceId: placeId, now: new Date('2027-01-08T10:00:00+01:00') });
    expect(c.travel?.method).toBe('calculated');
    expect(c.disclaimers[0]).toContain('réseau TCL');
    expect(c.travel!.alternatives.map((a) => a.id)).toEqual(['optibus', 'tcl_info']);
    expect(JSON.stringify(c)).not.toMatch(/\bSTAN\b|Handistan/);
  });

  it('sans horaires TCL sur le serveur : durée forfaitaire, mais numéros de Lyon', async () => {
    setTransitSnapshots([transitSnapshot('stan')!]);
    try {
      const u = await newUser();
      await u.patch('/api/v1/me/profile', { ...needsConsent, city: 'Lyon', transportPrefs: ['public_transport'], mobilityModes: ['manual_wheelchair'] });
      const c = await buildPlan(u.userId, 'restaurant lundi 19h', await getFullProfile(u.userId), { forcePlaceId: placeId, now: new Date('2027-01-08T10:00:00+01:00') });
      expect(c.travel?.method).toBe('fixed_estimate');
      expect(c.travel!.alternatives.map((a) => a.id)).toEqual(['optibus', 'tcl_info']);
    } finally {
      setTransitSnapshots([transitSnapshot('stan')!, lyon]);
    }
  });
});
