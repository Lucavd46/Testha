-- F12 : trouver une sortie qui rentre dans la journée.
ALTER TABLE "Place" ADD COLUMN "openingHours" TEXT;

CREATE TABLE "IdeaNote" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "ref" TEXT NOT NULL,
    "content" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "IdeaNote_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "IdeaNote_userId_ref_key" ON "IdeaNote"("userId", "ref");
ALTER TABLE "IdeaNote" ADD CONSTRAINT "IdeaNote_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
