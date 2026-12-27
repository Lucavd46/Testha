import type { Feed } from './feed';

/** Jeu ENTIÈREMENT FICTIF, au format GTFS-Pathways, pour un lieu de démonstration (prisma/seed.ts). */
const everyDay = [1, 2, 3, 4, 5, 6, 7];
export const DEMO_FEED: Omit<Feed, 'collectedOn'> = {
  isDemo: true,
  placeName: 'Le Transbordeur Imaginaire',
  stop: { node: 'quai', label: 'Arrêt fictif Démo Parc' },
  inside: 'salle',
  names: { quai: 'l’arrêt', parvis: 'le parvis', hall: 'le hall', nord: 'l’entrée Nord', sud: 'l’entrée Sud', salle: 'la salle' },
  doors: [
    { node: 'nord', label: 'Entrée Nord', use: 'both', hours: [{ days: everyDay, from: '18:00', to: '02:00' }], steps: 5, sillCm: null, widthCm: 140, slopePct: null, worksUntil: null, meeting: null },
    { node: 'sud', label: 'Entrée Sud', use: 'both', hours: [{ days: everyDay, from: '18:00', to: '22:00' }], steps: 0, sillCm: 1, widthCm: 95, slopePct: 4, worksUntil: null, meeting: 'Accueil fictif, à droite de la porte' },
  ],
  pathways: [
    { from_stop_id: 'quai', to_stop_id: 'parvis', pathway_mode: 1, is_bidirectional: 1, traversal_time: 180, stair_count: 0, signposted_as: 'Salle' },
    { from_stop_id: 'parvis', to_stop_id: 'nord', pathway_mode: 1, is_bidirectional: 1, traversal_time: 60, stair_count: 0 },
    { from_stop_id: 'parvis', to_stop_id: 'sud', pathway_mode: 1, is_bidirectional: 1, traversal_time: 120, stair_count: 0 },
    { from_stop_id: 'nord', to_stop_id: 'hall', pathway_mode: 1, is_bidirectional: 1, traversal_time: 60 },
    { from_stop_id: 'sud', to_stop_id: 'hall', pathway_mode: 5, is_bidirectional: 1, traversal_time: 90 },
    { from_stop_id: 'hall', to_stop_id: 'salle', pathway_mode: 1, is_bidirectional: 1, traversal_time: 60, stair_count: 0 },
  ],
};
