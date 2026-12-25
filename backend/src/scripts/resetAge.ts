/**
 * Corrige une erreur de saisie de l'âge dans Together (hors application, par un administrateur
 * ayant accès au serveur, après vérification auprès de la personne) :
 *   npm run reset-age -- personne@exemple.fr
 * La personne devra déclarer à nouveau son âge et accepter les règles. Son profil reste masqué d'ici là.
 */
import { prisma } from '../lib/prisma';

async function main() {
  const email = process.argv[2];
  if (!email) {
    console.error('Usage : npm run reset-age -- <email>');
    process.exit(1);
  }
  const user = await prisma.user.findUniqueOrThrow({ where: { email: email.toLowerCase() }, select: { id: true } });
  const r = await prisma.togetherEligibility.deleteMany({ where: { userId: user.id } });
  console.log(r.count ? 'Âge à déclarer de nouveau.' : 'Aucun âge déclaré pour ce compte.');
}
main().finally(() => prisma.$disconnect());
