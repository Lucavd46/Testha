-- CreateEnum
CREATE TYPE "AdminKind" AS ENUM ('MDPH', 'AAH', 'PCH', 'RQTH', 'CMI', 'OTHER');

-- CreateEnum
CREATE TYPE "AdminStatus" AS ENUM ('TO_PREPARE', 'SUBMITTED', 'IN_REVIEW', 'DECIDED', 'APPEAL', 'CLOSED');

-- CreateTable
CREATE TABLE "AdminCase" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "kind" "AdminKind" NOT NULL,
    "title" TEXT NOT NULL,
    "status" "AdminStatus" NOT NULL DEFAULT 'TO_PREPARE',
    "organism" TEXT,
    "reference" TEXT,
    "notes" TEXT,
    "submittedOn" TEXT,
    "decidedOn" TEXT,
    "rightsEndOn" TEXT,
    "checklist" JSONB NOT NULL DEFAULT '{}',
    "isDemo" BOOLEAN NOT NULL DEFAULT false,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "AdminCase_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "AdminDeadline" (
    "id" TEXT NOT NULL,
    "caseId" TEXT NOT NULL,
    "label" TEXT NOT NULL,
    "dueOn" TEXT NOT NULL,
    "remindDays" INTEGER[] DEFAULT ARRAY[7, 1]::INTEGER[],
    "auto" BOOLEAN NOT NULL DEFAULT false,
    "autoKey" TEXT,
    "doneAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AdminDeadline_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "AdminHistory" (
    "id" TEXT NOT NULL,
    "caseId" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "note" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AdminHistory_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CopilotSettings" (
    "userId" TEXT NOT NULL,
    "permissions" JSONB NOT NULL DEFAULT '{}',
    "memoryOn" BOOLEAN NOT NULL DEFAULT true,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "CopilotSettings_pkey" PRIMARY KEY ("userId")
);

-- CreateTable
CREATE TABLE "CopilotMemory" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "content" TEXT NOT NULL,
    "kind" TEXT NOT NULL DEFAULT 'PREFERENCE',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CopilotMemory_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "AdminCase_userId_idx" ON "AdminCase"("userId");

-- CreateIndex
CREATE INDEX "AdminDeadline_dueOn_idx" ON "AdminDeadline"("dueOn");

-- CreateIndex
CREATE UNIQUE INDEX "AdminDeadline_caseId_autoKey_key" ON "AdminDeadline"("caseId", "autoKey");

-- CreateIndex
CREATE INDEX "AdminHistory_caseId_createdAt_idx" ON "AdminHistory"("caseId", "createdAt");

-- CreateIndex
CREATE INDEX "CopilotMemory_userId_idx" ON "CopilotMemory"("userId");

-- AddForeignKey
ALTER TABLE "AdminCase" ADD CONSTRAINT "AdminCase_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "AdminDeadline" ADD CONSTRAINT "AdminDeadline_caseId_fkey" FOREIGN KEY ("caseId") REFERENCES "AdminCase"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "AdminHistory" ADD CONSTRAINT "AdminHistory_caseId_fkey" FOREIGN KEY ("caseId") REFERENCES "AdminCase"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CopilotSettings" ADD CONSTRAINT "CopilotSettings_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CopilotMemory" ADD CONSTRAINT "CopilotMemory_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

