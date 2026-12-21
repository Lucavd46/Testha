CREATE TYPE "TogetherReportReason" AS ENUM ('HARASSMENT', 'INAPPROPRIATE_ALIAS', 'SPAM', 'OTHER');
CREATE TYPE "TogetherReportStatus" AS ENUM ('OPEN', 'RESOLVED', 'REJECTED');

CREATE TABLE "TogetherProfile" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "alias" TEXT NOT NULL,
    "interests" TEXT[] NOT NULL,
    "discoverable" BOOLEAN NOT NULL DEFAULT false,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "TogetherProfile_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "TogetherProfile_userId_key" ON "TogetherProfile"("userId");
CREATE INDEX "TogetherProfile_discoverable_alias_id_idx" ON "TogetherProfile"("discoverable", "alias", "id");
ALTER TABLE "TogetherProfile" ADD CONSTRAINT "TogetherProfile_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

CREATE TABLE "TogetherConnection" (
    "id" TEXT NOT NULL,
    "lowId" TEXT NOT NULL,
    "highId" TEXT NOT NULL,
    "requestedBy" TEXT NOT NULL,
    "acceptedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "TogetherConnection_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "TogetherConnection_sorted_pair" CHECK ("lowId" < "highId" AND "requestedBy" IN ("lowId", "highId"))
);
CREATE UNIQUE INDEX "TogetherConnection_lowId_highId_key" ON "TogetherConnection"("lowId", "highId");
CREATE INDEX "TogetherConnection_highId_idx" ON "TogetherConnection"("highId");
ALTER TABLE "TogetherConnection" ADD CONSTRAINT "TogetherConnection_lowId_fkey" FOREIGN KEY ("lowId") REFERENCES "TogetherProfile"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherConnection" ADD CONSTRAINT "TogetherConnection_highId_fkey" FOREIGN KEY ("highId") REFERENCES "TogetherProfile"("id") ON DELETE CASCADE ON UPDATE CASCADE;

CREATE TABLE "TogetherBlock" (
    "id" TEXT NOT NULL,
    "blockerId" TEXT NOT NULL,
    "blockedId" TEXT NOT NULL,
    "blockedAlias" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "TogetherBlock_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "TogetherBlock_no_self" CHECK ("blockerId" <> "blockedId")
);
CREATE UNIQUE INDEX "TogetherBlock_blockerId_blockedId_key" ON "TogetherBlock"("blockerId", "blockedId");
CREATE INDEX "TogetherBlock_blockedId_idx" ON "TogetherBlock"("blockedId");
ALTER TABLE "TogetherBlock" ADD CONSTRAINT "TogetherBlock_blockerId_fkey" FOREIGN KEY ("blockerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherBlock" ADD CONSTRAINT "TogetherBlock_blockedId_fkey" FOREIGN KEY ("blockedId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

CREATE TABLE "TogetherReport" (
    "id" TEXT NOT NULL,
    "reporterId" TEXT NOT NULL,
    "reportedId" TEXT NOT NULL,
    "reportedAlias" TEXT NOT NULL,
    "reason" "TogetherReportReason" NOT NULL,
    "status" "TogetherReportStatus" NOT NULL DEFAULT 'OPEN',
    "moderatorId" TEXT,
    "moderationNote" TEXT,
    "moderatedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "TogetherReport_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "TogetherReport_no_self" CHECK ("reporterId" <> "reportedId")
);
CREATE INDEX "TogetherReport_reporterId_reportedId_idx" ON "TogetherReport"("reporterId", "reportedId");
CREATE INDEX "TogetherReport_reportedId_idx" ON "TogetherReport"("reportedId");
CREATE INDEX "TogetherReport_status_createdAt_idx" ON "TogetherReport"("status", "createdAt");
-- Une seule alerte ouverte par paire, sans effacer l'historique déjà traité.
CREATE UNIQUE INDEX "TogetherReport_one_open_pair" ON "TogetherReport"("reporterId", "reportedId") WHERE "status" = 'OPEN';
ALTER TABLE "TogetherReport" ADD CONSTRAINT "TogetherReport_reporterId_fkey" FOREIGN KEY ("reporterId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherReport" ADD CONSTRAINT "TogetherReport_reportedId_fkey" FOREIGN KEY ("reportedId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherReport" ADD CONSTRAINT "TogetherReport_moderatorId_fkey" FOREIGN KEY ("moderatorId") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;
