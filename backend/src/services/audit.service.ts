import type { Prisma } from '@prisma/client';
import { db, type Tx } from '../config/db';
import type { RequestMeta } from '../types/context';

interface AuditEvent {
  userId?: string;
  action: string;
  entity?: string;
  entityId?: string;
  outcome?: 'SUCCESS' | 'FAILURE';
  /** Must never contain credentials, tokens or full account numbers. */
  metadata?: Prisma.InputJsonObject;
  meta?: RequestMeta;
}

export async function audit(event: AuditEvent, client: Tx = db): Promise<void> {
  const { meta, ...data } = event;
  await client.auditLog.create({ data: { ...data, ipAddress: meta?.ip, requestId: meta?.requestId } });
}
