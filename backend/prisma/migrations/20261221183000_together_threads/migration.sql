ALTER TABLE "TogetherReport" ADD COLUMN "evidenceEnc" TEXT;
CREATE TYPE "TogetherOutingStatus" AS ENUM ('PENDING', 'ACCEPTED', 'DECLINED', 'CANCELLED');

CREATE TABLE "TogetherMessage" (
    "id" TEXT NOT NULL,
    "connectionId" TEXT NOT NULL,
    "senderId" TEXT NOT NULL,
    "clientId" TEXT NOT NULL,
    "content" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "TogetherMessage_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "TogetherMessage_connectionId_senderId_clientId_key" ON "TogetherMessage"("connectionId", "senderId", "clientId");
CREATE INDEX "TogetherMessage_connectionId_createdAt_id_idx" ON "TogetherMessage"("connectionId", "createdAt", "id");
ALTER TABLE "TogetherMessage" ADD CONSTRAINT "TogetherMessage_connectionId_fkey" FOREIGN KEY ("connectionId") REFERENCES "TogetherConnection"("id") ON DELETE CASCADE ON UPDATE CASCADE;

CREATE TABLE "TogetherOuting" (
    "id" TEXT NOT NULL,
    "connectionId" TEXT NOT NULL,
    "proposerId" TEXT NOT NULL,
    "clientId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "location" TEXT NOT NULL,
    "startAt" TIMESTAMP(3) NOT NULL,
    "status" "TogetherOutingStatus" NOT NULL DEFAULT 'PENDING',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "TogetherOuting_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "TogetherOuting_connectionId_proposerId_clientId_key" ON "TogetherOuting"("connectionId", "proposerId", "clientId");
CREATE INDEX "TogetherOuting_connectionId_createdAt_id_idx" ON "TogetherOuting"("connectionId", "createdAt", "id");
ALTER TABLE "TogetherOuting" ADD CONSTRAINT "TogetherOuting_connectionId_fkey" FOREIGN KEY ("connectionId") REFERENCES "TogetherConnection"("id") ON DELETE CASCADE ON UPDATE CASCADE;
