-- Vague 7, espace de modération : migration additive (prise en charge d'un signalement, levée anticipée motivée).
-- AlterTable
ALTER TABLE "TogetherReport" ADD COLUMN     "claimedAt" TIMESTAMP(3),
ADD COLUMN     "claimedById" TEXT;

-- AlterTable
ALTER TABLE "TogetherSanction" ADD COLUMN     "liftReasonEnc" TEXT,
ADD COLUMN     "liftedById" TEXT;

-- AddForeignKey
ALTER TABLE "TogetherReport" ADD CONSTRAINT "TogetherReport_claimedById_fkey" FOREIGN KEY ("claimedById") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "TogetherSanction" ADD CONSTRAINT "TogetherSanction_liftedById_fkey" FOREIGN KEY ("liftedById") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;

