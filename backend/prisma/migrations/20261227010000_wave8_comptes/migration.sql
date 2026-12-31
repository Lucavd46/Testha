-- Vague 8 : invitations personnelles, déclaration d'âge, historique des accords, mot de passe oublié, retours de bêta.
-- Migration additive.
CREATE TYPE "ConsentType" AS ENUM ('NEEDS', 'AI_EXTERNAL', 'PRIVACY');
CREATE TYPE "BetaFeedbackKind" AS ENUM ('BUG', 'IDEA', 'ACCESSIBILITY');
CREATE TYPE "BetaFeedbackStatus" AS ENUM ('RECEIVED', 'IN_PROGRESS', 'DONE');
ALTER TABLE "User" ADD COLUMN     "ageDeclaredAt" TIMESTAMP(3),
ADD COLUMN     "ageThreshold" INTEGER,
ADD COLUMN     "ageVersion" TEXT,
ADD COLUMN     "privacyVersion" TEXT;
CREATE TABLE "Invitation" (
    "id" TEXT NOT NULL,
    "codeHash" TEXT NOT NULL,
    "label" TEXT,
    "maxUses" INTEGER NOT NULL DEFAULT 1,
    "uses" INTEGER NOT NULL DEFAULT 0,
    "expiresAt" TIMESTAMP(3) NOT NULL,
    "revokedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "Invitation_pkey" PRIMARY KEY ("id")
);
CREATE TABLE "PasswordResetCode" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "codeHash" TEXT NOT NULL,
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "expiresAt" TIMESTAMP(3) NOT NULL,
    "usedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "PasswordResetCode_pkey" PRIMARY KEY ("id")
);
CREATE TABLE "ConsentRecord" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "type" "ConsentType" NOT NULL,
    "version" TEXT NOT NULL,
    "granted" BOOLEAN NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "ConsentRecord_pkey" PRIMARY KEY ("id")
);
CREATE TABLE "BetaFeedback" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "kind" "BetaFeedbackKind" NOT NULL,
    "message" TEXT NOT NULL,
    "screen" TEXT,
    "appVersion" TEXT,
    "androidVersion" TEXT,
    "status" "BetaFeedbackStatus" NOT NULL DEFAULT 'RECEIVED',
    "statusAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "BetaFeedback_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "Invitation_codeHash_key" ON "Invitation"("codeHash");
CREATE INDEX "PasswordResetCode_userId_idx" ON "PasswordResetCode"("userId");
CREATE INDEX "ConsentRecord_userId_createdAt_idx" ON "ConsentRecord"("userId", "createdAt");
CREATE INDEX "BetaFeedback_userId_createdAt_idx" ON "BetaFeedback"("userId", "createdAt");
CREATE INDEX "BetaFeedback_status_createdAt_idx" ON "BetaFeedback"("status", "createdAt");
ALTER TABLE "PasswordResetCode" ADD CONSTRAINT "PasswordResetCode_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "ConsentRecord" ADD CONSTRAINT "ConsentRecord_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "BetaFeedback" ADD CONSTRAINT "BetaFeedback_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Accords « besoins » déjà donnés ou retirés : repris dans l'historique avec leur vraie date, rien d'autre n'est déduit.
INSERT INTO "ConsentRecord" ("id", "userId", "type", "version", "granted", "createdAt")
SELECT gen_random_uuid()::text, "userId", 'NEEDS', "needsConsentVersion", true, "needsConsentAt"
FROM "Profile" WHERE "needsConsentAt" IS NOT NULL AND "needsConsentVersion" IS NOT NULL;
INSERT INTO "ConsentRecord" ("id", "userId", "type", "version", "granted", "createdAt")
SELECT gen_random_uuid()::text, "userId", 'NEEDS', 'non enregistrée', false, "needsConsentWithdrawnAt"
FROM "Profile" WHERE "needsConsentWithdrawnAt" IS NOT NULL;
