-- CreateTable
CREATE TABLE "TogetherLedger" (
    "outingId" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "content" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "TogetherLedger_pkey" PRIMARY KEY ("outingId")
);

-- CreateTable
CREATE TABLE "TogetherCostPrivate" (
    "outingId" TEXT NOT NULL,
    "memberId" TEXT NOT NULL,
    "groupId" TEXT NOT NULL,
    "content" JSONB NOT NULL,

    CONSTRAINT "TogetherCostPrivate_pkey" PRIMARY KEY ("outingId","memberId")
);

-- CreateIndex
CREATE INDEX "TogetherLedger_groupId_idx" ON "TogetherLedger"("groupId");

-- CreateIndex
CREATE UNIQUE INDEX "TogetherLedger_outingId_groupId_key" ON "TogetherLedger"("outingId", "groupId");

-- CreateIndex
CREATE INDEX "TogetherCostPrivate_memberId_groupId_idx" ON "TogetherCostPrivate"("memberId", "groupId");

-- AddForeignKey
ALTER TABLE "TogetherLedger" ADD CONSTRAINT "TogetherLedger_outingId_groupId_fkey" FOREIGN KEY ("outingId", "groupId") REFERENCES "TogetherGroupOuting"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherCostPrivate" ADD CONSTRAINT "TogetherCostPrivate_outingId_groupId_fkey" FOREIGN KEY ("outingId", "groupId") REFERENCES "TogetherGroupOuting"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherCostPrivate" ADD CONSTRAINT "TogetherCostPrivate_memberId_groupId_fkey" FOREIGN KEY ("memberId", "groupId") REFERENCES "TogetherGroupMember"("id", "groupId") ON DELETE CASCADE ON UPDATE CASCADE;

