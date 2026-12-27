import { z } from 'zod';
import { accord, plural } from '../../lib/plural';
import type { EventCategory } from '@prisma/client';
import { isLocked } from '../together/safety';
import { prisma } from '../../lib/prisma';
import { addLocalDays, fmtHm, fromLocalDateStr, localDateStr } from '../../lib/tz';
import { daySummary } from '../life/summary';
import { upcomingDeadlines } from '../admin/routes';
import { frDate } from '../admin/deadlines';

/**
 * Freedom Copilot 3.0 : permissions par module, mémoire choisie, résumé de la journée.
 *
 * Principes :
 *  - chaque module n'est lu que si la personne l'a autorisé (Together, Admin et Pass : désactivés par défaut) ;
 *  - la mémoire ne contient que ce que la personne a demandé de retenir, et se modifie ou s'efface à tout moment ;
 *  - toute action proposée est un bouton que la personne touche elle-même : rien n'est modifié automatiquement,
 *    et un soin prescrit n'est jamais déplacé ;
 *  - une action peut être préparée (brouillon), jamais enregistrée : seul le formulaire validé par la personne écrit.
 */
export const MODULES = ['life', 'planner', 'night', 'move', 'together', 'admin', 'pass'] as const;
export type CopilotModule = (typeof MODULES)[number];
export const DEFAULT_PERMISSIONS: Record<CopilotModule, boolean> = { life: true, planner: true, night: true, move: true, together: false, admin: false, pass: false };

export const MODULE_LABELS: Record<CopilotModule, { label: string; reads: string }> = {
  life: { label: 'Freedom Life (planning)', reads: 'Routines, rendez-vous, passages d’aides, temps de préparation' },
  planner: { label: 'Freedom Planner', reads: 'Vos plans de sortie' },
  night: { label: 'Freedom Night (sorties)', reads: 'Événements publics proches de vos centres d’intérêt' },
  move: { label: 'Freedom Move (trajets)', reads: 'Horaires et arrêts de transport' },
  together: { label: 'Freedom Together', reads: 'Vos sorties à plusieurs et ce qui attend une réponse (jamais le contenu des messages)' },
  admin: { label: 'Freedom Admin', reads: 'Vos démarches et leurs échéances (jamais les notes ni les numéros de dossier)' },
  pass: { label: 'Freedom Pass', reads: 'L’existence de votre carte et de ses partages actifs' },
};

export const settingsSchema = z.object({
  permissions: z.object(Object.fromEntries(MODULES.map((m) => [m, z.boolean()])) as Record<CopilotModule, z.ZodBoolean>).partial().optional(),
  memoryOn: z.boolean().optional(),
});
export const memorySchema = z.object({ content: z.string().trim().min(2).max(280), kind: z.enum(['PREFERENCE', 'AVOID', 'FACT']).default('PREFERENCE') });
export const briefingSchema = z.object({ date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional() });

export async function getSettings(userId: string) {
  const row = await prisma.copilotSettings.findUnique({ where: { userId } });
  const stored = (row?.permissions ?? {}) as Partial<Record<CopilotModule, boolean>>;
  const permissions = Object.fromEntries(MODULES.map((m) => [m, typeof stored[m] === 'boolean' ? stored[m] : DEFAULT_PERMISSIONS[m]])) as Record<CopilotModule, boolean>;
  return { permissions, memoryOn: row?.memoryOn ?? true };
}

export async function updateSettings(userId: string, body: z.infer<typeof settingsSchema>) {
  const cur = await getSettings(userId);
  const permissions = { ...cur.permissions, ...(body.permissions ?? {}) };
  const memoryOn = body.memoryOn ?? cur.memoryOn;
  await prisma.copilotSettings.upsert({ where: { userId }, create: { userId, permissions, memoryOn }, update: { permissions, memoryOn } });
  // Couper la mémoire l'efface : rien n'est gardé « au cas où ».
  if (body.memoryOn === false) await prisma.copilotMemory.deleteMany({ where: { userId } });
  return getSettings(userId);
}

export async function listMemories(userId: string) {
  return prisma.copilotMemory.findMany({ where: { userId }, orderBy: { createdAt: 'desc' } });
}

/** Élément de planning préparé par le Copilot : il pré-remplit un formulaire, la personne enregistre elle-même. */
export interface CopilotDraft {
  /** Présent = déplacer cet élément existant ; absent = nouvel élément */
  eventId?: string;
  title: string;
  category?: EventCategory;
  location?: string;
  startAt: Date;
  endAt: Date;
}

export interface CopilotAction {
  label: string;
  /** Écran à ouvrir dans l'application : aucune action n'est exécutée sans toucher le bouton */
  route: string;
  /** Rien n'est écrit par le serveur : l'application ouvre le formulaire pré-rempli */
  draft?: CopilotDraft;
}

const QUARTER = 15 * 60_000;

export interface Suggestion {
  module: CopilotModule;
  kind: 'conflict' | 'deadline' | 'together' | 'free_time' | 'memory' | 'care';
  priority: 1 | 2 | 3;
  text: string;
  /** Scénarios alternatifs, quand il y en a */
  alternatives?: string[];
  actions: CopilotAction[];
}

/**
 * Résumé intelligent de la journée et anticipation : chaque ligne indique de quel module elle vient.
 * Calcul local, déterministe, sans service externe.
 */
export async function briefing(userId: string, date: string | undefined, now = new Date()) {
  const { permissions, memoryOn } = await getSettings(userId);
  const profile = await prisma.profile.findUnique({ where: { userId }, select: { timeZone: true } });
  const tz = profile?.timeZone ?? 'Europe/Paris';
  const day = date ?? localDateStr(now, tz);
  const dayStart = fromLocalDateStr(day, tz);
  const dayEnd = addLocalDays(dayStart, 1, tz);
  const lines: Array<{ module: CopilotModule; text: string }> = [];
  const suggestions: Suggestion[] = [];
  const used: CopilotModule[] = [];

  let freeSlots: Array<{ startAt: Date; endAt: Date }> = [];
  let lifeItems: Array<{ title: string; startAt: Date; endAt: Date; prescribed: boolean }> = [];
  if (permissions.life) {
    used.push('life');
    const d = await daySummary(userId, day, now);
    for (const l of d.lines) lines.push({ module: 'life', text: l });
    lifeItems = d.items.filter((i) => i.kind !== 'prep' && !i.toCover).map((i) => ({ title: i.title, startAt: i.startAt, endAt: i.endAt, prescribed: i.prescribed }));
    freeSlots = d.freeWindows;
    for (const c of d.conflicts) {
      // L'agenda ne propose de créneau que pour un élément déplaçable : ni soin, ni aide humaine, ni élément fixe.
      const r = c.resolution;
      const move: CopilotAction[] = r?.target.type === 'event'
        ? [{ label: `Préparer le déplacement à ${fmtHm(r.startAt, tz)}`, route: `/calendar?date=${day}`, draft: { eventId: r.target.id, title: r.title, startAt: r.startAt, endAt: r.endAt } }]
        : [];
      suggestions.push({
        module: 'life',
        kind: 'conflict',
        priority: 1,
        text: c.message,
        alternatives: ['Décaler l’activité libre à un autre moment libre de la journée', 'Garder les deux et prévenir la personne concernée', 'Demander au Copilot « organise ma journée »'],
        actions: [...move, { label: 'Voir le planning', route: `/calendar?date=${day}` }],
      });
    }
    if (d.counts.care > 0) {
      suggestions.push({ module: 'life', kind: 'care', priority: 3, text: 'Vos soins prescrits restent à leur place : le Copilot ne les déplace ni ne les modifie jamais.', actions: [] });
    }
    if (d.freeWindows.length && permissions.night) {
      const w = d.freeWindows[0];
      suggestions.push({ module: 'night', kind: 'free_time', priority: 3, text: `Moment libre ${fmtHm(w.startAt, tz)}–${fmtHm(w.endAt, tz)} : une idée de sortie ?`, actions: [{ label: 'Voir les sorties', route: '/explore?tab=events' }] });
    }
  }

  if (permissions.together) {
    used.push('together');
    const me = await prisma.togetherProfile.findUnique({ where: { userId }, select: { id: true } });
    // Accès suspendu par la modération : le Copilot ne contourne pas la suspension.
    if (me && !(await isLocked(prisma, userId))) {
      const [group, duo] = await Promise.all([
        prisma.togetherGroupOuting.findMany({
          where: { cancelledAt: null, startAt: { gte: dayStart, lt: dayEnd }, rsvps: { some: { decision: 'GOING', member: { profileId: me.id, joinedAt: { not: null } } } } },
          select: { id: true, title: true, location: true, startAt: true, groupId: true },
          orderBy: { startAt: 'asc' },
        }),
        prisma.togetherOuting.findMany({
          where: { status: 'ACCEPTED', startAt: { gte: dayStart, lt: dayEnd }, connection: { OR: [{ lowId: me.id }, { highId: me.id }], acceptedAt: { not: null } } },
          select: { id: true, title: true, location: true, startAt: true },
          orderBy: { startAt: 'asc' },
        }),
      ]);
      const outings = [...group.map((o) => ({ ...o, route: `/together/groups/${o.groupId}` })), ...duo.map((o) => ({ ...o, route: '/together' }))].sort((a, b) => a.startAt.getTime() - b.startAt.getTime());
      if (outings.length) lines.push({ module: 'together', text: `Sorties à plusieurs : ${outings.map((o) => `« ${o.title} » à ${fmtHm(o.startAt, tz)}`).join(', ')}.` });
      // Anticipation : une sortie qui chevauche un élément du planning (sortie supposée durer 2 h).
      for (const o of outings) {
        const end = new Date(o.startAt.getTime() + 2 * 3_600_000);
        const clash = lifeItems.find((i) => i.startAt < end && i.endAt > o.startAt);
        if (clash) {
          suggestions.push({
            module: 'together',
            kind: 'conflict',
            priority: 1,
            text: `« ${o.title} » (${fmtHm(o.startAt, tz)}) chevauche « ${clash.title} » (${fmtHm(clash.startAt, tz)}).`,
            alternatives: clash.prescribed
              ? ['Le soin prescrit reste en place : proposer un autre horaire au groupe', 'Arriver plus tard à la sortie']
              : ['Proposer un autre horaire au groupe', 'Décaler « ' + clash.title + ' » à un moment libre', 'Arriver plus tard à la sortie'],
            actions: [{ label: 'Ouvrir la sortie', route: o.route }, { label: 'Voir le planning', route: `/calendar?date=${day}` }],
          });
        } else if (permissions.life && o.startAt > now) {
          suggestions.push({
            module: 'together',
            kind: 'together',
            priority: 2,
            text: `« ${o.title} » (${fmtHm(o.startAt, tz)}) n’est pas dans votre planning. Durée supposée : 2 h, à ajuster.`,
            actions: [{ label: 'Préparer l’ajout au planning', route: `/calendar?date=${day}`, draft: { title: o.title, category: 'OUTING', location: o.location ?? undefined, startAt: o.startAt, endAt: end } }],
          });
        }
      }
      const pending = await prisma.togetherConnection.count({ where: { acceptedAt: null, requestedBy: { not: me.id }, OR: [{ lowId: me.id }, { highId: me.id }] } });
      if (pending) suggestions.push({ module: 'together', kind: 'together', priority: 2, text: `${plural(pending, 'invitation')} ${accord(pending, 'attend', 'attendent')} votre réponse.`, actions: [{ label: 'Ouvrir Together', route: '/together' }] });
    }
  }

  if (permissions.admin) {
    used.push('admin');
    const dl = await upcomingDeadlines(userId, 30, now, tz);
    if (dl.length) {
      const overdue = dl.filter((d) => d.overdue);
      lines.push({ module: 'admin', text: `Démarches : ${plural(dl.length, 'échéance')} dans les 30 jours${overdue.length ? `, dont ${plural(overdue.length, 'dépassée')}` : ''}. Prochaine : ${dl[0].case.title} — ${frDate(dl[0].dueOn)}.` });
      // Une demi-heure dans le premier moment libre du jour, pour l'échéance la plus proche. Titre neutre :
      // un planning peut être partagé, la nature de la démarche n'y est pas écrite.
      const free = freeSlots[0];
      const start = free && new Date(Math.ceil(free.startAt.getTime() / QUARTER) * QUARTER);
      const reserve: CopilotAction[] = start && day >= localDateStr(now, tz)
        ? [{ label: `Préparer 30 min à ${fmtHm(start, tz)}`, route: `/calendar?date=${day}`, draft: { title: 'Temps pour une démarche', category: 'PERSONAL', startAt: start, endAt: new Date(start.getTime() + 2 * QUARTER) } }]
        : [];
      for (const [i, d] of dl.slice(0, 3).entries()) {
        suggestions.push({ module: 'admin', kind: 'deadline', priority: d.overdue ? 1 : 2, text: `${d.case.title} : ${d.label} (${d.overdue ? 'dépassée, ' : ''}${frDate(d.dueOn)}).`, actions: [{ label: 'Ouvrir la démarche', route: `/admin/cases/${d.case.id}` }, ...(i === 0 ? reserve : [])] });
      }
    }
  }

  if (permissions.pass) {
    used.push('pass');
    const active = await prisma.shareLink.count({ where: { userId, kind: 'PASS', revokedAt: null, OR: [{ expiresAt: null }, { expiresAt: { gt: now } }] } });
    if (active) lines.push({ module: 'pass', text: `${plural(active, 'partage')} de votre Freedom Pass encore ${accord(active, 'actif')}.` });
  }

  if (memoryOn) {
    const avoid = await prisma.copilotMemory.findMany({ where: { userId, kind: 'AVOID' }, take: 3, orderBy: { createdAt: 'desc' } });
    for (const m of avoid) suggestions.push({ module: 'life', kind: 'memory', priority: 3, text: `Vous m’avez demandé de retenir : « ${m.content} ».`, actions: [{ label: 'Gérer ma mémoire', route: '/assistant/settings' }] });
  }

  suggestions.sort((a, b) => a.priority - b.priority);
  return { date: day, timeZone: tz, modulesUsed: used, permissions, lines, suggestions: suggestions.slice(0, 8), generatedAt: now.toISOString() };
}
