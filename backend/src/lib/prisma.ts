import { nancyOnly, realNancy } from './catalogue';
import { Prisma, PrismaClient } from '@prisma/client';
import { decryptJson, decryptText, encryptJson, encryptText } from './crypto';

/**
 * Chiffrement au repos des contenus personnels (audit V2) :
 *  - CalendarEvent : title, notes, location
 *  - Conversation  : title
 *  - ChatMessage   : content, payload (JSON)
 *  - VenueAnswer   : content (JSON)
 *  - OutingSession : content, pending ; OutingRevision : content (JSON)
 *  - Plan          : intent, title, content (JSON stocké sous la forme { enc: "v1..." })
 *  - Phase 3       : LifeRoutine (title, notes, location), Helper (name, phone, notes),
 *                    HelperAbsence (note), ShareLink (label)
 *
 * Le chiffrement est appliqué à l'écriture et le déchiffrement à la lecture par une extension
 * Prisma, pour que aucune route ne puisse l'oublier. Les valeurs héritées en clair restent lisibles.
 * Conséquence assumée : ces champs ne sont pas filtrables en SQL (aucune route ne le fait).
 */
const TEXT_FIELDS: Record<string, readonly string[]> = {
  calendarEvent: ['title', 'notes', 'location'],
  conversation: ['title'],
  chatMessage: ['content'],
  plan: ['intent', 'title'],
  // Phase 3
  lifeRoutine: ['title', 'notes', 'location'],
  helper: ['name', 'phone', 'notes'],
  helperAbsence: ['note'],
  helpNeed: ['title', 'note'],
  shareLink: ['label'],
  togetherMessage: ['content'],
  togetherOuting: ['title', 'location'],
  togetherGroup: ['name'],
  togetherGroupOuting: ['title', 'location', 'meetingPoint'],
  // F11 : trouver un créneau à plusieurs
  togetherMeet: ['title'],
  togetherConsult: ['title'],
  togetherMeetOption: ['label'],
  togetherMeetAnswer: ['meetingPoint'],
  // Together V4
  togetherGroupMessage: ['content'],
  togetherPoll: ['title'],
  togetherPollOption: ['label'],
  togetherOutingTask: ['label'],
  togetherRide: ['location', 'note'],
  togetherShareItem: ['content'],
  // Vague 3 : Freedom Admin, mémoire du Copilot
  adminCase: ['title', 'organism', 'reference', 'notes'],
  adminDeadline: ['label'],
  adminHistory: ['note'],
  // F25 : pièces réutilisables. Le nom d'un fichier peut dire un diagnostic.
  adminPiece: ['name'],
  adminPieceVersion: ['name'],
  adminCaseItem: ['label'],
  copilotMemory: ['content'],
  // Vague 8 : retours de bêta
  betaFeedback: ['message'],
  // F19 : voyages. Le fichier d'un billet (`data`) est chiffré et déchiffré par sa route.
  trip: ['title'],
  tripDocument: ['name'],
  lodging: ['name'],
  homeListing: ['name'],
  requestFile: ['title'],
  // Vague 8 : motif de refus d'un texte de lieu
  review: ['commentReason'],
  report: ['descriptionReason'],
};
const JSON_FIELDS: Record<string, readonly string[]> = { plan: ['content'], chatMessage: ['payload'], venueAnswer: ['content'], outingSession: ['content', 'pending'], outingRevision: ['content'], ideaNote: ['content'], planEdit: ['content'], outingReview: ['content'], outingTemplate: ['content'], togetherConsultAnswer: ['content'], trip: ['content'], lodging: ['content'], homeSearch: ['content'], homeListing: ['content'], togetherLedger: ['content'], togetherCostPrivate: ['content'], requestFile: ['content'], accessMap: ['content'], equipmentSet: ['content'], phraseBoard: ['content'], adminDeposit: ['content'] };
const READ_JSON = new Set(['content', 'payload', 'pending']);
/** Champs déchiffrés dans les résultats, y compris dans les relations incluses. */
const READ_TEXT = new Set(['title', 'notes', 'location', 'content', 'intent', 'name', 'phone', 'note', 'label', 'organism', 'reference', 'message', 'commentReason', 'descriptionReason', 'meetingPoint']);
const ENC_RE = /^v1\.[\w-]+\.[\w-]+\.[\w-]*$/;

type Data = Record<string, unknown>;

function encryptData(model: string, data: unknown): unknown {
  if (Array.isArray(data)) return data.map((d) => encryptData(model, d));
  if (!data || typeof data !== 'object') return data;
  const out: Data = { ...(data as Data) };
  for (const f of TEXT_FIELDS[model] ?? []) {
    const v = out[f];
    if (typeof v === 'string') out[f] = encryptText(v);
    else if (v && typeof v === 'object' && typeof (v as Data).set === 'string') out[f] = { set: encryptText((v as Data).set as string) };
  }
  for (const f of JSON_FIELDS[model] ?? []) {
    if (out[f] !== undefined && out[f] !== null && out[f] !== Prisma.DbNull) out[f] = { enc: encryptJson(out[f]) };
  }
  return out;
}

export function decryptResult(value: unknown, key?: string): unknown {
  if (Array.isArray(value)) return value.map((v) => decryptResult(v, key));
  if (typeof value === 'string') return key && READ_TEXT.has(key) && ENC_RE.test(value) ? decryptText(value) : value;
  if (!value || typeof value !== 'object' || value instanceof Date) return value;
  const obj = value as Data;
  if (key && READ_JSON.has(key) && typeof obj.enc === 'string' && Object.keys(obj).length === 1) return decryptJson(obj.enc, null);
  const out: Data = {};
  for (const [k, v] of Object.entries(obj)) out[k] = decryptResult(v, k);
  return out;
}

const WRITE_OPS = new Set(['create', 'createMany', 'createManyAndReturn', 'update', 'updateMany', 'updateManyAndReturn']);

function createClient() {
  // Erreurs courtes : le format par défaut recopie les valeurs envoyées (e-mail, textes) dans le message.
  // L'identité de la personne qui a relu un texte n'est jamais lue par défaut, y compris dans l'export.
  return new PrismaClient({ errorFormat: 'minimal', omit: { review: { commentModeratorId: true }, report: { descriptionModeratorId: true } } }).$extends({
    name: 'field-encryption',
    query: {
      $allModels: {
        async $allOperations({ model, operation, args, query }) {
          const m = model.charAt(0).toLowerCase() + model.slice(1);
          const a = args as Data;
          // Garder les clés uniques à la racine et les conditions du demandeur.
          if (nancyOnly() && ['place', 'cultureEvent', 'venueEvent'].includes(m) &&
              (operation.startsWith('find') || ['count', 'groupBy', 'aggregate'].includes(operation))) {
            const where = (a.where ?? {}) as Data;
            const required = m === 'venueEvent' ? { isDemo: false, place: realNancy } : realNancy;
            a.where = { ...where, AND: [required, ...(where.AND ? [{ AND: where.AND }] : [])] };
          }
          if (TEXT_FIELDS[m] || JSON_FIELDS[m]) {
            if (WRITE_OPS.has(operation) && a.data) a.data = encryptData(m, a.data);
            if (operation === 'upsert') {
              a.create = encryptData(m, a.create);
              a.update = encryptData(m, a.update);
            }
          }
          return decryptResult(await query(a as typeof args)) as Awaited<ReturnType<typeof query>>;
        },
      },
    },
  });
}

export const prisma = createClient();
export type Db = typeof prisma;
/** Client utilisable dans une transaction interactive (avec l'extension de chiffrement). */
export type Tx = Omit<Db, '$connect' | '$disconnect' | '$on' | '$transaction' | '$extends'>;
