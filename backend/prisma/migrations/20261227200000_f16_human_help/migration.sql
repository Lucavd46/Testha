-- F16 : aide humaine. Tables nouvelles seulement.
-- CreateEnum
CREATE TYPE "HelpMode" AS ENUM ('NOTED', 'ASKED');

-- CreateEnum
CREATE TYPE "HelpAskState" AS ENUM ('PENDING', 'ACCEPTED', 'DECLINED', 'PROPOSED', 'QUIT', 'TAKEN');

-- CreateTable
CREATE TABLE "HelpNeed" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "clientId" TEXT NOT NULL,
    "mode" "HelpMode" NOT NULL,
    "title" TEXT,
    "note" TEXT,
    "helperId" TEXT,
    "planId" TEXT,
    "freq" "RecurrenceFreq",
    "interval" INTEGER NOT NULL DEFAULT 1,
    "byWeekday" INTEGER[] DEFAULT ARRAY[]::INTEGER[],
    "byMonthDay" INTEGER,
    "startsOn" TEXT NOT NULL,
    "endsOn" TEXT,
    "windowStart" TEXT NOT NULL,
    "windowEnd" TEXT NOT NULL,
    "durationMinutes" INTEGER NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "HelpNeed_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "HelpDay" (
    "id" TEXT NOT NULL,
    "needId" TEXT NOT NULL,
    "date" TEXT NOT NULL,
    "skipped" BOOLEAN NOT NULL DEFAULT false,
    "startAt" TIMESTAMP(3),
    "endAt" TIMESTAMP(3),
    "released" BOOLEAN NOT NULL DEFAULT false,
    "quit" BOOLEAN NOT NULL DEFAULT false,
    "helperId" TEXT,

    CONSTRAINT "HelpDay_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "HelpAsk" (
    "id" TEXT NOT NULL,
    "needId" TEXT NOT NULL,
    "connectionId" TEXT NOT NULL,
    "profileId" TEXT NOT NULL,
    "date" TEXT,
    "state" "HelpAskState" NOT NULL DEFAULT 'PENDING',
    "replyBy" TIMESTAMP(3) NOT NULL,
    "startTime" TEXT,
    "startAt" TIMESTAMP(3),
    "sentAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "answeredAt" TIMESTAMP(3),
    "ownerSeenAt" TIMESTAMP(3),
    "changedAt" TIMESTAMP(3),
    "helperSeenAt" TIMESTAMP(3),

    CONSTRAINT "HelpAsk_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "HelpNeed_userId_clientId_key" ON "HelpNeed"("userId", "clientId");

-- CreateIndex
CREATE UNIQUE INDEX "HelpDay_needId_date_key" ON "HelpDay"("needId", "date");

-- CreateIndex
CREATE INDEX "HelpAsk_needId_idx" ON "HelpAsk"("needId");

-- CreateIndex
CREATE INDEX "HelpAsk_profileId_state_idx" ON "HelpAsk"("profileId", "state");

-- CreateIndex
CREATE INDEX "HelpAsk_connectionId_idx" ON "HelpAsk"("connectionId");

-- AddForeignKey
ALTER TABLE "HelpNeed" ADD CONSTRAINT "HelpNeed_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HelpNeed" ADD CONSTRAINT "HelpNeed_helperId_fkey" FOREIGN KEY ("helperId") REFERENCES "Helper"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HelpNeed" ADD CONSTRAINT "HelpNeed_planId_fkey" FOREIGN KEY ("planId") REFERENCES "Plan"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HelpDay" ADD CONSTRAINT "HelpDay_needId_fkey" FOREIGN KEY ("needId") REFERENCES "HelpNeed"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HelpDay" ADD CONSTRAINT "HelpDay_helperId_fkey" FOREIGN KEY ("helperId") REFERENCES "Helper"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HelpAsk" ADD CONSTRAINT "HelpAsk_needId_fkey" FOREIGN KEY ("needId") REFERENCES "HelpNeed"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HelpAsk" ADD CONSTRAINT "HelpAsk_connectionId_fkey" FOREIGN KEY ("connectionId") REFERENCES "TogetherConnection"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HelpAsk" ADD CONSTRAINT "HelpAsk_profileId_fkey" FOREIGN KEY ("profileId") REFERENCES "TogetherProfile"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Une seule affectation par place, même si deux personnes acceptent au même instant.
CREATE UNIQUE INDEX "HelpAsk_one_accepted" ON "HelpAsk"("needId", COALESCE("date", '')) WHERE "state" = 'ACCEPTED';
-- Une seule demande par personne et par place.
CREATE UNIQUE INDEX "HelpAsk_one_per_person" ON "HelpAsk"("needId", "profileId", COALESCE("date", ''));
