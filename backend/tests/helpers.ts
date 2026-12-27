import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { createApp } from '../src/app';
import { NEEDS_CONSENT_VERSION } from '../src/modules/profile/consentText';
import { RULES_VERSION } from '../src/modules/together/rules';

export const app = createApp();

/** Accords demandés à la création d'un profil Together par une personne majeure. */
export const adultConsent = { acceptPublicProfile: true, birth: { year: 1990, month: 6 }, acceptRules: RULES_VERSION };

/** Accord explicite pour les informations liées au handicap, demandé avant tout enregistrement de besoins. */
export const needsConsent = { needsConsent: NEEDS_CONSENT_VERSION };

let n = 0;
export async function newUser(overrides: Record<string, unknown> = {}) {
  n += 1;
  const email = `user-${randomUUID()}@test.invalid`;
  const password = 'motdepasse123';
  const res = await request(app)
    .post('/api/v1/auth/register')
    .send({ email, password, displayName: `Testeur ${n}`, acceptPrivacy: true, confirmMinAge: 15, ...overrides });
  if (res.status !== 201) throw new Error(`register failed ${res.status} ${JSON.stringify(res.body)}`);
  const token = res.body.accessToken as string;
  const auth = (r: request.Test) => r.set('authorization', `Bearer ${token}`);
  return {
    email,
    password,
    token,
    refreshToken: res.body.refreshToken as string,
    userId: res.body.user.id as string,
    get: (url: string) => auth(request(app).get(url)),
    post: (url: string, body?: object) => auth(request(app).post(url)).send(body ?? {}),
    patch: (url: string, body?: object) => auth(request(app).patch(url)).send(body ?? {}),
    put: (url: string, body?: object) => auth(request(app).put(url)).send(body ?? {}),
    del: (url: string, body?: object) => auth(request(app).delete(url)).send(body ?? {}),
  };
}
export type TestUser = Awaited<ReturnType<typeof newUser>>;

/** Donne l'accord demandé avant d'enregistrer des besoins ou un Freedom Pass. */
export const grantNeeds = (u: TestUser) => u.patch('/api/v1/me/profile', needsConsent);

/** Profil type : fauteuil électrique, besoins d'entrée/toilettes/porte. */
export async function withWheelchairProfile(u: TestUser) {
  const r = await u.patch('/api/v1/me/profile', {
    ...needsConsent,
    city: 'Paris',
    mobilityModes: ['electric_wheelchair'],
    transportPrefs: ['adapted_transport'],
    sensitive: { accessNeeds: ['step_free_entrance', 'accessible_toilet', 'wide_door'], minDoorWidthCm: 85 },
    onboardingCompleted: true,
  });
  if (r.status !== 200) throw new Error(JSON.stringify(r.body));
  return r.body;
}

/** Compte ayant donné son accord : pour les tests de soins, d'aides et de démarches. */
export async function consentingUser(overrides: Record<string, unknown> = {}) {
  const u = await newUser(overrides);
  const r = await grantNeeds(u);
  if (r.status !== 200) throw new Error(`accord refusé ${r.status}`);
  return u;
}
