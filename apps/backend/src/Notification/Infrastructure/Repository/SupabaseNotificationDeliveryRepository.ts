import type { NotificationDeliveryRepository } from "../../Application/Port/NotificationDeliveryPort";
import { isNotificationKind, type DeliveryOutcome, type NotificationDelivery } from "../../Domain/Model/Notification";
import { supabaseFetch } from "../../../Shared/Infrastructure/SupabaseRestClient";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export class SupabaseNotificationDeliveryRepository implements NotificationDeliveryRepository {
  constructor(private readonly url: string, private readonly secret: string) {}

  async claim(): Promise<readonly NotificationDelivery[]> {
    const response = await this.rpc("notification_delivery_claim", {});
    const value: unknown = await response.json();
    if (!Array.isArray(value) || value.length > 50) throw new Error("invalid_notification_delivery");
    // An unknown kind means the database registered a kind before this Worker learned its body.
    // The whole batch stays leased and is retried after the lease, so nothing is sent or lost.
    return value.map((row: unknown): NotificationDelivery => {
      if (typeof row !== "object" || row === null || Array.isArray(row)) throw new Error("invalid_notification_delivery");
      const item = row as Record<string, unknown>;
      if (typeof item.id !== "string" || !uuidPattern.test(item.id) ||
          typeof item.token !== "string" || !/^[0-9a-f]{64}$/i.test(item.token) ||
          (item.environment !== "sandbox" && item.environment !== "production") ||
          !isNotificationKind(item.kind) ||
          typeof item.recipientId !== "string" || !uuidPattern.test(item.recipientId)) {
        throw new Error("invalid_notification_delivery");
      }
      return { id: item.id, token: item.token, environment: item.environment, kind: item.kind, recipientId: item.recipientId };
    });
  }

  async finish(id: string, outcome: DeliveryOutcome): Promise<void> {
    await this.rpc("notification_delivery_finish", { p_id: id, p_outcome: outcome });
  }

  private rpc(name: string, body: Record<string, unknown>): Promise<Response> {
    return supabaseFetch({ url: this.url, apiKey: this.secret }, `/rest/v1/rpc/${name}`,
      { method: "POST", body: JSON.stringify(body) });
  }
}
