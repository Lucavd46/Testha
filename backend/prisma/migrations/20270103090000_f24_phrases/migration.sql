-- CreateTable
CREATE TABLE "PhraseBoard" (
    "userId" TEXT NOT NULL,
    "content" JSONB NOT NULL,
    "version" INTEGER NOT NULL DEFAULT 1,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "PhraseBoard_pkey" PRIMARY KEY ("userId")
);

-- AddForeignKey
ALTER TABLE "PhraseBoard" ADD CONSTRAINT "PhraseBoard_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

