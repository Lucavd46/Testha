import { prisma } from '../../lib/prisma';
import { checkNeeds } from '../places/accessibility';
import { demoFilter } from '../places/service';
import { openReports } from '../places/reports';
import type { FullProfile } from '../profile/service';
import { localDateStr } from '../../lib/tz';
import { loadAnswers, usable, withAnswers } from './answers';
import { reportLabel, type PlanContent } from './engine';

/**
 * Contrôle léger pour l'accueil : le lieu d'une sortie validée a-t-il changé ? (retiré, besoin moins sûr, nouveau signalement)
 * Une requête pour tous les plans, sans recalcul ; le détail complet (trajet, planning) reste dans l'écran du plan.
 */
export async function placeChanged(userId: string, plans: { id: string; content: PlanContent }[], profile: FullProfile, now: Date) {
  const out = new Map<string, string>();
  const checked = plans.filter((p) => p.content.place && !p.content.place.virtualVenue);
  if (!checked.length) return out;
  const places = await prisma.place.findMany({
    where: { id: { in: checked.map((p) => p.content.place!.placeId) }, ...demoFilter() },
    select: { id: true, attributes: true, reports: openReports() },
  });
  const answers = await loadAnswers(userId);
  const rank = { met: 0, unknown: 1, unmet: 2 };
  for (const { id, content } of checked) {
    const shown = content.place!;
    const place = places.find((x) => x.id === shown.placeId);
    if (!place) {
      out.set(id, 'Ce lieu n’est plus disponible dans UNLIMITED.');
      continue;
    }
    // Plan enregistré avant que ces raisons existent, ou accord retiré : rien à comparer.
    if (!content.needReasons) continue;
    const reports = [...new Set(place.reports.map((r) => r.type))];
    const told = content.feasibilityReasons.find((r) => r.startsWith('Signalement')) ?? '';
    const added = reports.filter((r) => !told.includes(reportLabel(r)));
    const before = new Map(shown.needs.map((n) => [n.need, n.result]));
    const day = localDateStr(new Date(content.window?.start ?? content.intent.date), profile.timeZone);
    const needs = withAnswers(checkNeeds(place.attributes, profile.sensitive, now, reports), usable(answers, place.id, day, profile.timeZone), profile.sensitive);
    const worse = needs.filter((n) => before.has(n.need) && rank[n.result] > rank[before.get(n.need)!]);
    if (added.length) out.set(id, `Nouveau signalement, non vérifié : ${added.map(reportLabel).join(', ')}.`);
    else if (worse.length) out.set(id, `À revérifier : ${worse.map((n) => n.label.toLowerCase()).join(', ')}.`);
  }
  return out;
}
