/**
 * DONNÉES DE DÉMONSTRATION — entièrement fictives.
 * Tous les lieux et événements sont marqués isDemo = true et affichés comme tels dans l'app.
 * Les informations d'accessibilité ci-dessous ne décrivent AUCUN lieu réel.
 */
import 'dotenv/config';
import { PrismaClient, type AccessKey, type InfoStatus, type PlaceCategory } from '@prisma/client';
import bcrypt from 'bcryptjs';
import crypto from 'node:crypto';
import { NEEDS_CONSENT_VERSION } from '../src/modules/profile/consentText';

const prisma = new PrismaClient();

type A = [AccessKey, string | null, InfoStatus];
interface DemoPlace {
  name: string;
  category: PlaceCategory;
  city: string;
  address: string;
  lat: number;
  lng: number;
  description: string;
  phone?: string;
  attrs: A[];
  events?: Array<{ title: string; dayOffset: number | 'nextSaturday' | 'nextFriday'; time: string; durationMin: number; pmrInfo?: string }>;
}

const V: InfoStatus = 'VERIFIED';
const D: InfoStatus = 'DECLARED';
const U: InfoStatus = 'UNKNOWN';

const PLACES: DemoPlace[] = [
  {
    name: 'La Station Lumière', category: 'CONCERT_VENUE', city: 'Paris', address: '12 rue Fictive, 75011 Paris', lat: 48.8625, lng: 2.3795,
    description: 'Salle de concert de 900 places (fictive). Plateforme PMR surélevée face à la scène.', phone: '01 00 00 00 01',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', V], ['STEPS_COUNT', '0', V], ['DOOR_WIDTH_CM', '120', V], ['ELEVATOR', 'yes', V], ['ACCESSIBLE_TOILET', 'yes', V], ['INTERIOR_CIRCULATION', 'yes', V], ['PMR_PARKING', 'yes', D], ['COMPANION_POLICY', 'Accompagnant·e gratuit·e sur présentation de la CMI (démo)', V], ['PMR_SEATING', 'yes', V]],
    events: [
      { title: 'Nova Pulse — live électro (démo)', dayOffset: 'nextSaturday', time: '20:30', durationMin: 180, pmrInfo: 'Places PMR sur plateforme, réservation par e-mail (démo)' },
      { title: 'Les Ondes Douces — pop acoustique (démo)', dayOffset: 'nextFriday', time: '20:00', durationMin: 150 },
    ],
  },
  {
    name: 'Le Hangar Sonore', category: 'CONCERT_VENUE', city: 'Paris', address: '48 quai Imaginaire, 75019 Paris', lat: 48.8897, lng: 2.3934,
    description: 'Ancien entrepôt reconverti (fictif). Fosse debout, mezzanine.',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', D], ['DOOR_WIDTH_CM', '90', D], ['ELEVATOR', 'no', D], ['ACCESSIBLE_TOILET', 'yes', D], ['PMR_SEATING', 'partial', D], ['COMPANION_POLICY', null, U]],
    events: [{ title: 'Rap Sans Frontières (démo)', dayOffset: 'nextSaturday', time: '21:00', durationMin: 210 }],
  },
  {
    name: 'Le Caveau des Étoiles', category: 'CONCERT_VENUE', city: 'Paris', address: '3 rue des Songes, 75005 Paris', lat: 48.8497, lng: 2.3469,
    description: 'Club de jazz en sous-sol (fictif).',
    attrs: [['ENTRANCE_STEP_FREE', 'no', V], ['STEPS_COUNT', '18', V], ['ELEVATOR', 'no', V], ['ACCESSIBLE_TOILET', 'no', V]],
    events: [{ title: 'Jam session jazz (démo)', dayOffset: 'nextSaturday', time: '21:30', durationMin: 150 }],
  },
  {
    name: 'Chez Margot', category: 'RESTAURANT', city: 'Paris', address: '27 avenue Exemple, 75010 Paris', lat: 48.8722, lng: 2.3601,
    description: 'Bistrot de quartier (fictif). Tables hautes et basses, menu en gros caractères.', phone: '01 00 00 00 02',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', V], ['DOOR_WIDTH_CM', '95', V], ['ACCESSIBLE_TOILET', 'yes', V], ['INTERIOR_CIRCULATION', 'yes', V], ['PMR_PARKING', 'no', D]],
  },
  {
    name: 'Le Comptoir Vert', category: 'RESTAURANT', city: 'Paris', address: '9 rue Modèle, 75003 Paris', lat: 48.8630, lng: 2.3615,
    description: 'Cuisine végétale (fictif).',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', D], ['DOOR_WIDTH_CM', '82', D], ['ACCESSIBLE_TOILET', null, U]],
  },
  {
    name: 'Trattoria Fantasia', category: 'RESTAURANT', city: 'Paris', address: '61 boulevard Fictif, 75014 Paris', lat: 48.8338, lng: 2.3266,
    description: 'Pizzeria familiale (fictive). Une marche à l’entrée, rampe amovible sur demande (déclaré).',
    attrs: [['ENTRANCE_STEP_FREE', 'partial', D], ['STEPS_COUNT', '1', D], ['ACCESSIBLE_TOILET', 'no', D]],
  },
  {
    name: 'Le Bar à Ondes', category: 'BAR', city: 'Paris', address: '15 rue Échantillon, 75011 Paris', lat: 48.8580, lng: 2.3800,
    description: 'Bar à cocktails (fictif), musique live le jeudi.',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', V], ['DOOR_WIDTH_CM', '100', V], ['ACCESSIBLE_TOILET', 'yes', D], ['INTERIOR_CIRCULATION', 'partial', D]],
  },
  {
    name: 'Le Repaire', category: 'BAR', city: 'Paris', address: '2 impasse Témoin, 75020 Paris', lat: 48.8650, lng: 2.3990,
    description: 'Bar de quartier (fictif). Aucune information d’accessibilité pour l’instant.',
    attrs: [],
  },
  {
    name: 'Nuit Blanche Club', category: 'NIGHTCLUB', city: 'Paris', address: '88 rue Nocturne, 75002 Paris', lat: 48.8690, lng: 2.3470,
    description: 'Club électro (fictif). Ascenseur vers la piste principale.',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', D], ['ELEVATOR', 'yes', D], ['ACCESSIBLE_TOILET', 'yes', D], ['COMPANION_POLICY', 'Entrée offerte à l’accompagnant·e (déclaré, démo)', D]],
  },
  {
    name: 'Cinéma Les Lucioles', category: 'CINEMA', city: 'Paris', address: '40 rue Projection, 75013 Paris', lat: 48.8322, lng: 2.3560,
    description: 'Multiplexe (fictif). Boucle magnétique et audiodescription sur certaines séances.',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', V], ['ELEVATOR', 'yes', V], ['ACCESSIBLE_TOILET', 'yes', V], ['PMR_SEATING', 'yes', V], ['INTERIOR_CIRCULATION', 'yes', V], ['PMR_PARKING', 'yes', V]],
  },
  {
    name: 'Musée des Possibles', category: 'MUSEUM', city: 'Paris', address: '1 place Hypothèse, 75004 Paris', lat: 48.8560, lng: 2.3530,
    description: 'Musée d’art contemporain (fictif). Prêt de fauteuils et sièges-cannes.',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', V], ['ELEVATOR', 'yes', V], ['ACCESSIBLE_TOILET', 'yes', V], ['COMPANION_POLICY', 'Gratuit pour l’accompagnant·e (démo)', V]],
  },
  {
    name: 'Toilettes publiques Square Démo', category: 'TOILET', city: 'Paris', address: 'Square Démo, 75011 Paris', lat: 48.8600, lng: 2.3750,
    description: 'Sanitaire public (fictif).',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', V], ['ACCESSIBLE_TOILET', 'yes', V], ['DOOR_WIDTH_CM', '90', V]],
  },
  {
    name: 'Hôtel Horizon', category: 'HOTEL', city: 'Paris', address: '5 rue Voyage, 75012 Paris', lat: 48.8449, lng: 2.3740,
    description: 'Hôtel 3 étoiles (fictif). 4 chambres adaptées avec douche à l’italienne (déclaré).',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', D], ['ELEVATOR', 'yes', D], ['ACCESSIBLE_TOILET', 'yes', D], ['DOOR_WIDTH_CM', '90', D]],
  },
  {
    name: 'Arena Sport Inclusif', category: 'SPORT', city: 'Paris', address: '100 avenue Match, 75015 Paris', lat: 48.8400, lng: 2.2900,
    description: 'Complexe sportif (fictif) : basket fauteuil, escalade adaptée.',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', V], ['ACCESSIBLE_TOILET', 'yes', V], ['PMR_PARKING', 'yes', V], ['ELEVATOR', 'yes', V]],
  },
  // Lyon
  {
    name: 'Le Transbordeur Imaginaire', category: 'CONCERT_VENUE', city: 'Lyon', address: '3 boulevard Démo, 69006 Lyon', lat: 45.7840, lng: 4.8600,
    description: 'Salle de musiques actuelles (fictive).',
    attrs: [['ENTRANCE_STEP_FREE', 'yes', V], ['ACCESSIBLE_TOILET', 'yes', V], ['PMR_SEATING', 'yes', D], ['COMPANION_POLICY', null, U]],
    events: [{ title: 'Indie Night Lyon (démo)', dayOffset: 'nextSaturday', time: '20:00', durationMin: 180 }],
  },
  {
    name: 'Bouchon des Canuts', category: 'RESTAURANT', city: 'Lyon', address: '22 rue Exemple, 69004 Lyon', lat: 45.7740, lng: 4.8290,
    description: 'Bouchon lyonnais (fictif).',
    attrs: [['ENTRANCE_STEP_FREE', 'no', D], ['STEPS_COUNT', '3', D]],
  },
  {
    name: 'Péniche Le Rhône Libre', category: 'BAR', city: 'Lyon', address: 'Quai Fictif, 69007 Lyon', lat: 45.7550, lng: 4.8420,
    description: 'Bar sur péniche (fictif). Passerelle à pente, accès à confirmer.',
    attrs: [['ENTRANCE_STEP_FREE', 'partial', D], ['ACCESSIBLE_TOILET', null, U]],
  },
];

function dateFor(offset: number | 'nextSaturday' | 'nextFriday', time: string) {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  if (typeof offset === 'number') d.setDate(d.getDate() + offset);
  else {
    const target = offset === 'nextSaturday' ? 6 : 5;
    // Jamais le jour même : « samedi » dit un samedi est compris comme le suivant après l'heure passée,
    // et les tests ciblent toujours le prochain jour à venir (« samedi prochain »).
    let delta = (target - d.getDay() + 7) % 7;
    if (delta === 0) delta = 7;
    d.setDate(d.getDate() + delta);
  }
  const [h, m] = time.split(':').map(Number);
  d.setHours(h, m, 0, 0);
  return d;
}

function encrypt(value: unknown) {
  const key = Buffer.from(process.env.FIELD_ENCRYPTION_KEY!, 'hex');
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
  const data = Buffer.concat([cipher.update(JSON.stringify(value), 'utf8'), cipher.final()]);
  return ['v1', iv.toString('base64url'), cipher.getAuthTag().toString('base64url'), data.toString('base64url')].join('.');
}

export const DEMO_EMAIL = 'demo@unlimited.app';
export const DEMO_PASSWORD = 'DemoUnlimited2026';

async function main() {
  await prisma.place.deleteMany({ where: { isDemo: true } });
  await prisma.user.deleteMany({ where: { email: DEMO_EMAIL } });

  const verifiedAt = new Date();
  verifiedAt.setMonth(verifiedAt.getMonth() - 2);

  for (const p of PLACES) {
    await prisma.place.create({
      data: {
        name: p.name,
        category: p.category,
        city: p.city,
        address: p.address,
        latitude: p.lat,
        longitude: p.lng,
        description: p.description,
        phone: p.phone,
        isDemo: true,
        source: 'Données de démonstration UNLIMITED (fictives)',
        attributes: {
          create: p.attrs.map(([key, value, status]) => ({
            key,
            value,
            status,
            source: status === 'VERIFIED' ? 'Visite de vérification (démo)' : status === 'DECLARED' ? 'Déclaré par l’établissement (démo)' : null,
            verifiedAt: status === 'VERIFIED' ? verifiedAt : null,
          })),
        },
        venueEvents: {
          create: (p.events ?? []).map((e) => {
            const startsAt = dateFor(e.dayOffset, e.time);
            return {
              title: e.title,
              startsAt,
              endsAt: new Date(startsAt.getTime() + e.durationMin * 60_000),
              organizerContact: 'billetterie@exemple.invalid (démo)',
              pmrInfo: e.pmrInfo,
              isDemo: true,
            };
          }),
        },
      },
    });
  }

  // Compte de démonstration avec un profil fonctionnel d'exemple.
  const user = await prisma.user.create({
    data: {
      email: DEMO_EMAIL,
      passwordHash: await bcrypt.hash(DEMO_PASSWORD, 12),
      displayName: 'Alex (démo)',
      privacyAcceptedAt: new Date(),
      profile: {
        create: {
          city: 'Paris',
          mobilityModes: ['electric_wheelchair'],
          transportPrefs: ['adapted_transport', 'taxi'],
          interests: ['concerts', 'restaurants', 'cinema'],
          interactionPrefs: { reduceMotion: false, largeText: false, highContrast: false, voiceFirst: false, theme: 'system' },
          onboardingCompleted: true,
          needsConsentVersion: NEEDS_CONSENT_VERSION,
          needsConsentAt: new Date(),
          sensitiveEnc: encrypt({
            accessNeeds: ['step_free_entrance', 'accessible_toilet', 'wide_door', 'pmr_seating'],
            minDoorWidthCm: 85,
            needsCompanion: true,
            companionNotes: null,
            routines: [{ label: 'Aide humaine du soir', startTime: '22:30', endTime: '23:15', days: [0, 1, 2, 3, 4, 5, 6], fixed: true }],
            prepTimeMinutes: 45,
          }),
        },
      },
    },
  });
  const today = new Date();
  today.setHours(0, 0, 0, 0);
  const at = (dayOffset: number, h: number, m = 0) => {
    const d = new Date(today);
    d.setDate(d.getDate() + dayOffset);
    d.setHours(h, m, 0, 0);
    return d;
  };
  await prisma.calendarEvent.createMany({
    data: [
      { userId: user.id, title: 'Cours de design (démo)', category: 'STUDY', startAt: at(0, 9), endAt: at(0, 12) },
      { userId: user.id, title: 'Séance de kiné (démo)', category: 'CARE', startAt: at(1, 17), endAt: at(1, 18), isFixed: true },
      { userId: user.id, title: 'Appel avec Sam (démo)', category: 'PERSONAL', startAt: at(1, 17, 30), endAt: at(1, 18, 15) },
      { userId: user.id, title: 'Rendez-vous banque (démo)', category: 'APPOINTMENT', startAt: at(2, 14), endAt: at(2, 15) },
    ],
  });

  console.log(`Démo prête : ${PLACES.length} lieux fictifs, compte ${DEMO_EMAIL}`);
}

main()
  .catch((e) => {
    console.error(e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
