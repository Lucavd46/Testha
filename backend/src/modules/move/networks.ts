/**
 * Réseaux de transport connus. Ajouter un réseau : une entrée ici et son instantané dans data/pilot
 * (tools/transit/build_transit.py). Sans instantané, seuls les numéros utiles sont proposés.
 */
export interface Alternative {
  id: string;
  name: string;
  phone: string;
  url: string;
  details: string;
  source: string;
  sourceUrl: string | null;
}

export interface Network {
  id: string;
  short: string;
  /** Ville principale : sert à dire « horaires non disponibles » à qui y habite. */
  city: string;
  file: string;
  /** Évite toute collision d'identifiants d'arrêts entre réseaux. Vide pour STAN : profils déjà enregistrés. */
  idPrefix: string;
  /** Zone desservie, approchée par un cercle. */
  center: { lat: number; lon: number };
  radiusKm: number;
  alternatives: Alternative[];
}

/** Numéros vérifiés sur la source citée : STAN le 2026-12-19, TCL et Optibus le 2026-12-25. */
export const NETWORKS: Network[] = [
  {
    id: 'stan',
    short: 'STAN',
    city: 'Nancy',
    file: 'stan-transit.json.gz',
    idPrefix: '',
    center: { lat: 48.6921, lon: 6.1844 },
    radiusKm: 25,
    alternatives: [
      {
        id: 'handistan',
        name: 'Handistan — transport adapté du réseau STAN',
        phone: '03 83 51 05 43',
        url: 'https://www.reseau-stan.com/se-deplacer/accessibilite/un-reseau-amenage',
        details: "Service de transport adapté sur toute la Métropole du Grand Nancy, au tarif des transports en commun. Accès sur constitution d'un dossier ; horaires et délais de réservation à demander au service.",
        source: 'Guide « Se déplacer à Nancy et dans le Grand Nancy 2025-2026 », Destination Nancy',
        sourceUrl: 'https://www.nancy-tourisme.fr/app/uploads/nancy/2025/07/Se-deplacer-a-Nancy-et-dans-le-Grand-Nancy-2025-2026.pdf',
      },
      {
        id: 'stan_info',
        name: 'Information voyageurs STAN',
        phone: '03 83 30 08 08',
        url: 'https://www.reseau-stan.com/',
        details: 'Pour vérifier le jour même les perturbations, travaux et l’état des équipements.',
        source: 'Données GTFS STAN (agency.txt)',
        sourceUrl: null,
      },
    ],
  },
  {
    id: 'tcl',
    short: 'TCL',
    city: 'Lyon',
    file: 'tcl-transit.json.gz',
    idPrefix: 'tcl:',
    center: { lat: 45.7578, lon: 4.8351 },
    radiusKm: 45,
    alternatives: [
      {
        id: 'optibus',
        name: 'Optibus — transport adapté de l’agglomération lyonnaise',
        phone: '04 37 25 24 24',
        url: 'https://www.optibus.fr/fr/',
        details: 'Sur inscription, pour un handicap moteur (permanent ou temporaire) nécessitant un fauteuil roulant ou pour un handicap visuel. Délais de réservation à demander au service.',
        source: 'Site Optibus, SYTRAL Mobilités',
        sourceUrl: 'https://www.optibus.fr/fr/',
      },
      {
        id: 'tcl_info',
        name: 'Allô TCL — information voyageurs',
        phone: '04 26 10 12 12',
        url: 'https://www.tcl.fr/',
        details: 'Tous les jours, de 6 h à 22 h, au prix d’un appel local. Pour vérifier le jour même les perturbations.',
        source: 'Site TCL, page « Nous contacter »',
        sourceUrl: 'https://www.tcl.fr/en/help/contact-us-0/2-contact-us-phone',
      },
    ],
  },
];

const RAD = Math.PI / 180;
/** Distance approchée, suffisante à l'échelle d'une agglomération. */
const km = (a: { lat: number; lon: number }, b: { lat: number; lon: number }) =>
  Math.hypot((a.lat - b.lat) * 111.2, (a.lon - b.lon) * 111.2 * Math.cos(((a.lat + b.lat) / 2) * RAD));

export const networkAt = (p: { lat: number; lon: number }) => NETWORKS.find((n) => km(p, n.center) <= n.radiusKm) ?? null;
/** Hors des zones connues : aucun numéro, plutôt qu'un numéro d'une autre ville. */
export const alternativesAt = (p: { lat: number; lon: number }): Alternative[] => networkAt(p)?.alternatives ?? [];
