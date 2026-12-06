import type { NotificationDeviceRepository } from "../../Application/Port/NotificationDeviceRepository";
import { NotificationInvalidError, type NotificationDevice, type NotificationDeviceInput } from "../../Domain/Model/Notification";
import { AccountDeletionInProgressError } from "../../../User/Application/Port/ProfileRepository";
import { SupabaseRequestError, supabaseFetch, type SupabaseRestConfiguration } from "../../../Shared/Infrastructure/SupabaseRestClient";

export class SupabaseNotificationDeviceRepository implements NotificationDeviceRepository {
  constructor(private readonly configuration: SupabaseRestConfiguration) {}

  async put(_actorId: string, accessToken: string, input: NotificationDeviceInput): Promise<NotificationDevice> {
    let value: unknown;
    try {
      const response = await supabaseFetch(this.configuration, "/rest/v1/rpc/notification_device", {
        method: "POST",
        body: JSON.stringify({ p_token: input.token, p_environment: input.environment, p_enabled: input.enabled }),
      }, accessToken);
      value = await response.json();
    } catch (error) {
      if (error instanceof SupabaseRequestError) {
        const message = databaseMessage(error.responseBody);
        if (message === "account_deletion_in_progress") throw new AccountDeletionInProgressError();
        if (message === "notification_invalid") throw new NotificationInvalidError();
      }
      throw error;
    }
    if (!value || typeof value !== "object" || Array.isArray(value) ||
      typeof (value as Record<string, unknown>).enabled !== "boolean") {
      throw new Error("invalid_notification_device");
    }
    return { enabled: (value as { enabled: boolean }).enabled };
  }
}

const databaseMessage = (body: string): string | undefined => {
  try {
    const value = JSON.parse(body) as { message?: unknown };
    return typeof value.message === "string" ? value.message : undefined;
  } catch { return undefined; }
};
