import type { BlockedPerson, BlockInput, ReportInput } from "../../Domain/Safety";

/** The actor is always the access token's user; the API never accepts whose block it is. */
export interface SafetyRepository {
  block(actorId: string, accessToken: string, input: BlockInput): Promise<{ blocked: true }>;
  unblock(actorId: string, accessToken: string, input: BlockInput): Promise<{ blocked: false }>;
  list(actorId: string, accessToken: string): Promise<readonly BlockedPerson[]>;
  report(actorId: string, accessToken: string, input: ReportInput): Promise<{ reported: true }>;
}
