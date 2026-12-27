-- F9 : questions posées à un lieu et réponses notées, privées. Aucune donnée existante n'est modifiée.
CREATE TYPE "VenueAnswerState" AS ENUM ('ASKED', 'ANSWERED');
CREATE TYPE "VenueAnswerScope" AS ENUM ('OUTING', 'PLACE');
CREATE TABLE "VenueAnswer" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "placeKey" TEXT NOT NULL,
    "scope" "VenueAnswerScope" NOT NULL DEFAULT 'OUTING',
    "outingDay" TEXT,
    "state" "VenueAnswerState" NOT NULL DEFAULT 'ANSWERED',
    "content" JSONB NOT NULL,
    "answeredOn" TEXT,
    "validUntil" TIMESTAMP(3),
    "remindAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "VenueAnswer_pkey" PRIMARY KEY ("id")
);
CREATE INDEX "VenueAnswer_userId_placeKey_idx" ON "VenueAnswer"("userId", "placeKey");
ALTER TABLE "VenueAnswer" ADD CONSTRAINT "VenueAnswer_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
