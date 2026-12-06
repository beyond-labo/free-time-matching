import type { SafetyRepository } from "../../Application/Port/SafetyRepository";
import {
  SafetyConflictError,
  SafetyInvalidError,
  SafetyUnavailableError,
  isUuid,
  type BlockInput,
  type BlockedPerson,
  type ReportInput,
} from "../../Domain/Safety";
import { AccountDeletionInProgressError } from "../../../User/Application/Port/ProfileRepository";
import { SupabaseRequestError, supabaseFetch, type SupabaseRestConfiguration } from "../../../Shared/Infrastructure/SupabaseRestClient";

export class SupabaseSafetyRepository implements SafetyRepository {
  constructor(private readonly configuration: SupabaseRestConfiguration) {}

  async block(_actorId: string, accessToken: string, input: BlockInput): Promise<{ blocked: true }> {
    const value = await this.call("safety_block", { p_target: input.userId, p_operation_id: input.operationId }, accessToken);
    if (field(value, "blocked") !== true) throw new Error("invalid_safety_response");
    return { blocked: true };
  }

  async unblock(_actorId: string, accessToken: string, input: BlockInput): Promise<{ blocked: false }> {
    const value = await this.call("safety_unblock", { p_target: input.userId, p_operation_id: input.operationId }, accessToken);
    if (field(value, "blocked") !== false) throw new Error("invalid_safety_response");
    return { blocked: false };
  }

  async list(_actorId: string, accessToken: string): Promise<readonly BlockedPerson[]> {
    const value = await this.call("safety_blocks", {}, accessToken);
    if (!Array.isArray(value)) throw new Error("invalid_safety_response");
    return value.map((item) => {
      const userId = field(item, "userId");
      const nickname = field(item, "nickname");
      const iconKey = field(item, "iconKey");
      if (!isUuid(userId) || typeof nickname !== "string" || typeof iconKey !== "string") {
        throw new Error("invalid_safety_response");
      }
      return { userId, nickname, iconKey };
    });
  }

  async report(_actorId: string, accessToken: string, input: ReportInput): Promise<{ reported: true }> {
    const value = await this.call("safety_report", {
      p_target: input.userId,
      p_reason: input.reason,
      p_hosting_id: input.hostingId ?? null,
      p_operation_id: input.operationId,
    }, accessToken);
    if (field(value, "reported") !== true) throw new Error("invalid_safety_response");
    return { reported: true };
  }

  private async call(name: string, body: Record<string, unknown>, accessToken: string): Promise<unknown> {
    try {
      const response = await supabaseFetch(this.configuration, `/rest/v1/rpc/${name}`, {
        method: "POST",
        body: JSON.stringify(body),
      }, accessToken);
      return await response.json();
    } catch (error) {
      if (error instanceof SupabaseRequestError) {
        switch (databaseMessage(error.responseBody)) {
          case "account_deletion_in_progress": throw new AccountDeletionInProgressError();
          case "safety_invalid": throw new SafetyInvalidError();
          case "safety_unavailable": throw new SafetyUnavailableError();
          case "safety_conflict": throw new SafetyConflictError();
        }
      }
      throw error;
    }
  }
}

const field = (value: unknown, key: string): unknown =>
  value && typeof value === "object" && !Array.isArray(value) ? (value as Record<string, unknown>)[key] : undefined;

const databaseMessage = (body: string): string | undefined => {
  try {
    const value = JSON.parse(body) as { message?: unknown };
    return typeof value.message === "string" ? value.message : undefined;
  } catch { return undefined; }
};
