-- Freedom Together V4 : migration additive (aucune suppression).
-- CreateEnum
CREATE TYPE "TogetherPollKind" AS ENUM ('ACTIVITY', 'PLACE', 'DATE');

-- CreateEnum
CREATE TYPE "TogetherRideKind" AS ENUM ('OFFER', 'NEED', 'TOGETHER');

-- CreateEnum
CREATE TYPE "TogetherRideRequestState" AS ENUM ('PENDING', 'ACCEPTED', 'DECLINED');

-- CreateEnum
CREATE TYPE "TogetherShareKey" AS ENUM ('ABOUT', 'AVAILABILITY', 'TRANSPORT', 'HELPFUL', 'CONTACT');

-- AlterTable
ALTER TABLE "TogetherConnection" ADD COLUMN     "highReadAt" TIMESTAMP(3),
ADD COLUMN     "lowReadAt" TIMESTAMP(3);

-- AlterTable
ALTER TABLE "TogetherGroup" ADD COLUMN     "membersCanPropose" BOOLEAN NOT NULL DEFAULT false;

-- AlterTable
ALTER TABLE "TogetherGroupMember" ADD COLUMN     "lastReadAt" TIMESTAMP(3),
ADD COLUMN     "muted" BOOLEAN NOT NULL DEFAULT false;

-- AlterTable
ALTER TABLE "TogetherGroupOuting" ADD COLUMN     "creatorId" TEXT,
ADD COLUMN     "placeId" TEXT;

-- CreateTable
CREATE TABLE "TogetherGroupMessage" (
    "id" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "memberId" TEXT NOT NULL,
    "clientId" TEXT NOT NULL,
    "content" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TogetherGroupMessage_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TogetherPoll" (
    "id" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "creatorId" TEXT,
    "clientId" TEXT NOT NULL,
    "kind" "TogetherPollKind" NOT NULL,
    "title" TEXT NOT NULL,
    "multiple" BOOLEAN NOT NULL DEFAULT true,
    "closedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TogetherPoll_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TogetherPollOption" (
    "id" TEXT NOT NULL,
    "pollId" TEXT NOT NULL,
    "position" INTEGER NOT NULL,
    "label" TEXT NOT NULL,
    "startAt" TIMESTAMP(3),
    "placeId" TEXT,

    CONSTRAINT "TogetherPollOption_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TogetherPollVote" (
    "optionId" TEXT NOT NULL,
    "memberId" TEXT NOT NULL,

    CONSTRAINT "TogetherPollVote_pkey" PRIMARY KEY ("optionId","memberId")
);

-- CreateTable
CREATE TABLE "TogetherOutingTask" (
    "id" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "outingId" TEXT NOT NULL,
    "creatorId" TEXT,
    "assigneeId" TEXT,
    "clientId" TEXT NOT NULL,
    "label" TEXT NOT NULL,
    "doneAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TogetherOutingTask_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TogetherRide" (
    "id" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "outingId" TEXT NOT NULL,
    "memberId" TEXT NOT NULL,
    "kind" "TogetherRideKind" NOT NULL,
    "seats" INTEGER NOT NULL DEFAULT 1,
    "location" TEXT NOT NULL,
    "note" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TogetherRide_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TogetherRideRequest" (
    "id" TEXT NOT NULL,
    "rideId" TEXT NOT NULL,
    "memberId" TEXT NOT NULL,
    "state" "TogetherRideRequestState" NOT NULL DEFAULT 'PENDING',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TogetherRideRequest_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TogetherShareItem" (
    "memberId" TEXT NOT NULL,
    "key" "TogetherShareKey" NOT NULL,
    "content" TEXT NOT NULL,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "TogetherShareItem_pkey" PRIMARY KEY ("memberId","key")
);

-- CreateTable
CREATE TABLE "TogetherNotificationPrefs" (
    "profileId" TEXT NOT NULL,
    "messages" BOOLEAN NOT NULL DEFAULT true,
    "groupMessages" BOOLEAN NOT NULL DEFAULT true,
    "invitations" BOOLEAN NOT NULL DEFAULT true,
    "outings" BOOLEAN NOT NULL DEFAULT true,
    "polls" BOOLEAN NOT NULL DEFAULT true,
    "showDetails" BOOLEAN NOT NULL DEFAULT false,
    "quietStart" TEXT,
    "quietEnd" TEXT,

    CONSTRAINT "TogetherNotificationPrefs_pkey" PRIMARY KEY ("profileId")
);

-- CreateIndex
CREATE INDEX "TogetherGroupMessage_groupId_createdAt_id_idx" ON "TogetherGroupMessage"("groupId", "createdAt", "id");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherGroupMessage_memberId_clientId_key" ON "TogetherGroupMessage"("memberId", "clientId");

-- CreateIndex
CREATE INDEX "TogetherPoll_groupId_createdAt_idx" ON "TogetherPoll"("groupId", "createdAt");

-- CreateIndex
CREATE INDEX "TogetherPoll_creatorId_idx" ON "TogetherPoll"("creatorId");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherPoll_groupId_clientId_key" ON "TogetherPoll"("groupId", "clientId");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherPoll_id_groupId_key" ON "TogetherPoll"("id", "groupId");

-- CreateIndex
CREATE INDEX "TogetherPollOption_placeId_idx" ON "TogetherPollOption"("placeId");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherPollOption_pollId_position_key" ON "TogetherPollOption"("pollId", "position");

-- CreateIndex
CREATE INDEX "TogetherPollVote_memberId_idx" ON "TogetherPollVote"("memberId");

-- CreateIndex
CREATE INDEX "TogetherOutingTask_outingId_createdAt_idx" ON "TogetherOutingTask"("outingId", "createdAt");

-- CreateIndex
CREATE INDEX "TogetherOutingTask_creatorId_idx" ON "TogetherOutingTask"("creatorId");

-- CreateIndex
CREATE INDEX "TogetherOutingTask_assigneeId_idx" ON "TogetherOutingTask"("assigneeId");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherOutingTask_outingId_clientId_key" ON "TogetherOutingTask"("outingId", "clientId");

-- CreateIndex
CREATE INDEX "TogetherRide_memberId_idx" ON "TogetherRide"("memberId");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherRide_outingId_memberId_key" ON "TogetherRide"("outingId", "memberId");

-- CreateIndex
CREATE INDEX "TogetherRideRequest_memberId_idx" ON "TogetherRideRequest"("memberId");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherRideRequest_rideId_memberId_key" ON "TogetherRideRequest"("rideId", "memberId");

-- CreateIndex
CREATE INDEX "TogetherGroupOuting_creatorId_idx" ON "TogetherGroupOuting"("creatorId");

-- CreateIndex
CREATE INDEX "TogetherGroupOuting_placeId_idx" ON "TogetherGroupOuting"("placeId");

-- AddForeignKey
ALTER TABLE "TogetherGroupOuting" ADD CONSTRAINT "TogetherGroupOuting_creatorId_fkey" FOREIGN KEY ("creatorId") REFERENCES "TogetherGroupMember"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherGroupOuting" ADD CONSTRAINT "TogetherGroupOuting_placeId_fkey" FOREIGN KEY ("placeId") REFERENCES "Place"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherGroupMessage" ADD CONSTRAINT "TogetherGroupMessage_memberId_groupId_fkey" FOREIGN KEY ("memberId", "groupId") REFERENCES "TogetherGroupMember"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherPoll" ADD CONSTRAINT "TogetherPoll_groupId_fkey" FOREIGN KEY ("groupId") REFERENCES "TogetherGroup"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherPoll" ADD CONSTRAINT "TogetherPoll_creatorId_fkey" FOREIGN KEY ("creatorId") REFERENCES "TogetherGroupMember"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherPollOption" ADD CONSTRAINT "TogetherPollOption_pollId_fkey" FOREIGN KEY ("pollId") REFERENCES "TogetherPoll"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherPollOption" ADD CONSTRAINT "TogetherPollOption_placeId_fkey" FOREIGN KEY ("placeId") REFERENCES "Place"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherPollVote" ADD CONSTRAINT "TogetherPollVote_optionId_fkey" FOREIGN KEY ("optionId") REFERENCES "TogetherPollOption"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherPollVote" ADD CONSTRAINT "TogetherPollVote_memberId_fkey" FOREIGN KEY ("memberId") REFERENCES "TogetherGroupMember"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherOutingTask" ADD CONSTRAINT "TogetherOutingTask_outingId_groupId_fkey" FOREIGN KEY ("outingId", "groupId") REFERENCES "TogetherGroupOuting"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherOutingTask" ADD CONSTRAINT "TogetherOutingTask_creatorId_fkey" FOREIGN KEY ("creatorId") REFERENCES "TogetherGroupMember"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherOutingTask" ADD CONSTRAINT "TogetherOutingTask_assigneeId_fkey" FOREIGN KEY ("assigneeId") REFERENCES "TogetherGroupMember"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherRide" ADD CONSTRAINT "TogetherRide_outingId_groupId_fkey" FOREIGN KEY ("outingId", "groupId") REFERENCES "TogetherGroupOuting"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherRide" ADD CONSTRAINT "TogetherRide_memberId_groupId_fkey" FOREIGN KEY ("memberId", "groupId") REFERENCES "TogetherGroupMember"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherRideRequest" ADD CONSTRAINT "TogetherRideRequest_rideId_fkey" FOREIGN KEY ("rideId") REFERENCES "TogetherRide"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherRideRequest" ADD CONSTRAINT "TogetherRideRequest_memberId_fkey" FOREIGN KEY ("memberId") REFERENCES "TogetherGroupMember"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherShareItem" ADD CONSTRAINT "TogetherShareItem_memberId_fkey" FOREIGN KEY ("memberId") REFERENCES "TogetherGroupMember"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherNotificationPrefs" ADD CONSTRAINT "TogetherNotificationPrefs_profileId_fkey" FOREIGN KEY ("profileId") REFERENCES "TogetherProfile"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Les conversations déjà ouvertes avant la V4 ne doivent pas apparaître comme « non lues ».
UPDATE "TogetherConnection" SET "lowReadAt" = CURRENT_TIMESTAMP, "highReadAt" = CURRENT_TIMESTAMP;
