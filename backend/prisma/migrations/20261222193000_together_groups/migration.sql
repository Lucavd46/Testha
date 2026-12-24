CREATE TYPE "TogetherGroupDecision" AS ENUM ('GOING', 'NOT_GOING');
CREATE TABLE "TogetherGroup" (
  "id" TEXT NOT NULL, "ownerId" TEXT NOT NULL, "clientId" TEXT NOT NULL, "name" TEXT NOT NULL,
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "TogetherGroup_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "TogetherGroup_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "TogetherProfile"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
CREATE UNIQUE INDEX "TogetherGroup_ownerId_clientId_key" ON "TogetherGroup"("ownerId", "clientId");
CREATE TABLE "TogetherGroupMember" (
  "id" TEXT NOT NULL, "groupId" TEXT NOT NULL, "profileId" TEXT NOT NULL, "joinedAt" TIMESTAMP(3),
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "TogetherGroupMember_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "TogetherGroupMember_groupId_fkey" FOREIGN KEY ("groupId") REFERENCES "TogetherGroup"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "TogetherGroupMember_profileId_fkey" FOREIGN KEY ("profileId") REFERENCES "TogetherProfile"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
CREATE UNIQUE INDEX "TogetherGroupMember_groupId_profileId_key" ON "TogetherGroupMember"("groupId", "profileId");
CREATE INDEX "TogetherGroupMember_profileId_idx" ON "TogetherGroupMember"("profileId");
CREATE UNIQUE INDEX "TogetherGroupMember_id_groupId_key" ON "TogetherGroupMember"("id", "groupId");
CREATE TABLE "TogetherGroupOuting" (
  "id" TEXT NOT NULL, "groupId" TEXT NOT NULL, "clientId" TEXT NOT NULL, "title" TEXT NOT NULL, "location" TEXT NOT NULL,
  "startAt" TIMESTAMP(3) NOT NULL, "cancelledAt" TIMESTAMP(3), "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "TogetherGroupOuting_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "TogetherGroupOuting_groupId_fkey" FOREIGN KEY ("groupId") REFERENCES "TogetherGroup"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
CREATE UNIQUE INDEX "TogetherGroupOuting_groupId_clientId_key" ON "TogetherGroupOuting"("groupId", "clientId");
CREATE UNIQUE INDEX "TogetherGroupOuting_id_groupId_key" ON "TogetherGroupOuting"("id", "groupId");
CREATE INDEX "TogetherGroupOuting_groupId_startAt_idx" ON "TogetherGroupOuting"("groupId", "startAt");
CREATE TABLE "TogetherGroupRsvp" (
  "outingId" TEXT NOT NULL, "memberId" TEXT NOT NULL, "groupId" TEXT NOT NULL, "decision" "TogetherGroupDecision" NOT NULL,
  CONSTRAINT "TogetherGroupRsvp_pkey" PRIMARY KEY ("outingId", "memberId"),
  CONSTRAINT "TogetherGroupRsvp_outingId_groupId_fkey" FOREIGN KEY ("outingId", "groupId") REFERENCES "TogetherGroupOuting"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "TogetherGroupRsvp_memberId_groupId_fkey" FOREIGN KEY ("memberId", "groupId") REFERENCES "TogetherGroupMember"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE
);
CREATE INDEX "TogetherGroupRsvp_memberId_groupId_idx" ON "TogetherGroupRsvp"("memberId", "groupId");
