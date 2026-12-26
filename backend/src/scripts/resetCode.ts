/**
 * Mot de passe oublié (hors application, par une personne ayant accès au serveur) :
 *   npm run reset-code -- personne@exemple.fr
 *
 * AVANT : vérifier que c'est bien la personne qui demande (appel, personne de confiance déjà connue).
 * Donner le code de vive voix ou par le moyen déjà utilisé pour l'invitation. Il sert une fois, pendant 30 minutes.
 */
import { createResetCode, RESET_ATTEMPTS, RESET_MINUTES } from '../modules/auth/reset';
import { prisma } from '../lib/prisma';

async function main() {
  const email = process.argv[2]?.trim().toLowerCase();
  if (!email?.includes('@')) {
    console.error('Usage : npm run reset-code -- <email>');
    process.exitCode = 1;
    return;
  }
  const user = await prisma.user.findUnique({ where: { email }, select: { id: true } });
  if (!user) {
    console.error('Aucun compte avec cette adresse.');
    process.exitCode = 1;
    return;
  }
  const { code } = await createResetCode(user.id);
  console.log(`Code : ${code}`);
  console.log(`Valable ${RESET_MINUTES} minutes, une seule fois, ${RESET_ATTEMPTS} essais. Il remplace tout code précédent et ne sera plus affiché.`);
  console.log('À saisir dans l’application : Connexion, puis « Mot de passe oublié ».');
}

main()
  .catch((e) => {
    console.error(`Échec (${(e as Error).name}). Vérifiez l'accès à la base.`);
    process.exitCode = 1;
  })
  .finally(() => prisma.$disconnect());
