/** A time when the caller's and a friend's free time overlap; nothing else about the friend's time. */
export interface InvitationHint {
  readonly friend: { readonly id: string; readonly nickname: string; readonly iconKey: string };
  readonly start: string;
  readonly end: string;
}
export interface InvitationHintSnapshot {
  readonly acknowledged: boolean;
  readonly hints: readonly InvitationHint[];
}
