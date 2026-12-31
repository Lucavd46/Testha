-- CreateTable
CREATE TABLE "RequestFile" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "clientId" TEXT NOT NULL,
    "planId" TEXT,
    "tripId" TEXT,
    "itemId" TEXT,
    "title" TEXT NOT NULL,
    "content" JSONB NOT NULL,
    "followUpOn" TEXT,
    "version" INTEGER NOT NULL DEFAULT 1,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "RequestFile_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "RequestFile_userId_followUpOn_idx" ON "RequestFile"("userId", "followUpOn");

-- CreateIndex
CREATE UNIQUE INDEX "RequestFile_userId_clientId_key" ON "RequestFile"("userId", "clientId");

-- AddForeignKey
ALTER TABLE "RequestFile" ADD CONSTRAINT "RequestFile_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

