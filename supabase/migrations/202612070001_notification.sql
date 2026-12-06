-- Notification (notification spec): a generic outbox that requester specs call inside their
-- own transaction. Notifications reference their subject by type and id only, never by a
-- foreign key, so no business table depends on this module and this module writes no
-- business table.

-- Serialize with the automatic scheduling worker while invitation rows move between outboxes.
select private.scheduling_lock();

create table private.notification_kinds (
  kind text primary key,
  subject_type text not null,
  unique(kind,subject_type)
);
insert into private.notification_kinds(kind,subject_type) values('hosting_invitation','hosting');

create table private.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references auth.users(id) on delete cascade,
  kind text not null,
  subject_type text not null,
  subject_id uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  foreign key(kind,subject_type) references private.notification_kinds(kind,subject_type),
  unique(recipient_id,kind,subject_type,subject_id)
);
create index notifications_subject on private.notifications(subject_type,subject_id);

create table private.notification_devices (
  token text primary key check(token ~ '^[0-9a-f]{64}$'),
  user_id uuid not null references auth.users(id) on delete cascade,
  environment text not null check(environment in ('sandbox','production')),
  enabled boolean not null default true,
  registered_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);
create index notification_devices_user on private.notification_devices(user_id) where enabled;

create table private.notification_deliveries (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null references private.notifications(id) on delete cascade,
  token text not null,
  environment text not null check(environment in ('sandbox','production')),
  recipient_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending' check(status in ('pending','leased','sent','stopped')),
  lease_until timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  unique(notification_id,token)
);
create index notification_deliveries_open on private.notification_deliveries(status,lease_until)
  where status in ('pending','leased');
create index notification_deliveries_token on private.notification_deliveries(token)
  where status in ('pending','leased');

alter table private.notification_kinds enable row level security;
alter table private.notifications enable row level security;
alter table private.notification_devices enable row level security;
alter table private.notification_deliveries enable row level security;
revoke all on private.notification_kinds,private.notifications,private.notification_devices,private.notification_deliveries
  from public,anon,authenticated,service_role;

-- Requests never fail the requester's transaction, except for an unknown kind, which is a
-- programming error of the requester. Devices registered after the request get nothing.
create function private.notification_request(p_recipient uuid,p_kind text,p_subject_type text,p_subject_id uuid)
returns void language plpgsql security definer set search_path=''
as $$ begin
 if p_kind is null or p_subject_type is null
   or not exists(select 1 from private.notification_kinds where kind=p_kind and subject_type=p_subject_type) then
   raise exception using errcode='23514',message='notification_kind_invalid';
 end if;
 if p_recipient is null or p_subject_id is null or not private.account_is_active(p_recipient) then
   return;
 end if;
 with added as (
   insert into private.notifications(recipient_id,kind,subject_type,subject_id)
   values(p_recipient,p_kind,p_subject_type,p_subject_id)
   on conflict(recipient_id,kind,subject_type,subject_id) do nothing returning id,recipient_id
 ) insert into private.notification_deliveries(notification_id,token,environment,recipient_id)
 select a.id,d.token,d.environment,a.recipient_id
 from added a join private.notification_devices d on d.user_id=a.recipient_id and d.enabled;
end; $$;

create function private.notification_withdraw(p_subject_type text,p_subject_id uuid)
returns void language sql security definer set search_path=''
as $$
 update private.notification_deliveries q set status='stopped',lease_until=null,updated_at=clock_timestamp()
 from private.notifications n
 where n.id=q.notification_id and n.subject_type=p_subject_type and n.subject_id=p_subject_id
   and q.status in ('pending','leased');
$$;

create function private.notification_stop_token_for(p_token text,p_recipient uuid)
returns void language sql security definer set search_path=''
as $$
 update private.notification_deliveries set status='stopped',lease_until=null,updated_at=clock_timestamp()
 where token=p_token and status in ('pending','leased') and (p_recipient is null or recipient_id=p_recipient);
$$;

create function public.notification_device(p_token text,p_environment text,p_enabled boolean)
returns jsonb language plpgsql security definer set search_path=''
as $$ declare
 actor uuid:=auth.uid();
 current_owner uuid;
begin
 if actor is null or not exists(select 1 from public.user_profiles where user_id=actor) then
   raise exception using errcode='42501',message='notification_unavailable';
 end if;
 if not private.account_is_active(actor) then
   raise exception 'account_deletion_in_progress';
 end if;
 if p_token is null or p_token !~ '^[0-9a-f]{64}$' or p_environment is null
   or p_environment not in ('sandbox','production') or p_enabled is null then
   raise exception using errcode='23514',message='notification_invalid';
 end if;
 -- One registration per token at a time; the row may not exist yet.
 perform pg_catalog.pg_advisory_xact_lock(741904,pg_catalog.hashtext(p_token));
 select user_id into current_owner from private.notification_devices where token=p_token for update;
 if not p_enabled then
   -- A late sign-out from an old session must not disable the token's new owner.
   if current_owner=actor then
     update private.notification_devices set enabled=false,updated_at=clock_timestamp() where token=p_token;
     perform private.notification_stop_token_for(p_token,actor);
   end if;
   return jsonb_build_object('enabled',false);
 end if;
 if current_owner is not null and current_owner<>actor then
   -- An ownership transfer never delivers the previous owner's queued notifications.
   update private.notification_deliveries set status='stopped',lease_until=null,updated_at=clock_timestamp()
   where token=p_token and recipient_id<>actor and status in ('pending','leased');
 end if;
 insert into private.notification_devices(token,user_id,environment,enabled)
 values(p_token,actor,p_environment,true)
 on conflict(token) do update set user_id=excluded.user_id,environment=excluded.environment,enabled=true,
   registered_at=case when private.notification_devices.user_id=excluded.user_id
     then private.notification_devices.registered_at else clock_timestamp() end,
   updated_at=clock_timestamp();
 return jsonb_build_object('enabled',true);
end; $$;

create function public.notification_delivery_claim() returns jsonb language plpgsql security definer set search_path=''
as $$ declare result_value jsonb; begin
 if coalesce(auth.role(),'')<>'service_role' and session_user<>'postgres' then
   raise exception using errcode='42501',message='notification_unavailable';
 end if;
 update private.notification_deliveries q set status='stopped',lease_until=null,updated_at=clock_timestamp()
 where q.status in ('pending','leased') and (not private.account_is_active(q.recipient_id)
   or not exists(select 1 from private.notification_devices d where d.token=q.token and d.user_id=q.recipient_id
     and d.enabled and d.environment=q.environment));
 with batch as (
   select id from private.notification_deliveries
   where status='pending' or (status='leased' and lease_until<=clock_timestamp())
   order by created_at,id limit 50 for update skip locked
 ), claimed as (
   update private.notification_deliveries q set status='leased',lease_until=clock_timestamp()+interval '5 minutes',
     updated_at=clock_timestamp()
   from batch where q.id=batch.id
   returning q.id,q.token,q.environment,q.notification_id,q.recipient_id,q.created_at
 ) select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'token',c.token,'environment',c.environment,
     'kind',n.kind,'recipientId',c.recipient_id) order by c.created_at,c.id),'[]'::jsonb)
 into result_value from claimed c join private.notifications n on n.id=c.notification_id;
 return result_value;
end; $$;

create function public.notification_delivery_finish(p_id uuid,p_outcome text) returns void language plpgsql security definer set search_path=''
as $$ declare token_value text; begin
 if coalesce(auth.role(),'')<>'service_role' and session_user<>'postgres' then
   raise exception using errcode='42501',message='notification_unavailable';
 end if;
 if p_id is null or p_outcome is null or p_outcome not in ('sent','retry','invalid_token') then
   raise exception using errcode='23514',message='notification_invalid';
 end if;
 update private.notification_deliveries
 set status=case p_outcome when 'sent' then 'sent' when 'retry' then 'pending' else 'stopped' end,
   lease_until=null,updated_at=clock_timestamp()
 where id=p_id and status='leased' returning token into token_value;
 if p_outcome='invalid_token' and token_value is not null then
   update private.notification_devices set enabled=false,updated_at=clock_timestamp() where token=token_value;
   perform private.notification_stop_token_for(token_value,null);
 end if;
end; $$;

-- A deletion request stops the account's devices and undelivered notifications at once;
-- the account deletion itself removes the rows through the foreign key cascades.
create function private.notification_deletion_requested() returns trigger language plpgsql security definer set search_path=''
as $$ begin
 update private.notification_devices set enabled=false,updated_at=clock_timestamp() where user_id=new.user_id and enabled;
 update private.notification_deliveries set status='stopped',lease_until=null,updated_at=clock_timestamp()
 where recipient_id=new.user_id and status in ('pending','leased');
 return null;
end; $$;
create trigger notification_account_deletion after insert on public.account_deletion_requests
for each row execute function private.notification_deletion_requested();

-- Move the device registrations and the invitation notifications out of the automatic
-- scheduling outbox, keeping ids, states and leases so an in-flight delivery keeps its
-- collapse id. Automatic scheduling kinds stay behind and are no longer delivered.
insert into private.notification_devices(token,user_id,environment,enabled)
select token,user_id,environment,enabled from private.scheduling_devices;

insert into private.notifications(id,recipient_id,kind,subject_type,subject_id,created_at)
select id,user_id,'hosting_invitation','hosting',hosting_id,created_at
from private.scheduling_notifications where kind='invitation';

insert into private.notification_deliveries(id,notification_id,token,environment,recipient_id,status,lease_until,created_at)
select q.id,q.notification_id,q.token,q.environment,q.recipient_id,q.status,q.lease_until,n.created_at
from private.scheduling_deliveries q join private.scheduling_notifications n on n.id=q.notification_id
where n.kind='invitation' and q.status in ('pending','leased');

-- The old outbox keeps its rows until the automatic scheduling removal; stopping every
-- undelivered row is what keeps the old Worker from sending an invitation twice.
update private.scheduling_devices set enabled=false;
update private.scheduling_deliveries set status='stopped',lease_until=null where status in ('pending','leased');

-- The invitation notification is now a request to this module (backend-hosting Requirement 7).
drop trigger scheduling_notify_hosting_invitation on public.hosting_invitations;
drop function private.scheduling_notify_invitation();

create function private.hosting_invitation_notify() returns trigger language plpgsql security definer set search_path=''
as $$ begin
 if new.status='pending'
   and not exists(select 1 from public.hostings h where h.id=new.hosting_id and h.host_user_id=new.invitee_user_id) then
   perform private.notification_request(new.invitee_user_id,'hosting_invitation','hosting',new.hosting_id);
 end if;
 return null;
end; $$;
create trigger hosting_invitation_notify after insert on public.hosting_invitations
for each row execute function private.hosting_invitation_notify();

create function private.hosting_notification_withdraw() returns trigger language plpgsql security definer set search_path=''
as $$ begin
 perform private.notification_withdraw('hosting',old.id);
 return null;
end; $$;
create trigger hosting_notification_withdraw after delete on public.hostings
for each row execute function private.hosting_notification_withdraw();

-- The old device RPC keeps its contract until the automatic scheduling removal, but the
-- registration itself now belongs to this module.
create or replace function public.automatic_scheduling_device(p_token text,p_environment text,p_enabled boolean)
returns jsonb language plpgsql security definer set search_path=''
as $$ declare actor uuid:=private.scheduling_actor(); begin
 if p_token is null or p_token !~ '^[0-9a-f]{64}$' or p_environment is null
   or p_environment not in ('sandbox','production') or p_enabled is null then
   raise exception using errcode='23514',message='scheduling_invalid';
 end if;
 perform public.notification_device(p_token,p_environment,p_enabled);
 return private.scheduling_snapshot(actor);
end; $$;

do $$ declare fn record; begin
 for fn in select p.oid::regprocedure signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='private' and (p.proname like 'notification_%' or p.proname in ('hosting_invitation_notify','hosting_notification_withdraw')) loop
   execute format('revoke all on function %s from public,anon,authenticated,service_role',fn.signature);
 end loop;
end; $$;

revoke all on function public.notification_device(text,text,boolean) from public,anon,authenticated,service_role;
grant execute on function public.notification_device(text,text,boolean) to authenticated;
revoke all on function public.notification_delivery_claim() from public,anon,authenticated,service_role;
grant execute on function public.notification_delivery_claim() to service_role;
revoke all on function public.notification_delivery_finish(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.notification_delivery_finish(uuid,text) to service_role;
