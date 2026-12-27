-- CreateTable
CREATE TABLE "TogetherConsult" (
    "id" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "creatorId" TEXT,
    "clientId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "status" "TogetherMeetStatus" NOT NULL DEFAULT 'OPEN',
    "fromDay" TEXT NOT NULL,
    "toDay" TEXT NOT NULL,
    "timeZone" TEXT NOT NULL,
    "durationMin" INTEGER NOT NULL,
    "optionalIds" TEXT[],
    "outingId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TogetherConsult_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "TogetherConsultAnswer" (
    "consultId" TEXT NOT NULL,
    "memberId" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "declined" BOOLEAN NOT NULL DEFAULT false,
    "content" JSONB,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "TogetherConsultAnswer_pkey" PRIMARY KEY ("consultId","memberId")
);

-- CreateIndex
CREATE UNIQUE INDEX "TogetherConsult_outingId_key" ON "TogetherConsult"("outingId");

-- CreateIndex
CREATE INDEX "TogetherConsult_groupId_createdAt_idx" ON "TogetherConsult"("groupId", "createdAt");

-- CreateIndex
CREATE INDEX "TogetherConsult_creatorId_idx" ON "TogetherConsult"("creatorId");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherConsult_groupId_clientId_key" ON "TogetherConsult"("groupId", "clientId");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherConsult_id_groupId_key" ON "TogetherConsult"("id", "groupId");

-- CreateIndex
CREATE INDEX "TogetherConsultAnswer_memberId_groupId_idx" ON "TogetherConsultAnswer"("memberId", "groupId");

-- AddForeignKey
ALTER TABLE "TogetherConsult" ADD CONSTRAINT "TogetherConsult_groupId_fkey" FOREIGN KEY ("groupId") REFERENCES "TogetherGroup"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherConsult" ADD CONSTRAINT "TogetherConsult_creatorId_fkey" FOREIGN KEY ("creatorId") REFERENCES "TogetherGroupMember"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherConsult" ADD CONSTRAINT "TogetherConsult_outingId_fkey" FOREIGN KEY ("outingId") REFERENCES "TogetherGroupOuting"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherConsultAnswer" ADD CONSTRAINT "TogetherConsultAnswer_consultId_groupId_fkey" FOREIGN KEY ("consultId", "groupId") REFERENCES "TogetherConsult"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherConsultAnswer" ADD CONSTRAINT "TogetherConsultAnswer_memberId_groupId_fkey" FOREIGN KEY ("memberId", "groupId") REFERENCES "TogetherGroupMember"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;

