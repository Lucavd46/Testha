/**
 * Attribue un rôle (hors application, par un administrateur ayant accès au serveur) :
 *   npm run set-role -- personne@exemple.fr MODERATOR
 */
import { prisma } from '../lib/prisma';

async function main() {
  const [email, role] = process.argv.slice(2);
  if (!email || (role !== 'MODERATOR' && role !== 'USER')) {
    console.error('Usage : npm run set-role -- <email> <MODERATOR|USER>');
    process.exit(1);
  }
  const u = await prisma.user.update({ where: { email: email.toLowerCase() }, data: { role } });
  console.log(`Rôle ${u.role} attribué.`);
}
main().finally(() => prisma.$disconnect());
