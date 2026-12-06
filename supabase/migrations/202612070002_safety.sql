-- himatch: destructive-migration-reviewed
-- The only DELETE below runs inside public.safety_unblock to remove the caller's own block.
-- Applying this migration copies the existing blocks and reports and removes no user data;
-- the old scheduling_blocks and scheduling_reports tables stay, unused, until the contract
-- migration that removes automatic scheduling.

-- Serialize with every automatic scheduling write while the guards are swapped (8.1).
select private.scheduling_lock();

create table private.safety_blocks (
  user_id uuid not null references auth.users(id) on delete cascade,
  blocked_user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,blocked_user_id),
  check(user_id<>blocked_user_id)
);
create index safety_blocks_blocked_user on private.safety_blocks(blocked_user_id);

-- Reports keep the reason, time and hosting for review after either person leaves (7.3).
create table private.safety_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid references auth.users(id) on delete set null,
  target_user_id uuid references auth.users(id) on delete set null,
  hosting_id uuid references public.hostings(id) on delete set null,
  reason text not null check(reason in ('spam','harassment','other')),
  operation_id uuid,
  created_at timestamptz not null default clock_timestamp()
);
create index safety_reports_reporter on private.safety_reports(reporter_id);
create index safety_reports_target on private.safety_reports(target_user_id);
create index safety_reports_hosting on private.safety_reports(hosting_id);

-- Only a digest of the input is kept, never the other person's identifier.
create table private.safety_operations (
  user_id uuid not null references auth.users(id) on delete cascade,
  operation_id uuid not null,
  kind text not null,
  digest text not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,operation_id)
);

alter table private.safety_blocks enable row level security;
alter table private.safety_reports enable row level security;
alter table private.safety_operations enable row level security;
revoke all on private.safety_blocks,private.safety_reports,private.safety_operations from public,anon,authenticated,service_role;

-- Judgement and pair lock: the only Safety functions other modules may depend on.
create function private.safety_blocked(p_a uuid,p_b uuid) returns boolean
language sql stable security definer set search_path=''
as $$ select exists(select 1 from private.safety_blocks b
  where (b.user_id=p_a and b.blocked_user_id=p_b) or (b.user_id=p_b and b.blocked_user_id=p_a)); $$;

-- Blocks, the three guards and invite code resolution share one key per pair, so a block and a
-- relationship write for the same two people never interleave (6.3).
create function private.safety_pair_lock(p_a uuid,p_b uuid) returns void
language plpgsql volatile security definer set search_path=''
as $$ begin
 if p_a is null or p_b is null or p_a=p_b then return; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
   'safety:'||least(p_a,p_b)::text||':'||greatest(p_a,p_b)::text,0));
end; $$;

create function private.safety_has_contact(p_a uuid,p_b uuid) returns boolean
language sql stable security definer set search_path=''
as $$ select p_a is not null and p_b is not null and p_a<>p_b and (
  exists(select 1 from public.friendships where user_low_id=least(p_a,p_b) and user_high_id=greatest(p_a,p_b))
  or exists(select 1 from public.friendship_requests where pair_low=least(p_a,p_b) and pair_high=greatest(p_a,p_b))
  or exists(select 1 from public.hosting_invitations i join public.hostings h on h.id=i.hosting_id
    where (h.host_user_id=p_a and i.invitee_user_id=p_b) or (h.host_user_id=p_b and i.invitee_user_id=p_a))
); $$;

-- Writes only the values the ordinary remove, cancel and decline operations write (3.3).
-- Availability is never touched (2.6).
create function private.safety_apply_block(p_actor uuid,p_target uuid) returns void
language plpgsql security definer set search_path=''
as $$ begin
 update public.friendships set active=false,version=version+1
 where user_low_id=least(p_actor,p_target) and user_high_id=greatest(p_actor,p_target) and active;
 update public.friendship_requests set status='cancelled',version=version+1
 where pair_low=least(p_actor,p_target) and pair_high=greatest(p_actor,p_target) and status='pending';
 update public.hosting_invitations i set status='declined',intervals='[]'::jsonb,version=i.version+1
 from public.hostings h
 where h.id=i.hosting_id and h.status='recruiting' and i.status in ('pending','accepted')
   and ((h.host_user_id=p_actor and i.invitee_user_id=p_target) or (h.host_user_id=p_target and i.invitee_user_id=p_actor));
end; $$;

-- Saves the block and applies its effects in the caller's transaction. False when there is no contact.
create function private.safety_create_block(p_actor uuid,p_target uuid) returns boolean
language plpgsql security definer set search_path=''
as $$ begin
 if p_target is null or p_actor=p_target then return false; end if;
 perform private.safety_pair_lock(p_actor,p_target);
 if not private.safety_has_contact(p_actor,p_target) then return false; end if;
 insert into private.safety_blocks(user_id,blocked_user_id) values(p_actor,p_target) on conflict do nothing;
 if found then perform private.safety_apply_block(p_actor,p_target); end if;
 return true;
end; $$;

create function private.safety_actor() returns uuid
language plpgsql volatile security definer set search_path=''
as $$ declare actor uuid:=auth.uid(); begin
 if actor is null then raise exception using errcode='42501',message='safety_unavailable'; end if;
 if not private.account_is_active(actor) then raise exception 'account_deletion_in_progress'; end if;
 if not exists(select 1 from public.user_profiles where user_id=actor) then
   raise exception using errcode='42501',message='safety_unavailable';
 end if;
 return actor;
end; $$;

-- True when the same operation was already applied; a different input is a conflict (6.1, 6.2).
create function private.safety_replay(p_actor uuid,p_operation uuid,p_kind text,p_payload jsonb) returns boolean
language plpgsql security definer set search_path=''
as $$ declare saved private.safety_operations%rowtype;
  request_digest text:=encode(extensions.digest(convert_to(p_kind||':'||p_payload::text,'UTF8'),'sha256'),'hex');
begin
 select * into saved from private.safety_operations where user_id=p_actor and operation_id=p_operation for update;
 if found then
   if saved.kind<>p_kind or saved.digest<>request_digest then raise exception using errcode='23505',message='safety_conflict'; end if;
   return true;
 end if;
 insert into private.safety_operations(user_id,operation_id,kind,digest) values(p_actor,p_operation,p_kind,request_digest);
 return false;
end; $$;

create function public.safety_block(p_target uuid,p_operation_id uuid) returns jsonb
language plpgsql security definer set search_path=''
as $$ declare actor uuid:=private.safety_actor(); begin
 if p_target is null or p_operation_id is null then raise exception using errcode='23514',message='safety_invalid'; end if;
 if not private.safety_replay(actor,p_operation_id,'block',jsonb_build_object('target',p_target)) then
   if not private.safety_create_block(actor,p_target) then
     raise exception using errcode='P0002',message='safety_unavailable';
   end if;
 end if;
 return jsonb_build_object('blocked',true);
end; $$;

-- Removes only the block: relationships, requests and invitations stay as they are (4.2).
create function public.safety_unblock(p_target uuid,p_operation_id uuid) returns jsonb
language plpgsql security definer set search_path=''
as $$ declare actor uuid:=private.safety_actor(); begin
 if p_target is null or p_operation_id is null then raise exception using errcode='23514',message='safety_invalid'; end if;
 if not private.safety_replay(actor,p_operation_id,'unblock',jsonb_build_object('target',p_target)) then
   perform private.safety_pair_lock(actor,p_target);
   delete from private.safety_blocks where user_id=actor and blocked_user_id=p_target;
   if not found then raise exception using errcode='P0002',message='safety_unavailable'; end if;
 end if;
 return jsonb_build_object('blocked',false);
end; $$;

-- Newest first; the time orders the list but is never returned. Deleted people are left out (4.1, 4.5).
create function public.safety_blocks() returns jsonb
language plpgsql security definer set search_path=''
as $$ declare actor uuid:=private.safety_actor(); begin
 return coalesce((select jsonb_agg(jsonb_build_object('userId',p.user_id,'nickname',p.nickname,'iconKey',p.preset_icon_key)
   order by b.created_at desc,b.blocked_user_id)
   from private.safety_blocks b join public.user_profiles p on p.user_id=b.blocked_user_id
   where b.user_id=actor),'[]'::jsonb);
end; $$;

-- Reporting never changes blocks, relationships or hostings (5.4).
create function public.safety_report(p_target uuid,p_reason text,p_hosting_id uuid,p_operation_id uuid) returns jsonb
language plpgsql security definer set search_path=''
as $$ declare actor uuid:=private.safety_actor(); begin
 if p_target is null or p_operation_id is null then raise exception using errcode='23514',message='safety_invalid'; end if;
 if p_reason is null or p_reason not in ('spam','harassment','other') then
   raise exception using errcode='P0002',message='safety_unavailable';
 end if;
 if not private.safety_replay(actor,p_operation_id,'report',
     jsonb_build_object('target',p_target,'reason',p_reason,'hostingId',p_hosting_id)) then
   if p_hosting_id is not null then
     -- From a hosting only its invitee may report the host (5.3).
     if not exists(select 1 from public.hostings h join public.hosting_invitations i on i.hosting_id=h.id
         where h.id=p_hosting_id and h.host_user_id=p_target and i.invitee_user_id=actor) then
       raise exception using errcode='P0002',message='safety_unavailable';
     end if;
   elsif not private.safety_has_contact(actor,p_target) then
     raise exception using errcode='P0002',message='safety_unavailable';
   end if;
   insert into private.safety_reports(reporter_id,target_user_id,hosting_id,reason,operation_id)
   values(actor,p_target,p_hosting_id,p_reason,p_operation_id);
 end if;
 return jsonb_build_object('reported',true);
end; $$;

-- Guards: each waits for the pair lock, then judges, and keeps the existing error (2.4).
create function private.safety_guard_relationship() returns trigger
language plpgsql security definer set search_path=''
as $$ declare a uuid; b uuid; begin
 if tg_table_name='friendships' then
   if not new.active then return new; end if;
   a:=new.user_low_id; b:=new.user_high_id;
 else
   if new.status not in ('pending','accepted') then return new; end if;
   a:=new.requester_id; b:=new.addressee_id;
 end if;
 perform private.safety_pair_lock(a,b);
 if private.safety_blocked(a,b) then raise exception 'friendship_unavailable'; end if;
 return new;
end; $$;

create function private.safety_guard_invitation() returns trigger
language plpgsql security definer set search_path=''
as $$ declare host_id uuid; begin
 if new.status not in ('pending','accepted') then return new; end if;
 select host_user_id into host_id from public.hostings where id=new.hosting_id;
 perform private.safety_pair_lock(host_id,new.invitee_user_id);
 if private.safety_blocked(host_id,new.invitee_user_id) then
   raise exception using errcode='42501',message='hosting_unavailable';
 end if;
 return new;
end; $$;

-- Move the existing data (8.1, 8.2). Blocks had no time; they take the migration time.
insert into private.safety_blocks(user_id,blocked_user_id)
select user_id,blocked_user_id from private.scheduling_blocks
on conflict do nothing;
-- Reports on a proposal keep the person, reason and time; the proposal reference is dropped.
insert into private.safety_reports(id,reporter_id,target_user_id,reason,operation_id,created_at)
select id,reporter_id,target_user_id,reason,operation_id,created_at from private.scheduling_reports;

-- Swap the guards in the same transaction so no write passes unjudged (8.1, 8.3).
drop trigger scheduling_friendship_block_guard on public.friendships;
drop trigger scheduling_request_block_guard on public.friendship_requests;
drop trigger scheduling_invitation_block_guard on public.hosting_invitations;
drop function private.scheduling_guard_relationship();
drop function private.scheduling_guard_invitation();
create trigger safety_friendship_block_guard before insert or update on public.friendships
for each row execute function private.safety_guard_relationship();
create trigger safety_request_block_guard before insert or update on public.friendship_requests
for each row execute function private.safety_guard_relationship();
create trigger safety_invitation_block_guard before insert or update on public.hosting_invitations
for each row execute function private.safety_guard_invitation();

-- A blocked owner's code answers exactly like an invalid one (2.4). Volatile so the check
-- after the pair lock reads the committed block.
create or replace function public.resolve_friend_invite_code(p_code_hash text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  actor_id uuid := private.friendship_actor();
  target_profile public.user_profiles%rowtype;
begin
  select profile.* into target_profile
  from public.friend_invite_codes code
  join public.user_profiles profile on profile.user_id = code.owner_user_id
  where code.code_hash = p_code_hash
    and code.revoked_at is null
    and code.expires_at > now()
    and code.owner_user_id <> actor_id
    and private.account_is_active(code.owner_user_id)
  limit 1;

  if target_profile.user_id is not null then
    perform private.safety_pair_lock(actor_id, target_profile.user_id);
    if private.safety_blocked(actor_id, target_profile.user_id) then
      target_profile := null;
    end if;
  end if;

  if target_profile.user_id is null then
    raise exception 'invite_code_unavailable';
  end if;

  return jsonb_build_object(
    'user_id', target_profile.user_id,
    'nickname', target_profile.nickname,
    'preset_icon_key', target_profile.preset_icon_key
  );
end;
$$;

-- Old automatic scheduling paths delegate to Safety until automatic scheduling is removed (8.4).
-- Their own errors and snapshots stay, so the old app and Worker keep working.
create or replace function private.scheduling_blocked(p_a uuid,p_b uuid) returns boolean
language sql stable security definer set search_path=''
as $$ select private.safety_blocked(p_a,p_b); $$;

create or replace function private.scheduling_apply_block(p_actor uuid,p_other uuid) returns void
language plpgsql security definer set search_path=''
as $$ begin
 if not private.safety_create_block(p_actor,p_other) then
   raise exception using errcode='P0002',message='scheduling_unavailable';
 end if;
 update private.scheduling_permissions set enabled=false
 where (user_id=p_actor and friend_id=p_other) or (user_id=p_other and friend_id=p_actor);
 perform private.scheduling_refresh();
end; $$;

create or replace function public.automatic_scheduling_report(p_proposal_id uuid,p_reason text,p_operation_id uuid) returns jsonb
language plpgsql security definer set search_path=''
as $$ declare actor uuid:=private.scheduling_actor(); other_id uuid; begin
 if p_proposal_id is null or p_reason is null or p_reason not in ('spam','harassment','other') then raise exception using errcode='23514',message='scheduling_invalid'; end if;
 if not private.scheduling_replay(actor,p_operation_id,'report',jsonb_build_object('id',p_proposal_id,'reason',p_reason)) then
   select case when h.user_low_id=actor then h.user_high_id else h.user_low_id end into other_id
   from private.scheduling_proposals h join private.scheduling_responses mine on mine.proposal_id=h.id and mine.user_id=actor where h.id=p_proposal_id;
   if other_id is null then raise exception using errcode='P0002',message='scheduling_unavailable'; end if;
   insert into private.safety_reports(reporter_id,target_user_id,reason,operation_id) values(actor,other_id,p_reason,p_operation_id);
 end if;
 return private.scheduling_snapshot(actor);
end; $$;

create or replace function public.automatic_scheduling_report_friend(p_friend_id uuid,p_reason text,p_operation_id uuid) returns jsonb
language plpgsql security definer set search_path=''
as $$ declare actor uuid:=private.scheduling_actor(); begin
 if p_friend_id is null or p_reason is null or p_reason not in ('spam','harassment','other') then raise exception using errcode='23514',message='scheduling_invalid'; end if;
 if not private.scheduling_replay(actor,p_operation_id,'reportFriend',jsonb_build_object('friendId',p_friend_id,'reason',p_reason)) then
   if not (private.scheduling_report_related(actor,p_friend_id) or private.safety_has_contact(actor,p_friend_id)) then
     raise exception using errcode='P0002',message='scheduling_unavailable';
   end if;
   insert into private.safety_reports(reporter_id,target_user_id,reason,operation_id) values(actor,p_friend_id,p_reason,p_operation_id);
 end if;
 return private.scheduling_snapshot(actor);
end; $$;

-- Private functions are never a client API.
do $$ declare fn record; begin
 for fn in select p.oid::regprocedure signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='private' and (p.proname like 'safety_%' or p.proname in ('scheduling_blocked','scheduling_apply_block')) loop
   execute format('revoke all on function %s from public,anon,authenticated,service_role',fn.signature);
 end loop;
end; $$;

revoke all on function public.safety_block(uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.safety_unblock(uuid,uuid) from public,anon,authenticated,service_role;
revoke all on function public.safety_blocks() from public,anon,authenticated,service_role;
revoke all on function public.safety_report(uuid,text,uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.safety_block(uuid,uuid) to authenticated;
grant execute on function public.safety_unblock(uuid,uuid) to authenticated;
grant execute on function public.safety_blocks() to authenticated;
grant execute on function public.safety_report(uuid,text,uuid,uuid) to authenticated;

revoke all on function public.automatic_scheduling_report(uuid,text,uuid) from public,anon,authenticated,service_role;
grant execute on function public.automatic_scheduling_report(uuid,text,uuid) to authenticated;
revoke all on function public.automatic_scheduling_report_friend(uuid,text,uuid) from public,anon,authenticated,service_role;
grant execute on function public.automatic_scheduling_report_friend(uuid,text,uuid) to authenticated;
revoke all on function public.resolve_friend_invite_code(text) from public,anon;
grant execute on function public.resolve_friend_invite_code(text) to authenticated;
