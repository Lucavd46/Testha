/**
 * Invitations personnelles à la bêta (hors application, par une personne ayant accès au serveur) :
 *   npm run invite -- creer [--usages 1] [--jours 14] [--etiquette "groupe 1"]
 *   npm run invite -- lister
 *   npm run invite -- revoquer <identifiant>
 * Le code n'est affiché qu'une fois, à la création : seule son empreinte est gardée.
 * L'étiquette est un repère pour l'équipe : jamais un nom, un e-mail ou un téléphone.
 */
import { parseArgs } from 'node:util';
import { createInvite, inviteState, revokeInvite } from '../modules/auth/invites';
import { prisma } from '../lib/prisma';

const usage = `Usage :
  npm run invite -- creer [--usages 1] [--jours 14] [--etiquette "groupe 1"]
  npm run invite -- lister
  npm run invite -- revoquer <identifiant>`;

const day = (d: Date) => d.toLocaleDateString('fr-FR');

class UsageError extends Error {}

function whole(name: string, raw: string, max: number) {
  const n = Number(raw);
  if (!Number.isInteger(n) || n < 1 || n > max) throw new UsageError(`--${name} : un nombre entier de 1 à ${max}.`);
  return n;
}

async function main() {
  let args;
  try {
    args = parseArgs({ allowPositionals: true, options: { usages: { type: 'string', default: '1' }, jours: { type: 'string', default: '14' }, etiquette: { type: 'string' } } });
  } catch {
    throw new UsageError(usage);
  }
  const { values, positionals: [command, id] } = args;
  if (command === 'creer') {
    const label = values.etiquette?.trim();
    if (label && (label.length > 40 || /@|\d{6,}/.test(label))) throw new UsageError('Étiquette refusée : 40 caractères au plus, sans e-mail ni téléphone.');
    const { code, row } = await createInvite({ label, maxUses: whole('usages', values.usages, 50), days: whole('jours', values.jours, 90) });
    console.log(`Code d'invitation : ${code}`);
    console.log(`Utilisable ${row.maxUses} fois, jusqu'au ${day(row.expiresAt)}. Identifiant pour le révoquer : ${row.id}`);
    console.log('Ce code ne sera plus jamais affiché.');
  } else if (command === 'lister') {
    const rows = await prisma.invitation.findMany({ orderBy: { createdAt: 'desc' } });
    if (!rows.length) console.log('Aucune invitation.');
    for (const i of rows) console.log(`${i.id}  ${inviteState(i).padEnd(9)}  ${i.uses}/${i.maxUses} utilisation(s)  jusqu'au ${day(i.expiresAt)}  ${i.label ?? ''}`.trimEnd());
  } else if (command === 'revoquer' && /^[0-9a-f-]{36}$/i.test(id ?? '')) {
    if (!(await revokeInvite(id!))) throw new UsageError('Aucune invitation à révoquer avec cet identifiant.');
    console.log('Invitation révoquée. Les comptes déjà créés ne changent pas.');
  } else {
    throw new UsageError(usage);
  }
}

main()
  .catch((e) => {
    console.error(e instanceof UsageError ? e.message : `Échec (${(e as Error).name}). Vérifiez l'accès à la base.`);
    process.exitCode = 1;
  })
  .finally(() => prisma.$disconnect());
