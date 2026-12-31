-- F11 : organiser une sortie à plusieurs. Tables et colonnes nouvelles ; les membres, sorties et tâches existants gardent leur sens.
CREATE TYPE "TogetherRole" AS ENUM ('PARTICIPANT', 'READER');
CREATE TYPE "TogetherMeetStatus" AS ENUM ('OPEN', 'CHOSEN', 'CANCELLED');
ALTER TYPE "TogetherGroupDecision" ADD VALUE 'TO_RECONFIRM';

ALTER TABLE "TogetherGroupMember" ADD COLUMN "role" "TogetherRole" NOT NULL DEFAULT 'PARTICIPANT';
ALTER TABLE "TogetherGroupOuting" ADD COLUMN "meetingPoint" TEXT;
ALTER TABLE "TogetherOutingTask" ADD COLUMN "wasTaken" BOOLEAN NOT NULL DEFAULT false;
UPDATE "TogetherOutingTask" SET "wasTaken" = true WHERE "assigneeId" IS NOT NULL;

CREATE TABLE "TogetherMeet" (
    "id" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "creatorId" TEXT,
    "planId" TEXT,
    "clientId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "status" "TogetherMeetStatus" NOT NULL DEFAULT 'OPEN',
    "chosenOptionId" TEXT,
    "outingId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "TogetherMeet_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "TogetherMeet_groupId_clientId_key" ON "TogetherMeet"("groupId", "clientId");
CREATE UNIQUE INDEX "TogetherMeet_id_groupId_key" ON "TogetherMeet"("id", "groupId");
CREATE UNIQUE INDEX "TogetherMeet_outingId_key" ON "TogetherMeet"("outingId");
CREATE INDEX "TogetherMeet_groupId_createdAt_idx" ON "TogetherMeet"("groupId", "createdAt");
CREATE INDEX "TogetherMeet_creatorId_idx" ON "TogetherMeet"("creatorId");
CREATE INDEX "TogetherMeet_planId_idx" ON "TogetherMeet"("planId");

CREATE TABLE "TogetherMeetOption" (
    "id" TEXT NOT NULL,
    "meetId" TEXT NOT NULL,
    "position" INTEGER NOT NULL,
    "label" TEXT NOT NULL,
    "startAt" TIMESTAMP(3) NOT NULL,
    "endAt" TIMESTAMP(3),
    "placeId" TEXT,
    "suggested" BOOLEAN NOT NULL DEFAULT false,
    CONSTRAINT "TogetherMeetOption_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "TogetherMeetOption_meetId_position_key" ON "TogetherMeetOption"("meetId", "position");
CREATE INDEX "TogetherMeetOption_placeId_idx" ON "TogetherMeetOption"("placeId");

CREATE TABLE "TogetherMeetAnswer" (
    "meetId" TEXT NOT NULL,
    "memberId" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "declined" BOOLEAN NOT NULL DEFAULT false,
    "share" BOOLEAN NOT NULL DEFAULT false,
    "meetingPoint" TEXT,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "TogetherMeetAnswer_pkey" PRIMARY KEY ("meetId", "memberId")
);
CREATE INDEX "TogetherMeetAnswer_memberId_groupId_idx" ON "TogetherMeetAnswer"("memberId", "groupId");

CREATE TABLE "TogetherMeetChoice" (
    "optionId" TEXT NOT NULL,
    "memberId" TEXT NOT NULL,
    "ok" BOOLEAN NOT NULL,
    CONSTRAINT "TogetherMeetChoice_pkey" PRIMARY KEY ("optionId", "memberId")
);
CREATE INDEX "TogetherMeetChoice_memberId_idx" ON "TogetherMeetChoice"("memberId");

CREATE TABLE "TogetherGroupLink" (
    "id" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "codeHash" TEXT NOT NULL,
    "role" "TogetherRole" NOT NULL DEFAULT 'PARTICIPANT',
    "expiresAt" TIMESTAMP(3) NOT NULL,
    "revokedAt" TIMESTAMP(3),
    "uses" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "TogetherGroupLink_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "TogetherGroupLink_codeHash_key" ON "TogetherGroupLink"("codeHash");
CREATE INDEX "TogetherGroupLink_groupId_idx" ON "TogetherGroupLink"("groupId");

ALTER TABLE "TogetherMeet" ADD CONSTRAINT "TogetherMeet_groupId_fkey" FOREIGN KEY ("groupId") REFERENCES "TogetherGroup"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherMeet" ADD CONSTRAINT "TogetherMeet_creatorId_fkey" FOREIGN KEY ("creatorId") REFERENCES "TogetherGroupMember"("id") ON DELETE SET NULL ON UPDATE CASCADE;
ALTER TABLE "TogetherMeet" ADD CONSTRAINT "TogetherMeet_planId_fkey" FOREIGN KEY ("planId") REFERENCES "Plan"("id") ON DELETE SET NULL ON UPDATE CASCADE;
ALTER TABLE "TogetherMeet" ADD CONSTRAINT "TogetherMeet_outingId_fkey" FOREIGN KEY ("outingId") REFERENCES "TogetherGroupOuting"("id") ON DELETE SET NULL ON UPDATE CASCADE;
ALTER TABLE "TogetherMeetOption" ADD CONSTRAINT "TogetherMeetOption_meetId_fkey" FOREIGN KEY ("meetId") REFERENCES "TogetherMeet"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherMeetOption" ADD CONSTRAINT "TogetherMeetOption_placeId_fkey" FOREIGN KEY ("placeId") REFERENCES "Place"("id") ON DELETE SET NULL ON UPDATE CASCADE;
ALTER TABLE "TogetherMeetAnswer" ADD CONSTRAINT "TogetherMeetAnswer_meetId_groupId_fkey" FOREIGN KEY ("meetId", "groupId") REFERENCES "TogetherMeet"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherMeetAnswer" ADD CONSTRAINT "TogetherMeetAnswer_memberId_groupId_fkey" FOREIGN KEY ("memberId", "groupId") REFERENCES "TogetherGroupMember"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherMeetChoice" ADD CONSTRAINT "TogetherMeetChoice_optionId_fkey" FOREIGN KEY ("optionId") REFERENCES "TogetherMeetOption"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherMeetChoice" ADD CONSTRAINT "TogetherMeetChoice_memberId_fkey" FOREIGN KEY ("memberId") REFERENCES "TogetherGroupMember"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TogetherGroupLink" ADD CONSTRAINT "TogetherGroupLink_groupId_fkey" FOREIGN KEY ("groupId") REFERENCES "TogetherGroup"("id") ON DELETE CASCADE ON UPDATE CASCADE;
