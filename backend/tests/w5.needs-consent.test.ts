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
    ]) {
      const r = await u.patch(profile, body);
      expect([r.status, r.body.error?.code]).toEqual([403, 'needs_consent_required']);
    }
    expect((await u.put('/api/v1/pass', { access: { needs: ['elevator'] } })).body.error.code).toBe('needs_consent_required');
    // Refuser ne bloque rien d'autre, et l'accueil se termine avec des listes vides.
    const r = await u.patch(profile, { city: 'Nancy', interests: ['concerts'], mobilityModes: [], transportPrefs: [], sensitive: { accessNeeds: [], needsCompanion: false, routines: [], prepTimeMinutes: 20 }, onboardingCompleted: true });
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
    await u.patch(profile, { city: 'Nancy', mobilityModes: ['walking_aid'], transportPrefs: ['taxi'], sensitive: { accessNeeds: ['elevator'], needsCompanion: true, companionNotes: 'Sam', prepTimeMinutes: 40 } });
    await u.put('/api/v1/pass', { access: { needs: ['elevator'] } });
    const share = await u.post('/api/v1/pass/shares', { sections: ['access'], expiresInMinutes: 60 });
    expect(share.status).toBe(201);
    const r = await u.del(consent);
    expect(r.status).toBe(200);
    expect(r.body).toMatchObject({ city: 'Nancy', mobilityModes: [], transportPrefs: [], sensitive: { accessNeeds: [], needsCompanion: false, companionNotes: null, prepTimeMinutes: 40 }, needsConsent: { granted: false, acceptedAt: null } });
    expect(r.body.needsConsent.withdrawnAt).not.toBeNull();
    expect((await u.get('/api/v1/pass')).body.content.access.needs).toEqual([]);
    expect(await prisma.shareLink.count({ where: { userId: u.userId, revokedAt: null } })).toBe(0);
    expect((await u.put('/api/v1/pass', { access: { needs: ['elevator'] } })).status).toBe(403);
    expect((await other.get(profile)).body.sensitive.accessNeeds).toEqual(['elevator']);
    // Un nouvel accord repart d'une date neuve.
    expect((await grantNeeds(u)).body.needsConsent).toMatchObject({ granted: true, withdrawnAt: null });
  });

  it('« Effacer mes besoins » retire aussi l’accord ; sans accord préalable, aucune date de retrait n’est inventée', async () => {
    const u = await newUser();
    expect((await u.del(profile + '/sensitive')).body.needsConsent.withdrawnAt).toBeNull();
    await grantNeeds(u);
    await u.patch(profile, { mobilityModes: ['walking_aid'] });
    expect((await u.del(profile + '/sensitive')).body).toMatchObject({ mobilityModes: [], needsConsent: { granted: false } });
  });
});
