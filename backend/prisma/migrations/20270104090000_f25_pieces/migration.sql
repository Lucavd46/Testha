-- CreateTable
CREATE TABLE "AdminPiece" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "category" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "AdminPiece_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "AdminPieceVersion" (
    "id" TEXT NOT NULL,
    "pieceId" TEXT NOT NULL,
    "number" INTEGER NOT NULL,
    "issuedOn" TEXT,
    "validUntil" TEXT,
    "name" TEXT,
    "mime" TEXT,
    "size" INTEGER,
    "copyRemovedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AdminPieceVersion_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "AdminCasePiece" (
    "id" TEXT NOT NULL,
    "caseId" TEXT NOT NULL,
    "slot" TEXT NOT NULL,
    "pieceId" TEXT NOT NULL,

    CONSTRAINT "AdminCasePiece_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "AdminCaseItem" (
    "id" TEXT NOT NULL,
    "caseId" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "label" TEXT NOT NULL,
    "doneAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AdminCaseItem_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "AdminDeposit" (
    "id" TEXT NOT NULL,
    "caseId" TEXT NOT NULL,
    "on" TEXT NOT NULL,
    "how" TEXT NOT NULL,
    "content" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AdminDeposit_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "AdminPiece_userId_idx" ON "AdminPiece"("userId");

-- CreateIndex
CREATE UNIQUE INDEX "AdminPieceVersion_pieceId_number_key" ON "AdminPieceVersion"("pieceId", "number");

-- CreateIndex
CREATE INDEX "AdminCasePiece_pieceId_idx" ON "AdminCasePiece"("pieceId");

-- CreateIndex
CREATE UNIQUE INDEX "AdminCasePiece_caseId_slot_key" ON "AdminCasePiece"("caseId", "slot");

-- CreateIndex
CREATE INDEX "AdminCaseItem_caseId_idx" ON "AdminCaseItem"("caseId");

-- CreateIndex
CREATE INDEX "AdminDeposit_caseId_idx" ON "AdminDeposit"("caseId");

-- AddForeignKey
ALTER TABLE "AdminPiece" ADD CONSTRAINT "AdminPiece_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "AdminPieceVersion" ADD CONSTRAINT "AdminPieceVersion_pieceId_fkey" FOREIGN KEY ("pieceId") REFERENCES "AdminPiece"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "AdminCasePiece" ADD CONSTRAINT "AdminCasePiece_caseId_fkey" FOREIGN KEY ("caseId") REFERENCES "AdminCase"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "AdminCasePiece" ADD CONSTRAINT "AdminCasePiece_pieceId_fkey" FOREIGN KEY ("pieceId") REFERENCES "AdminPiece"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "AdminCaseItem" ADD CONSTRAINT "AdminCaseItem_caseId_fkey" FOREIGN KEY ("caseId") REFERENCES "AdminCase"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "AdminDeposit" ADD CONSTRAINT "AdminDeposit_caseId_fkey" FOREIGN KEY ("caseId") REFERENCES "AdminCase"("id") ON DELETE CASCADE ON UPDATE CASCADE;

