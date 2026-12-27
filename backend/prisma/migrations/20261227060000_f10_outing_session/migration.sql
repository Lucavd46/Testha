-- F10 : mode « En sortie ». Tables nouvelles, aucune donnée existante modifiée.
CREATE TYPE "OutingState" AS ENUM ('ACTIVE', 'ENDED');

CREATE TABLE "OutingSession" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "planId" TEXT NOT NULL,
    "state" "OutingState" NOT NULL DEFAULT 'ACTIVE',
    "step" INTEGER NOT NULL DEFAULT 0,
    "version" INTEGER NOT NULL DEFAULT 1,
    "remindersOn" BOOLEAN NOT NULL DEFAULT false,
    "content" JSONB NOT NULL,
    "pending" JSONB,
    "startedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "endedAt" TIMESTAMP(3),
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "OutingSession_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "OutingSession_planId_key" ON "OutingSession"("planId");
CREATE INDEX "OutingSession_userId_state_idx" ON "OutingSession"("userId", "state");
-- Une seule sortie en cours par personne.
CREATE UNIQUE INDEX "OutingSession_one_active" ON "OutingSession"("userId") WHERE "state" = 'ACTIVE';
ALTER TABLE "OutingSession" ADD CONSTRAINT "OutingSession_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "OutingSession" ADD CONSTRAINT "OutingSession_planId_fkey" FOREIGN KEY ("planId") REFERENCES "Plan"("id") ON DELETE CASCADE ON UPDATE CASCADE;

CREATE TABLE "OutingRevision" (
    "id" TEXT NOT NULL,
    "sessionId" TEXT NOT NULL,
    "number" INTEGER NOT NULL,
    "proposalId" TEXT NOT NULL,
    "content" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "OutingRevision_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "OutingRevision_sessionId_number_key" ON "OutingRevision"("sessionId", "number");
ALTER TABLE "OutingRevision" ADD CONSTRAINT "OutingRevision_sessionId_fkey" FOREIGN KEY ("sessionId") REFERENCES "OutingSession"("id") ON DELETE CASCADE ON UPDATE CASCADE;
