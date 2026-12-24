-- CreateEnum
CREATE TYPE "DataOrigin" AS ENUM ('DEMO', 'IMPORTED', 'COMMUNITY', 'PARTNER');

-- AlterTable
ALTER TABLE "AccessibilityAttribute" ADD COLUMN     "collectedAt" TIMESTAMP(3),
ADD COLUMN     "contested" BOOLEAN NOT NULL DEFAULT false;

-- AlterTable
ALTER TABLE "Place" ADD COLUMN     "collectedAt" TIMESTAMP(3),
ADD COLUMN     "externalId" TEXT,
ADD COLUMN     "license" TEXT,
ADD COLUMN     "origin" "DataOrigin" NOT NULL DEFAULT 'COMMUNITY',
ADD COLUMN     "sourceName" TEXT;

-- AlterTable
ALTER TABLE "Profile" ADD COLUMN     "aiExternalConsent" BOOLEAN NOT NULL DEFAULT false;

-- AlterTable
ALTER TABLE "RefreshToken" ADD COLUMN     "deviceLabel" TEXT,
ADD COLUMN     "familyId" TEXT,
ADD COLUMN     "lastUsedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
ADD COLUMN     "replacedById" TEXT,
ADD COLUMN     "revokeReason" TEXT;

-- AlterTable
ALTER TABLE "VenueEvent" ADD COLUMN     "officialUrl" TEXT,
ADD COLUMN     "origin" "DataOrigin" NOT NULL DEFAULT 'COMMUNITY';

-- CreateIndex
CREATE UNIQUE INDEX "Place_sourceName_externalId_key" ON "Place"("sourceName", "externalId");

-- CreateIndex
CREATE INDEX "RefreshToken_familyId_idx" ON "RefreshToken"("familyId");


-- Sessions existantes : chaque jeton devient sa propre famille, puis la colonne devient obligatoire.
UPDATE "RefreshToken" SET "familyId" = "id" WHERE "familyId" IS NULL;
ALTER TABLE "RefreshToken" ALTER COLUMN "familyId" SET NOT NULL;

-- Données existantes marquées « démo » : origine explicite.
UPDATE "Place" SET "origin" = 'DEMO' WHERE "isDemo" = true;
UPDATE "VenueEvent" SET "origin" = 'DEMO' WHERE "isDemo" = true;
