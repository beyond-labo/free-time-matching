-- 「ひとこと」: short messages inside one hosting (backend-hosting Requirement 10).
-- Only the host and the invitees with a 参加OK read and write them, and only while the hosting is open.

create table private.hosting_messages (
  id uuid primary key default gen_random_uuid(),
  hosting_id uuid not null references public.hostings(id) on delete cascade,
  sender_user_id uuid not null references auth.users(id) on delete cascade,
  -- The 200-character limit people see is counted in graphemes by the Worker; this only bounds storage.
  body text not null check(body=btrim(body) and char_length(body) between 1 and 2000),
  operation_id uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  unique(sender_user_id,operation_id)
);
create index hosting_messages_hosting on private.hosting_messages(hosting_id,created_at);
alter table private.hosting_messages enable row level security;
revoke all on private.hosting_messages from public,anon,authenticated,service_role;

-- Whoever takes back the 参加OK, is blocked by the host or is leaving is no longer a member,
-- and their messages disappear for the others.
create function private.hosting_message_member(p_hosting_id uuid,p_user uuid) returns boolean
language sql stable security definer set search_path=''
as $$ select exists(
  select 1 from public.hostings h
  where h.id=p_hosting_id and h.status='recruiting' and h.end_at>now()
    and private.account_is_active(p_user) and private.account_is_active(h.host_user_id)
    and (h.host_user_id=p_user or exists(select 1 from public.hosting_invitations i
      where i.hosting_id=h.id and i.invitee_user_id=p_user and i.status='accepted'))
); $$;

-- Oldest first. Two invitees who blocked each other do not see each other's messages.
create function private.hosting_message_list(p_actor uuid,p_hosting_id uuid) returns jsonb
language sql stable security definer set search_path=''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'body',m.body,'createdAt',m.created_at,'mine',m.sender_user_id=p_actor,
    'sender',jsonb_build_object('userId',p.user_id,'nickname',p.nickname,'presetIconKey',p.preset_icon_key)
  ) order by m.created_at,m.id),'[]'::jsonb)
  from private.hosting_messages m join public.user_profiles p on p.user_id=m.sender_user_id
  where m.hosting_id=p_hosting_id and private.hosting_message_member(p_hosting_id,m.sender_user_id)
    and not private.safety_blocked(p_actor,m.sender_user_id);
$$;

create function public.hosting_messages(p_hosting_id uuid) returns jsonb
language plpgsql stable security definer set search_path=''
as $$ declare actor uuid:=private.hosting_actor(); begin
  if p_hosting_id is null or not private.hosting_message_member(p_hosting_id,actor) then
    raise exception using errcode='P0002',message='hosting_unavailable';
  end if;
  return private.hosting_message_list(actor,p_hosting_id);
end; $$;

create function public.hosting_message_send(p_hosting_id uuid,p_body text,p_operation_id uuid) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare actor uuid:=private.hosting_actor(); saved private.hosting_messages%rowtype; message_id uuid;
  recipient uuid; announced boolean;
begin
  if p_hosting_id is null or p_operation_id is null or p_body is null
    or p_body<>btrim(p_body) or char_length(p_body) not between 1 and 2000 then
    raise exception using errcode='23514',message='hosting_unavailable';
  end if;
  -- One message at a time per sender, so a replay and the count below are exact.
  perform pg_advisory_xact_lock(hashtextextended(actor::text||':hosting-message',0));
  -- A concurrent cancel or a withdrawn answer waits, or is seen here.
  perform 1 from public.hostings where id=p_hosting_id for share;
  perform 1 from public.hosting_invitations where hosting_id=p_hosting_id and invitee_user_id=actor for share;
  if not private.hosting_message_member(p_hosting_id,actor) then
    raise exception using errcode='P0002',message='hosting_unavailable';
  end if;
  select * into saved from private.hosting_messages where sender_user_id=actor and operation_id=p_operation_id;
  if found then
    if saved.hosting_id<>p_hosting_id or saved.body<>p_body then
      raise exception using errcode='23505',message='hosting_conflict';
    end if;
    return private.hosting_message_list(actor,p_hosting_id);
  end if;
  -- Before the first 参加OK there is nobody to read it.
  if not exists(select 1 from public.hosting_invitations i where i.hosting_id=p_hosting_id and i.status='accepted') then
    raise exception using errcode='P0002',message='hosting_unavailable';
  end if;
  if (select count(*) from private.hosting_messages where hosting_id=p_hosting_id and sender_user_id=actor)>=100 then
    raise exception using errcode='23514',message='hosting_message_limit';
  end if;
  -- A run of messages announces itself once.
  announced:=exists(select 1 from private.hosting_messages
    where hosting_id=p_hosting_id and sender_user_id=actor and created_at>clock_timestamp()-interval '2 minutes');
  insert into private.hosting_messages(hosting_id,sender_user_id,body,operation_id)
  values(p_hosting_id,actor,p_body,p_operation_id) returning id into message_id;
  if not announced then
    for recipient in
      select h.host_user_id from public.hostings h where h.id=p_hosting_id
      union select i.invitee_user_id from public.hosting_invitations i where i.hosting_id=p_hosting_id and i.status='accepted'
    loop
      if recipient<>actor and not private.safety_blocked(actor,recipient) then
        perform private.notification_request(recipient,'hosting_message','hosting_message',message_id);
      end if;
    end loop;
  end if;
  return private.hosting_message_list(actor,p_hosting_id);
end; $$;

-- The push names the sender and never carries the text. Null when the recipient may no longer see it.
insert into private.notification_kinds(kind,subject_type) values('hosting_message','hosting_message');

create function private.hosting_message_notification_content(p_message_id uuid,p_recipient uuid) returns jsonb
language sql stable security definer set search_path=''
as $$
  select jsonb_build_object('senderName',p.nickname)
  from private.hosting_messages m join public.user_profiles p on p.user_id=m.sender_user_id
  where m.id=p_message_id and private.hosting_message_member(m.hosting_id,m.sender_user_id)
    and private.hosting_message_member(m.hosting_id,p_recipient) and not private.safety_blocked(m.sender_user_id,p_recipient);
$$;

create or replace function private.notification_content(p_kind text,p_subject_id uuid,p_recipient uuid)
returns jsonb language sql stable security definer set search_path=''
as $$ select case p_kind
  when 'hosting_invitation' then private.hosting_notification_content(p_subject_id,p_recipient)
  when 'hosting_message' then private.hosting_message_notification_content(p_subject_id,p_recipient) end; $$;

create function private.hosting_message_withdraw() returns trigger
language plpgsql security definer set search_path=''
as $$ begin
  perform private.notification_withdraw('hosting_message',old.id);
  return null;
end; $$;
create trigger hosting_message_withdraw after delete on private.hosting_messages
for each row execute function private.hosting_message_withdraw();

-- A reported message is copied, so it can still be reviewed after the sender or the hosting is gone.
alter table private.safety_reports add column message_body text;

-- The target is the sender, whom two invitees may otherwise have no contact with.
create function public.safety_report_message(p_message_id uuid,p_reason text,p_operation_id uuid) returns jsonb
language plpgsql security definer set search_path=''
as $$ declare actor uuid:=private.safety_actor(); m private.hosting_messages%rowtype; begin
  if p_message_id is null or p_operation_id is null then raise exception using errcode='23514',message='safety_invalid'; end if;
  if p_reason is null or p_reason not in ('spam','harassment','other') then
    raise exception using errcode='P0002',message='safety_unavailable';
  end if;
  if not private.safety_replay(actor,p_operation_id,'reportMessage',jsonb_build_object('messageId',p_message_id,'reason',p_reason)) then
    select * into m from private.hosting_messages where id=p_message_id;
    -- Only what the reporter can see now. Anything else is refused alike.
    if m.id is null or m.sender_user_id=actor or not private.hosting_message_member(m.hosting_id,actor)
      or not private.hosting_message_member(m.hosting_id,m.sender_user_id) or private.safety_blocked(actor,m.sender_user_id) then
      raise exception using errcode='P0002',message='safety_unavailable';
    end if;
    insert into private.safety_reports(reporter_id,target_user_id,hosting_id,reason,operation_id,message_body)
    values(actor,m.sender_user_id,m.hosting_id,p_reason,p_operation_id,m.body);
  end if;
  return jsonb_build_object('reported',true);
end; $$;

revoke all on function private.hosting_message_member(uuid,uuid),private.hosting_message_list(uuid,uuid),
  private.hosting_message_notification_content(uuid,uuid),private.hosting_message_withdraw()
  from public,anon,authenticated,service_role;
revoke all on function public.hosting_messages(uuid),public.hosting_message_send(uuid,text,uuid),public.safety_report_message(uuid,text,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.hosting_messages(uuid),public.hosting_message_send(uuid,text,uuid),public.safety_report_message(uuid,text,uuid)
  to authenticated;
