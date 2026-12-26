-- Vague 8 : relecture des textes de lieux, prise en charge de toutes les files, présence visible sur accord.

-- Texte libre visible des autres seulement après relecture. Les textes déjà en base passent aussi « à relire » :
-- ils restent visibles par leur auteur, et la note ou le type de signalement ne changent pas.
CREATE TYPE "PlaceTextStatus" AS ENUM ('PENDING', 'APPROVED', 'REJECTED');
ALTER TABLE "Review" ADD COLUMN "commentStatus" "PlaceTextStatus" NOT NULL DEFAULT 'PENDING';
ALTER TABLE "Review" ADD COLUMN "commentReason" TEXT;
ALTER TABLE "Review" ADD COLUMN "commentModeratedAt" TIMESTAMP(3);
ALTER TABLE "Review" ADD COLUMN "commentModeratorId" TEXT;
ALTER TABLE "Report" ADD COLUMN "descriptionStatus" "PlaceTextStatus" NOT NULL DEFAULT 'PENDING';
ALTER TABLE "Report" ADD COLUMN "descriptionReason" TEXT;
ALTER TABLE "Report" ADD COLUMN "descriptionModeratedAt" TIMESTAMP(3);
ALTER TABLE "Report" ADD COLUMN "descriptionModeratorId" TEXT;
ALTER TABLE "Review" ADD CONSTRAINT "Review_commentModeratorId_fkey" FOREIGN KEY ("commentModeratorId") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;
ALTER TABLE "Report" ADD CONSTRAINT "Report_descriptionModeratorId_fkey" FOREIGN KEY ("descriptionModeratorId") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;
CREATE INDEX "Review_commentStatus_createdAt_idx" ON "Review"("commentStatus", "createdAt");
CREATE INDEX "Report_descriptionStatus_createdAt_idx" ON "Report"("descriptionStatus", "createdAt");

-- Prise en charge (30 minutes) des files autres que les signalements Together, qui ont déjà la leur.
CREATE TYPE "ModerationQueue" AS ENUM ('APPEAL', 'CONTRIBUTION', 'PLACE_REPORT', 'OBSTACLE', 'PLACE_TEXT');
CREATE TABLE "ModerationClaim" (
    "queue" "ModerationQueue" NOT NULL,
    "targetId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "claimedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "ModerationClaim_pkey" PRIMARY KEY ("queue", "targetId")
);
CREATE INDEX "ModerationClaim_userId_idx" ON "ModerationClaim"("userId");
ALTER TABLE "ModerationClaim" ADD CONSTRAINT "ModerationClaim_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Montrer mon pseudo parmi les personnes qui viennent : désactivé tant que la personne ne l'a pas choisi.
ALTER TABLE "TogetherGroupMember" ADD COLUMN "showRsvp" BOOLEAN NOT NULL DEFAULT false;
