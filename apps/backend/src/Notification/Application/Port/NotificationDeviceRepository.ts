import type { NotificationDevice, NotificationDeviceInput } from "../../Domain/Model/Notification";

/** The owner is always the access token's user; the API never accepts an owner ID. */
export interface NotificationDeviceRepository {
  put(actorId: string, accessToken: string, input: NotificationDeviceInput): Promise<NotificationDevice>;
}
