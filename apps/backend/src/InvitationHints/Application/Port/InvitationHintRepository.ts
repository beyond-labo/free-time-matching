import type { InvitationHintSnapshot } from "../../Domain/InvitationHint";

/** The caller is always the access token's user. */
export interface InvitationHintRepository {
  load(actorId: string, accessToken: string): Promise<InvitationHintSnapshot>;
  acknowledge(actorId: string, accessToken: string): Promise<{ acknowledged: true }>;
}
