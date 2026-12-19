-- CreateEnum
CREATE TYPE "ObstacleKind" AS ENUM ('ELEVATOR_OUT_OF_ORDER', 'SIDEWALK_BLOCKED', 'WORKS', 'MISSING_RAMP', 'STEP_OR_CURB', 'STOP_INACCESSIBLE', 'OTHER');

-- CreateEnum
CREATE TYPE "ObstacleStatus" AS ENUM ('PENDING', 'PUBLISHED', 'REJECTED', 'RESOLVED');

-- AlterTable
ALTER TABLE "Conversation" ADD COLUMN     "contextEnc" TEXT;

-- CreateTable
CREATE TABLE "CultureEvent" (
    "id" TEXT NOT NULL,
    "source" TEXT NOT NULL,
    "sourceId" TEXT NOT NULL,
    "sourceUrl" TEXT,
    "license" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "description" TEXT,
    "types" TEXT[],
    "performers" TEXT[],
    "startDate" TIMESTAMP(3) NOT NULL,
    "endDate" TIMESTAMP(3),
    "allDay" BOOLEAN NOT NULL DEFAULT true,
    "venueName" TEXT,
    "street" TEXT,
    "postalCode" TEXT,
    "city" TEXT,
    "lat" DOUBLE PRECISION,
    "lon" DOUBLE PRECISION,
    "email" TEXT,
    "phone" TEXT,
    "website" TEXT,
    "bookingUrl" TEXT,
    "priceText" TEXT,
    "accessibilityText" TEXT,
    "accessibilityLabels" TEXT[],
    "sourceUpdatedAt" TIMESTAMP(3),
    "importedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "placeId" TEXT,
    "isDemo" BOOLEAN NOT NULL DEFAULT false,

    CONSTRAINT "CultureEvent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "EventFavorite" (
    "userId" TEXT NOT NULL,
    "eventId" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "EventFavorite_pkey" PRIMARY KEY ("userId","eventId")
);

-- CreateTable
CREATE TABLE "ObstacleReport" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "kind" "ObstacleKind" NOT NULL,
    "description" TEXT,
    "lat" DOUBLE PRECISION NOT NULL,
    "lon" DOUBLE PRECISION NOT NULL,
    "stopId" TEXT,
    "status" "ObstacleStatus" NOT NULL DEFAULT 'PENDING',
    "moderatorId" TEXT,
    "moderationNote" TEXT,
    "moderatedAt" TIMESTAMP(3),
    "expiresAt" TIMESTAMP(3) NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "ObstacleReport_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "CultureEvent_startDate_idx" ON "CultureEvent"("startDate");

-- CreateIndex
CREATE INDEX "CultureEvent_city_idx" ON "CultureEvent"("city");

-- CreateIndex
CREATE UNIQUE INDEX "CultureEvent_source_sourceId_key" ON "CultureEvent"("source", "sourceId");

-- CreateIndex
CREATE INDEX "ObstacleReport_status_expiresAt_idx" ON "ObstacleReport"("status", "expiresAt");

-- CreateIndex
CREATE INDEX "ObstacleReport_lat_lon_idx" ON "ObstacleReport"("lat", "lon");

-- AddForeignKey
ALTER TABLE "CultureEvent" ADD CONSTRAINT "CultureEvent_placeId_fkey" FOREIGN KEY ("placeId") REFERENCES "Place"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "EventFavorite" ADD CONSTRAINT "EventFavorite_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "EventFavorite" ADD CONSTRAINT "EventFavorite_eventId_fkey" FOREIGN KEY ("eventId") REFERENCES "CultureEvent"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ObstacleReport" ADD CONSTRAINT "ObstacleReport_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ObstacleReport" ADD CONSTRAINT "ObstacleReport_moderatorId_fkey" FOREIGN KEY ("moderatorId") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;

