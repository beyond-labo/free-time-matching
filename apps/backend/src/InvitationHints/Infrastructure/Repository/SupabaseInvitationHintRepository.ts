import type { InvitationHintRepository } from "../../Application/Port/InvitationHintRepository";
import type { InvitationHint, InvitationHintSnapshot } from "../../Domain/InvitationHint";
import { AccountDeletionInProgressError } from "../../../User/Application/Port/ProfileRepository";
import { SupabaseRequestError, supabaseFetch, type SupabaseRestConfiguration } from "../../../Shared/Infrastructure/SupabaseRestClient";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export class SupabaseInvitationHintRepository implements InvitationHintRepository {
  constructor(private readonly configuration: SupabaseRestConfiguration) {}

  async load(_actorId: string, accessToken: string): Promise<InvitationHintSnapshot> {
    const value = await this.call("invitation_hints", accessToken);
    const acknowledged = field(value, "acknowledged");
    const hints = field(value, "hints");
    if (typeof acknowledged !== "boolean" || !Array.isArray(hints)) throw new Error("invalid_invitation_hints");
    // Copy only the documented fields, so nothing else the database returns can reach the client.
    return { acknowledged, hints: hints.map(parseHint) };
  }

  async acknowledge(_actorId: string, accessToken: string): Promise<{ acknowledged: true }> {
    const value = await this.call("availability_meaning_acknowledge", accessToken);
    if (field(value, "acknowledged") !== true) throw new Error("invalid_invitation_hints");
    return { acknowledged: true };
  }

  private async call(name: string, accessToken: string): Promise<unknown> {
    try {
      const response = await supabaseFetch(this.configuration, `/rest/v1/rpc/${name}`, { method: "POST", body: "{}" }, accessToken);
      return await response.json();
    } catch (error) {
      if (error instanceof SupabaseRequestError && databaseMessage(error.responseBody) === "account_deletion_in_progress") {
        throw new AccountDeletionInProgressError();
      }
      throw error;
    }
  }
}

const parseHint = (value: unknown): InvitationHint => {
  const friend = field(value, "friend");
  const id = field(friend, "id");
  const nickname = field(friend, "nickname");
  const iconKey = field(friend, "iconKey");
  const start = field(value, "start");
  const end = field(value, "end");
  if (typeof id !== "string" || !uuidPattern.test(id) || typeof nickname !== "string" || typeof iconKey !== "string"
    || !isInstant(start) || !isInstant(end) || Date.parse(start) >= Date.parse(end)) {
    throw new Error("invalid_invitation_hints");
  }
  return { friend: { id, nickname, iconKey }, start: new Date(start).toISOString(), end: new Date(end).toISOString() };
};

const isInstant = (value: unknown): value is string => typeof value === "string" && Number.isFinite(Date.parse(value));

const field = (value: unknown, key: string): unknown =>
  value && typeof value === "object" && !Array.isArray(value) ? (value as Record<string, unknown>)[key] : undefined;

const databaseMessage = (body: string): string | undefined => {
  try {
    const value = JSON.parse(body) as { message?: unknown };
    return typeof value.message === "string" ? value.message : undefined;
  } catch { return undefined; }
};
