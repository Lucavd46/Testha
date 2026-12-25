import { config } from './config';
import { createApp } from './app';
import { logger } from './lib/logger';
import { prisma } from './lib/prisma';
import { scheduleRetention } from './modules/assistant/retention';
import { scheduleEvidenceRetention } from './modules/moderation/together';
import { schedulePushRetention } from './modules/push/service';

const server = createApp().listen(config.PORT, () => logger.info(`API UNLIMITED sur :${config.PORT}`));

scheduleRetention();
scheduleEvidenceRetention();
schedulePushRetention();

const shutdown = () => {
  server.close(() => prisma.$disconnect().finally(() => process.exit(0)));
};
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
