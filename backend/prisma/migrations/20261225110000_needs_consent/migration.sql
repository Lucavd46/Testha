-- Accord explicite pour les informations liées au handicap : migration additive (aucune suppression).
-- Les comptes existants n'ont pas donné cet accord : il leur est demandé à la prochaine modification de leurs besoins.
ALTER TABLE "Profile" ADD COLUMN     "needsConsentAt" TIMESTAMP(3),
ADD COLUMN     "needsConsentVersion" TEXT,
ADD COLUMN     "needsConsentWithdrawnAt" TIMESTAMP(3);
