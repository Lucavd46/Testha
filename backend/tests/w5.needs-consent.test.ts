import { describe, expect, it } from 'vitest';
import { grantNeeds, needsConsent, newUser } from './helpers';
import { prisma } from '../src/lib/prisma';
import { NEEDS_CONSENT_VERSION } from '../src/modules/profile/consentText';

const profile = '/api/v1/me/profile';
const consent = '/api/v1/me/consents/needs';

describe('Accord explicite pour les besoins d’accessibilité', () => {
  it('aucun besoin enregistré sans accord ; le reste de l’application n’en dépend pas', async () => {
    const u = await newUser();
    expect((await u.get(profile)).body.needsConsent).toEqual({ granted: false, version: null, acceptedAt: null, withdrawnAt: null });
    for (const body of [
      { mobilityModes: ['electric_wheelchair'] }, { transportPrefs: ['adapted_transport'] }, { sensitive: { accessNeeds: ['elevator'] } }, { sensitive: { minDoorWidthCm: 80 } },
      { sensitive: { needsCompanion: true } }, { sensitive: { companionNotes: 'Sam' } }, { sensitive: { routines: [{ label: 'Aide', startTime: '08:00', endTime: '09:00', days: [1] }] } },
      // Vague 8 : ces quatre réglages sont couverts par l'accord.
      { sensitive: { maxWalkMinutes: 5 } }, { sensitive: { prepTimeMinutes: 20 } }, { sensitive: { homeStopId: 'tcl:F1' } }, { sensitive: { returnBy: '22:00' } },
    ]) {
      const r = await u.patch(profile, body);
      expect([r.status, r.body.error?.code]).toEqual([403, 'needs_consent_required']);
    }
    expect((await u.put('/api/v1/pass', { access: { needs: ['elevator'] } })).body.error.code).toBe('needs_consent_required');
    // Refuser ne bloque rien d'autre, et l'accueil se termine avec des listes vides.
    const r = await u.patch(profile, { city: 'Nancy', interests: ['concerts'], mobilityModes: [], transportPrefs: [], sensitive: { accessNeeds: [], needsCompanion: false, routines: [], prepTimeMinutes: null, maxWalkMinutes: 10 }, onboardingCompleted: true });
    expect(r.status).toBe(200);
    expect((await u.get('/api/v1/home')).status).toBe(200);
  });

  it('texte versionné ; une ancienne version est refusée ; la date du premier accord est conservée', async () => {
    const u = await newUser();
    const text = (await u.get(consent)).body;
    expect(text).toMatchObject({ version: NEEDS_CONSENT_VERSION });
    expect(text.points.join(' ')).toContain('retirer');
    expect((await u.patch(profile, { needsConsent: '2020-01-01', sensitive: { accessNeeds: ['elevator'] } })).status).toBe(400);
    const first = await u.patch(profile, { ...needsConsent, sensitive: { accessNeeds: ['elevator'] } });
    expect(first.body.needsConsent).toMatchObject({ granted: true, version: NEEDS_CONSENT_VERSION, withdrawnAt: null });
    expect((await u.patch(profile, { ...needsConsent, sensitive: { needsCompanion: true } })).body.needsConsent.acceptedAt).toBe(first.body.needsConsent.acceptedAt);
    expect((await u.get('/api/v1/me/export')).body.profile.needsConsent.granted).toBe(true);
    // Texte modifié depuis : l'accord ne vaut plus pour de nouveaux enregistrements.
    await prisma.profile.update({ where: { userId: u.userId }, data: { needsConsentVersion: '2020-01-01' } });
    expect((await u.get(profile)).body.needsConsent.granted).toBe(false);
    expect((await u.patch(profile, { sensitive: { accessNeeds: ['elevator'] } })).status).toBe(403);
  });

  it('retrait : besoins, déplacements et Freedom Pass effacés, réglages sans rapport conservés, autre compte intact', async () => {
    const [u, other] = [await newUser(), await newUser()];
    await grantNeeds(other);
    await other.patch(profile, { sensitive: { accessNeeds: ['elevator'] } });
    await grantNeeds(u);
    await u.patch(profile, { city: 'Nancy', mobilityModes: ['walking_aid'], transportPrefs: ['taxi'], sensitive: { accessNeeds: ['elevator'], needsCompanion: true, companionNotes: 'Sam', prepTimeMinutes: 40, maxWalkMinutes: 5, returnBy: '22:00', transferBufferMinutes: 8 } });
    await u.put('/api/v1/pass', { access: { needs: ['elevator'] } });
    const share = await u.post('/api/v1/pass/shares', { sections: ['access'], expiresInMinutes: 60 });
    expect(share.status).toBe(201);
    const r = await u.del(consent);
    expect(r.status).toBe(200);
    expect(r.body).toMatchObject({ city: 'Nancy', mobilityModes: [], transportPrefs: [], sensitive: { accessNeeds: [], needsCompanion: false, companionNotes: null, prepTimeMinutes: null, maxWalkMinutes: 10, homeStopId: null, returnBy: null, transferBufferMinutes: 8 }, needsConsent: { granted: false, acceptedAt: null } });
    expect(r.body.needsConsent.withdrawnAt).not.toBeNull();
    expect((await u.get('/api/v1/pass')).body.content.access.needs).toEqual([]);
    expect(await prisma.shareLink.count({ where: { userId: u.userId, revokedAt: null } })).toBe(0);
    expect((await u.put('/api/v1/pass', { access: { needs: ['elevator'] } })).status).toBe(403);
    expect((await other.get(profile)).body.sensitive.accessNeeds).toEqual(['elevator']);
    // Un nouvel accord repart d'une date neuve.
    expect((await grantNeeds(u)).body.needsConsent).toMatchObject({ granted: true, withdrawnAt: null });
  });

  it('soins, aides et démarches : refusés sans accord, le reste du planning reste libre', async () => {
    const u = await newUser();
    const slot = { startAt: '2027-01-04T09:00:00.000Z', endAt: '2027-01-04T10:00:00.000Z' };
    const routine = { title: 'Kiné', category: 'CARE', freq: 'DAILY', startTime: '09:00', durationMinutes: 30, startsOn: '2027-01-01' };
    const refused = [
      await u.post('/api/v1/calendar', { title: 'Kiné', category: 'CARE', ...slot }),
      await u.post('/api/v1/calendar', { title: 'Repas', category: 'HUMAN_AID', ...slot }),
      await u.post('/api/v1/life/routines', routine),
      await u.post('/api/v1/life/helpers', { name: 'Nadia', role: 'CAREGIVER' }),
      await u.post('/api/v1/admin/cases', { kind: 'AAH' }),
    ];
    expect(refused.map((r) => [r.status, r.body.error?.code])).toEqual(refused.map(() => [403, 'needs_consent_required']));
    const free = await u.post('/api/v1/calendar', { title: 'Cinéma', category: 'PERSONAL', ...slot });
    expect(free.status).toBe(201);
    // Un élément ordinaire ne peut pas devenir un soin sans accord.
    expect((await u.patch(`/api/v1/calendar/${free.body.id}`, { category: 'CARE' })).status).toBe(403);
    expect((await u.get('/api/v1/admin/cases')).status).toBe(200);

    await grantNeeds(u);
    const helper = await u.post('/api/v1/life/helpers', { name: 'Nadia', role: 'CAREGIVER' });
    expect(helper.status).toBe(201);
    for (const r of [
      await u.post('/api/v1/calendar', { title: 'Kiné', category: 'CARE', ...slot }),
      await u.post('/api/v1/calendar', { title: 'Courses avec Nadia', category: 'PERSONAL', helperId: helper.body.id, ...slot }),
      await u.post('/api/v1/life/routines', routine),
      await u.post('/api/v1/life/routines', { ...routine, title: 'Lecture', category: 'PERSONAL' }),
      await u.post('/api/v1/admin/cases', { kind: 'AAH' }),
    ]) expect(r.status).toBe(201);

    // Retrait : tout ce qui révèle un soin, une aide ou une démarche disparaît ; le reste demeure.
    expect((await u.del(consent)).status).toBe(200);
    const where = { userId: u.userId };
    expect((await prisma.calendarEvent.findMany({ where })).map((e) => e.title)).toEqual(['Cinéma']);
    expect((await prisma.lifeRoutine.findMany({ where })).map((r) => r.title)).toEqual(['Lecture']);
    expect([await prisma.helper.count({ where }), await prisma.adminCase.count({ where })]).toEqual([0, 0]);
  });

  it('« Effacer mes besoins » retire aussi l’accord ; sans accord préalable, aucune date de retrait n’est inventée', async () => {
    const u = await newUser();
    expect((await u.del(profile + '/sensitive')).body.needsConsent.withdrawnAt).toBeNull();
    await grantNeeds(u);
    await u.patch(profile, { mobilityModes: ['walking_aid'] });
    expect((await u.del(profile + '/sensitive')).body).toMatchObject({ mobilityModes: [], needsConsent: { granted: false } });
  });
});
