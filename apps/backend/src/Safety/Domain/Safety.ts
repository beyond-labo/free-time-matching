export const reportReasons = ["spam", "harassment", "other"] as const;
export type ReportReason = (typeof reportReasons)[number];

export interface BlockInput { readonly userId: string; readonly operationId: string }
export interface ReportInput {
  readonly userId: string;
  readonly reason: ReportReason;
  readonly hostingId?: string;
  readonly operationId: string;
}
/** Only what the blocker needs to recognise the person: never when the block was made (4.1). */
export interface BlockedPerson { readonly userId: string; readonly nickname: string; readonly iconKey: string }

export class SafetyInvalidError extends Error {
  constructor() { super("safety_invalid"); this.name = "SafetyInvalidError"; }
}
/** One error for self, no contact, unknown person, nothing to unblock and reports out of scope (1.3, 4.4, 5.6). */
export class SafetyUnavailableError extends Error {
  constructor() { super("safety_unavailable"); this.name = "SafetyUnavailableError"; }
}
export class SafetyConflictError extends Error {
  constructor() { super("safety_conflict"); this.name = "SafetyConflictError"; }
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (value: unknown): value is string => typeof value === "string" && uuidPattern.test(value);

const record = (value: unknown): Record<string, unknown> => {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new SafetyInvalidError();
  return value as Record<string, unknown>;
};
const uuid = (value: unknown): string => {
  if (!isUuid(value)) throw new SafetyInvalidError();
  return value.toLowerCase();
};

export const parseBlockInput = (body: unknown): BlockInput => {
  const value = record(body);
  return { userId: uuid(value.userId), operationId: uuid(value.operationId) };
};

export const parseUnblockInput = (userId: string, body: unknown): BlockInput =>
  ({ userId: uuid(userId), operationId: uuid(record(body).operationId) });

export const parseReportInput = (body: unknown): ReportInput => {
  const value = record(body);
  if (typeof value.reason !== "string" || !(reportReasons as readonly string[]).includes(value.reason)) {
    throw new SafetyInvalidError();
  }
  const hostingId = value.hostingId === undefined || value.hostingId === null ? undefined : uuid(value.hostingId);
  return {
    userId: uuid(value.userId),
    reason: value.reason as ReportReason,
    ...(hostingId ? { hostingId } : {}),
    operationId: uuid(value.operationId),
  };
};
