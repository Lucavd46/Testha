-- Phase 3 : Freedom Life (routines, aides humaines, rappels, partages) et Freedom Pass
-- CreateEnum
CREATE TYPE "RecurrenceFreq" AS ENUM ('DAILY', 'WEEKLY', 'MONTHLY');

-- CreateEnum
CREATE TYPE "RoutineExceptionKind" AS ENUM ('SKIP', 'MOVE');

-- CreateEnum
CREATE TYPE "HelperRole" AS ENUM ('HOME_AIDE', 'CAREGIVER', 'NURSE', 'RELATIVE', 'COMPANION', 'TRANSPORT', 'OTHER');

-- CreateEnum
CREATE TYPE "ShareKind" AS ENUM ('SCHEDULE', 'ICS_FEED', 'PASS');

-- AlterTable
ALTER TABLE "CalendarEvent" ADD COLUMN     "externalUid" TEXT,
ADD COLUMN     "helperId" TEXT,
ADD COLUMN     "prepMinutes" INTEGER NOT NULL DEFAULT 0,
ADD COLUMN     "prescribed" BOOLEAN NOT NULL DEFAULT false,
ADD COLUMN     "reminderMinutes" INTEGER[] DEFAULT ARRAY[]::INTEGER[],
ADD COLUMN     "source" TEXT;

-- CreateTable
CREATE TABLE "LifeRoutine" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "category" "EventCategory" NOT NULL,
    "prescribed" BOOLEAN NOT NULL DEFAULT false,
    "isFixed" BOOLEAN NOT NULL DEFAULT true,
    "freq" "RecurrenceFreq" NOT NULL,
    "interval" INTEGER NOT NULL DEFAULT 1,
    "byWeekday" INTEGER[] DEFAULT ARRAY[]::INTEGER[],
    "byMonthDay" INTEGER,
    "startTime" TEXT NOT NULL,
    "durationMinutes" INTEGER NOT NULL,
    "startsOn" TEXT NOT NULL,
    "endsOn" TEXT,
    "helperId" TEXT,
    "prepMinutes" INTEGER NOT NULL DEFAULT 0,
    "reminderMinutes" INTEGER[] DEFAULT ARRAY[]::INTEGER[],
    "location" TEXT,
    "notes" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "LifeRoutine_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "RoutineException" (
    "id" TEXT NOT NULL,
    "routineId" TEXT NOT NULL,
    "date" TEXT NOT NULL,
    "kind" "RoutineExceptionKind" NOT NULL,
    "newStartAt" TIMESTAMP(3),
    "newEndAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "RoutineException_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "Helper" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "role" "HelperRole" NOT NULL,
    "phone" TEXT,
    "notes" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Helper_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "HelperAvailability" (
    "id" TEXT NOT NULL,
    "helperId" TEXT NOT NULL,
    "weekday" INTEGER NOT NULL,
    "startTime" TEXT NOT NULL,
    "endTime" TEXT NOT NULL,

    CONSTRAINT "HelperAvailability_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "HelperAbsence" (
    "id" TEXT NOT NULL,
    "helperId" TEXT NOT NULL,
    "startAt" TIMESTAMP(3) NOT NULL,
    "endAt" TIMESTAMP(3) NOT NULL,
    "note" TEXT,

    CONSTRAINT "HelperAbsence_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ShareLink" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "kind" "ShareKind" NOT NULL,
    "tokenHash" TEXT NOT NULL,
    "label" TEXT,
    "scope" JSONB NOT NULL DEFAULT '{}',
    "snapshotEnc" TEXT,
    "expiresAt" TIMESTAMP(3),
    "revokedAt" TIMESTAMP(3),
    "lastAccessAt" TIMESTAMP(3),
    "accessCount" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "ShareLink_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "FreedomPass" (
    "userId" TEXT NOT NULL,
    "contentEnc" TEXT NOT NULL,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "FreedomPass_pkey" PRIMARY KEY ("userId")
);

-- CreateIndex
CREATE INDEX "LifeRoutine_userId_idx" ON "LifeRoutine"("userId");

-- CreateIndex
CREATE UNIQUE INDEX "RoutineException_routineId_date_key" ON "RoutineException"("routineId", "date");

-- CreateIndex
CREATE INDEX "Helper_userId_idx" ON "Helper"("userId");

-- CreateIndex
CREATE INDEX "HelperAvailability_helperId_idx" ON "HelperAvailability"("helperId");

-- CreateIndex
CREATE INDEX "HelperAbsence_helperId_startAt_idx" ON "HelperAbsence"("helperId", "startAt");

-- CreateIndex
CREATE UNIQUE INDEX "ShareLink_tokenHash_key" ON "ShareLink"("tokenHash");

-- CreateIndex
CREATE INDEX "ShareLink_userId_kind_idx" ON "ShareLink"("userId", "kind");

-- CreateIndex
CREATE INDEX "CalendarEvent_userId_externalUid_idx" ON "CalendarEvent"("userId", "externalUid");

-- AddForeignKey
ALTER TABLE "CalendarEvent" ADD CONSTRAINT "CalendarEvent_helperId_fkey" FOREIGN KEY ("helperId") REFERENCES "Helper"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "LifeRoutine" ADD CONSTRAINT "LifeRoutine_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "LifeRoutine" ADD CONSTRAINT "LifeRoutine_helperId_fkey" FOREIGN KEY ("helperId") REFERENCES "Helper"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RoutineException" ADD CONSTRAINT "RoutineException_routineId_fkey" FOREIGN KEY ("routineId") REFERENCES "LifeRoutine"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Helper" ADD CONSTRAINT "Helper_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HelperAvailability" ADD CONSTRAINT "HelperAvailability_helperId_fkey" FOREIGN KEY ("helperId") REFERENCES "Helper"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HelperAbsence" ADD CONSTRAINT "HelperAbsence_helperId_fkey" FOREIGN KEY ("helperId") REFERENCES "Helper"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ShareLink" ADD CONSTRAINT "ShareLink_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "FreedomPass" ADD CONSTRAINT "FreedomPass_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

