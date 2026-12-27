-- F13 : modifier un plan pas à pas. Une modification en préparation ne touche ni au plan, ni au planning.
ALTER TABLE "Plan" ADD COLUMN "locks" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[];

CREATE TYPE "PlanEditStatus" AS ENUM ('OPEN', 'APPLIED');
CREATE TABLE "PlanEdit" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "planId" TEXT NOT NULL,
    "status" "PlanEditStatus" NOT NULL DEFAULT 'OPEN',
    "revision" INTEGER NOT NULL DEFAULT 1,
    "baseVersion" TEXT NOT NULL,
    "content" JSONB NOT NULL,
    "resultPlanId" TEXT,
    "resultVersion" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "PlanEdit_pkey" PRIMARY KEY ("id")
);
CREATE INDEX "PlanEdit_userId_updatedAt_idx" ON "PlanEdit"("userId", "updatedAt");
CREATE INDEX "PlanEdit_planId_idx" ON "PlanEdit"("planId");
CREATE INDEX "PlanEdit_resultPlanId_idx" ON "PlanEdit"("resultPlanId");
-- Une seule modification en préparation par plan, même si deux demandes arrivent ensemble.
CREATE UNIQUE INDEX "PlanEdit_open_key" ON "PlanEdit"("planId") WHERE "status" = 'OPEN';
ALTER TABLE "PlanEdit" ADD CONSTRAINT "PlanEdit_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "PlanEdit" ADD CONSTRAINT "PlanEdit_planId_fkey" FOREIGN KEY ("planId") REFERENCES "Plan"("id") ON DELETE CASCADE ON UPDATE CASCADE;
