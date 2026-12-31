-- Vague 8 : solution de repli choisie pour un plan existant. Le plan remplacé n'est retiré qu'à la validation du nouveau.
ALTER TABLE "Plan" ADD COLUMN "replacesId" TEXT;
CREATE INDEX "Plan_replacesId_idx" ON "Plan"("replacesId");
ALTER TABLE "Plan" ADD CONSTRAINT "Plan_replacesId_fkey" FOREIGN KEY ("replacesId") REFERENCES "Plan"("id") ON DELETE SET NULL ON UPDATE CASCADE;
