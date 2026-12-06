/** `invitation` is a manual hosting invitation received (backend-hosting Requirement 7). */
export type NotificationKind = "proposal" | "confirmed" | "cancelled" | "invitation";
export interface NotificationDelivery {
  readonly id: string;
  readonly token: string;
  readonly environment: "sandbox" | "production";
  readonly kind: NotificationKind;
}
export type DeliveryOutcome = "sent" | "retry" | "invalid_token";
