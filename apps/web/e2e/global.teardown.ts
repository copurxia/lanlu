import { stopStack } from './harness/stack';

export default async function globalTeardown(): Promise<void> {
  await stopStack({ keep: process.env.E2E_KEEP_RUNTIME === '1' });
}
