-- F14 : retours de terrain datés, contestables et qui expirent ; bilans privés ; modèles personnels.
-- CreateEnum
CREATE TYPE "ReportZone" AS ENUM ('ENTRANCE', 'INSIDE', 'TOILET', 'PARKING', 'SURROUNDINGS');

-- CreateEnum
CREATE TYPE "OutingReviewState" AS ENUM ('DONE', 'SKIPPED');

-- AlterEnum
ALTER TYPE "ReportStatus" ADD VALUE 'APPEALED';

-- AlterTable
ALTER TABLE "ObstacleReport" ADD COLUMN     "observedOn" DATE NOT NULL DEFAULT CURRENT_TIMESTAMP;

-- AlterTable
ALTER TABLE "Report" ADD COLUMN     "appealedAt" TIMESTAMP(3),
ADD COLUMN     "expiresAt" TIMESTAMP(3) NOT NULL DEFAULT (now() + '30 days'::interval),
ADD COLUMN     "observedOn" DATE NOT NULL DEFAULT CURRENT_TIMESTAMP,
ADD COLUMN     "temporary" BOOLEAN NOT NULL DEFAULT true,
ADD COLUMN     "zone" "ReportZone";

-- CreateTable
CREATE TABLE "ReportDenial" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "reportId" TEXT,
    "obstacleId" TEXT,
    "observedOn" DATE NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "ReportDenial_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "OutingReview" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "planId" TEXT NOT NULL,
    "state" "OutingReviewState" NOT NULL DEFAULT 'DONE',
    "content" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "OutingReview_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "OutingSettings" (
    "userId" TEXT NOT NULL,
    "askReview" BOOLEAN NOT NULL DEFAULT true,
    "marginConsentAt" TIMESTAMP(3),
    "marginMinutes" INTEGER,
    "marginResetAt" TIMESTAMP(3),
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "OutingSettings_pkey" PRIMARY KEY ("userId")
);

-- CreateTable
CREATE TABLE "OutingTemplate" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "content" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "OutingTemplate_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "ReportDenial_reportId_idx" ON "ReportDenial"("reportId");

-- CreateIndex
CREATE INDEX "ReportDenial_obstacleId_idx" ON "ReportDenial"("obstacleId");

-- CreateIndex
CREATE UNIQUE INDEX "ReportDenial_userId_reportId_key" ON "ReportDenial"("userId", "reportId");

-- CreateIndex
CREATE UNIQUE INDEX "ReportDenial_userId_obstacleId_key" ON "ReportDenial"("userId", "obstacleId");

-- CreateIndex
CREATE UNIQUE INDEX "OutingReview_planId_key" ON "OutingReview"("planId");

-- CreateIndex
CREATE INDEX "OutingReview_userId_createdAt_idx" ON "OutingReview"("userId", "createdAt");

-- CreateIndex
CREATE INDEX "OutingTemplate_userId_updatedAt_idx" ON "OutingTemplate"("userId", "updatedAt");

-- AddForeignKey
ALTER TABLE "ReportDenial" ADD CONSTRAINT "ReportDenial_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ReportDenial" ADD CONSTRAINT "ReportDenial_reportId_fkey" FOREIGN KEY ("reportId") REFERENCES "Report"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ReportDenial" ADD CONSTRAINT "ReportDenial_obstacleId_fkey" FOREIGN KEY ("obstacleId") REFERENCES "ObstacleReport"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "OutingReview" ADD CONSTRAINT "OutingReview_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "OutingReview" ADD CONSTRAINT "OutingReview_planId_fkey" FOREIGN KEY ("planId") REFERENCES "Plan"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "OutingSettings" ADD CONSTRAINT "OutingSettings_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "OutingTemplate" ADD CONSTRAINT "OutingTemplate_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Une contradiction porte sur un seul signalement, de lieu ou de trajet.
ALTER TABLE "ReportDenial" ADD CONSTRAINT "ReportDenial_one_target" CHECK (num_nonnulls("reportId", "obstacleId") = 1);

-- Signalements déjà reçus : jour d'observation repris de l'envoi, fin selon le type, avec au moins 14 jours de sursis.
UPDATE "ObstacleReport" SET "observedOn" = "createdAt"::date;
UPDATE "Report" SET "observedOn" = "createdAt"::date,
  "expiresAt" = GREATEST(now() + interval '14 days', "createdAt" + CASE "type"
    WHEN 'ELEVATOR_OUT_OF_ORDER' THEN interval '14 days'
    WHEN 'OBSTACLE' THEN interval '14 days'
    WHEN 'INACCURATE_INFO' THEN interval '180 days'
    ELSE interval '30 days' END);
