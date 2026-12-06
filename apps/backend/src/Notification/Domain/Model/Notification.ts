/**
 * Notification kinds are registered by the requesting spec in `private.notification_kinds`.
 * `hosting_invitation` is a received hosting invitation (backend-hosting Requirement 7).
 */
export type NotificationKind = "hosting_invitation";
export type PushEnvironment = "sandbox" | "production";

export interface NotificationDelivery {
  readonly id: string;
  readonly token: string;
  readonly environment: PushEnvironment;
  readonly kind: NotificationKind;
  /** Lets the app compare the recipient with the signed-in user when the notification is opened. */
  readonly recipientId: string;
}
export type DeliveryOutcome = "sent" | "retry" | "invalid_token";

/**
 * Fixed bodies only: never the sender, time, place or content, because the lock screen may be
 * visible to others.
 */
export const notificationBody: Readonly<Record<NotificationKind, string>> = {
  hosting_invitation: "新しいお誘いが届きました。アプリで確認してください。",
};
export const isNotificationKind = (value: unknown): value is NotificationKind =>
  typeof value === "string" && Object.hasOwn(notificationBody, value);

export interface NotificationDeviceInput {
  readonly token: string;
  readonly environment: PushEnvironment;
  readonly enabled: boolean;
}
export interface NotificationDevice {
  readonly enabled: boolean;
}

export class NotificationInvalidError extends Error {
  constructor() { super("notification_invalid"); this.name = "NotificationInvalidError"; }
}

export const parseNotificationDeviceInput = (value: unknown): NotificationDeviceInput => {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new NotificationInvalidError();
  const row = value as Record<string, unknown>;
  if (typeof row.token !== "string" || !/^[0-9a-f]{64}$/i.test(row.token) ||
    (row.environment !== "sandbox" && row.environment !== "production") || typeof row.enabled !== "boolean") {
    throw new NotificationInvalidError();
  }
  return { token: row.token.toLowerCase(), environment: row.environment, enabled: row.enabled };
};
