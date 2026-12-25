-- Vague 4, modération : migration additive (aucune suppression).
-- CreateEnum
CREATE TYPE "TogetherSanctionKind" AS ENUM ('WARNING', 'RESTRICTION', 'SUSPENSION', 'EXCLUSION');

-- CreateEnum
CREATE TYPE "TogetherAppealStatus" AS ENUM ('OPEN', 'UPHELD', 'OVERTURNED');

-- AlterEnum
ALTER TYPE "TogetherReportReason" ADD VALUE 'MINOR_SAFETY';

-- CreateTable
CREATE TABLE "TogetherEligibility" (
    "userId" TEXT NOT NULL,
    "eligibleFrom" TIMESTAMP(3),
    "adultFrom" TIMESTAMP(3),
    "rulesVersion" TEXT,
    "rulesAcceptedAt" TIMESTAMP(3),
    "declaredAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TogetherEligibility_pkey" PRIMARY KEY ("userId")
);

-- CreateTable
CREATE TABLE "TogetherSanction" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "reportId" TEXT,
    "kind" "TogetherSanctionKind" NOT NULL,
    "reason" "TogetherReportReason" NOT NULL,
    "explanationEnc" TEXT,
    "moderatorId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "endsAt" TIMESTAMP(3),
    "acknowledgedAt" TIMESTAMP(3),
    "liftedAt" TIMESTAMP(3),

    CONSTRAINT "TogetherSanction_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TogetherAppeal" (
    "id" TEXT NOT NULL,
    "sanctionId" TEXT NOT NULL,
    "messageEnc" TEXT NOT NULL,
    "status" "TogetherAppealStatus" NOT NULL DEFAULT 'OPEN',
    "replyEnc" TEXT,
    "moderatorId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "decidedAt" TIMESTAMP(3),

    CONSTRAINT "TogetherAppeal_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "TogetherSanction_reportId_key" ON "TogetherSanction"("reportId");

-- CreateIndex
CREATE INDEX "TogetherSanction_userId_createdAt_idx" ON "TogetherSanction"("userId", "createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherAppeal_sanctionId_key" ON "TogetherAppeal"("sanctionId");

-- CreateIndex
CREATE INDEX "TogetherAppeal_status_createdAt_idx" ON "TogetherAppeal"("status", "createdAt");

-- AddForeignKey
ALTER TABLE "TogetherEligibility" ADD CONSTRAINT "TogetherEligibility_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherSanction" ADD CONSTRAINT "TogetherSanction_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherSanction" ADD CONSTRAINT "TogetherSanction_reportId_fkey" FOREIGN KEY ("reportId") REFERENCES "TogetherReport"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherSanction" ADD CONSTRAINT "TogetherSanction_moderatorId_fkey" FOREIGN KEY ("moderatorId") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherAppeal" ADD CONSTRAINT "TogetherAppeal_sanctionId_fkey" FOREIGN KEY ("sanctionId") REFERENCES "TogetherSanction"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherAppeal" ADD CONSTRAINT "TogetherAppeal_moderatorId_fkey" FOREIGN KEY ("moderatorId") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;

