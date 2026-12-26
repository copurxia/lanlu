import { startStack, stopStack } from './harness/stack';

export default async function globalSetup(): Promise<void> {
  try {
    await startStack();
  } catch (error) {
    console.error('[e2e-stack] setup failed:', error);
    await stopStack({ keep: process.env.E2E_KEEP_RUNTIME === '1' });
    throw error;
  }
}
