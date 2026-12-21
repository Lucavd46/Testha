-- AlterTable
ALTER TABLE "Place" ADD COLUMN     "importedAt" TIMESTAMP(3),
ADD COLUMN     "photoCredit" JSONB,
ADD COLUMN     "sourceUpdatedAt" TIMESTAMP(3),
ADD COLUMN     "sourceUrl" TEXT;

-- CreateTable
CREATE TABLE "AttributeChange" (
    "id" TEXT NOT NULL,
    "placeId" TEXT NOT NULL,
    "key" "AccessKey" NOT NULL,
    "oldValue" TEXT,
    "newValue" TEXT,
    "oldStatus" "InfoStatus",
    "newStatus" "InfoStatus",
    "cause" TEXT NOT NULL,
    "changedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AttributeChange_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "AttributeChange_placeId_key_changedAt_idx" ON "AttributeChange"("placeId", "key", "changedAt");

-- AddForeignKey
ALTER TABLE "AttributeChange" ADD CONSTRAINT "AttributeChange_placeId_fkey" FOREIGN KEY ("placeId") REFERENCES "Place"("id") ON DELETE CASCADE ON UPDATE CASCADE;

