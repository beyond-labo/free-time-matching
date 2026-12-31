-- A hosting stays open until its candidate time ends, not until it starts (backend-hosting 2.3).
-- An invitation sent shortly before the start could otherwise expire before anyone saw it.
-- The four places that asked whether the start had passed now ask about the end; every function
-- keeps its signature and privileges.

create or replace function private.hosting_projection(p_actor uuid,p_hosting_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare h public.hostings%rowtype; result jsonb; invitation public.hosting_invitations%rowtype;
begin
  select * into h from public.hostings where id=p_hosting_id;
  if h.id is null then return null; end if;
  if h.host_user_id=p_actor then
    select jsonb_build_object(
      'id',h.id,'hostUserId',h.host_user_id,'start',h.start_at,'end',h.end_at,
      'mode',h.mode,'area',h.area,'category',h.category,'activity',h.activity,
      'status',case when h.status='cancelled' then 'cancelled' when h.end_at<=now() then 'expired' else 'open' end,
      'version',h.version,'createdAt',h.created_at,
      'acceptedParticipants',coalesce((select jsonb_agg(jsonb_build_object(
        'userId',i.invitee_user_id,'nickname',p.nickname,'presetIconKey',p.preset_icon_key,
        'intervals',i.intervals
      ) order by p.nickname,i.invitee_user_id) from public.hosting_invitations i
      join public.user_profiles p on p.user_id=i.invitee_user_id
      where i.hosting_id=h.id and i.status='accepted' and private.account_is_active(i.invitee_user_id)),'[]'::jsonb)
    ) into result;
    return result;
  end if;
  select * into invitation from public.hosting_invitations i
  where i.hosting_id=h.id and i.invitee_user_id=p_actor;
  if invitation.hosting_id is null then return null; end if;
  return jsonb_build_object(
    'id',h.id,'hostUserId',h.host_user_id,'start',h.start_at,'end',h.end_at,
    'mode',h.mode,'area',h.area,'category',h.category,'activity',h.activity,
    'status',case when h.status='cancelled' then 'cancelled' when h.end_at<=now() then 'expired' else 'open' end,
    'version',h.version,'createdAt',h.created_at,
    'host',(select jsonb_build_object('userId',p.user_id,'nickname',p.nickname,'presetIconKey',p.preset_icon_key)
      from public.user_profiles p where p.user_id=h.host_user_id),
    'myInvitation',jsonb_build_object('status',invitation.status,'version',invitation.version,'intervals',invitation.intervals)
  );
end; $$;

create or replace function public.hosting_respond(
  p_hosting_id uuid,p_status text,p_intervals jsonb,p_operation_id uuid,p_expected_version integer
)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare actor uuid := private.hosting_actor(); h public.hostings%rowtype; inv public.hosting_invitations%rowtype;
  payload jsonb; prior_payload jsonb; prior_hosting uuid; item jsonb; a timestamptz; b timestamptz; previous_end timestamptz;
begin
  if p_hosting_id is null or p_operation_id is null or p_expected_version is null or p_expected_version<1
     or p_status is null or p_status not in ('accepted','declined') or p_intervals is null or jsonb_typeof(p_intervals)<>'array' then
    raise exception using errcode='23514',message='hosting_unavailable';
  end if;
  payload:=jsonb_build_object('hostingId',p_hosting_id,'status',p_status,'intervals',p_intervals,'expectedVersion',p_expected_version);
  perform pg_advisory_xact_lock(hashtextextended(actor::text||':hosting:'||p_operation_id::text,0));
  select o.payload,o.hosting_id into prior_payload,prior_hosting from private.hosting_operations o
    where o.actor_user_id=actor and o.operation_id=p_operation_id;
  if found then
    if prior_payload<>payload or (select operation_kind from private.hosting_operations where actor_user_id=actor and operation_id=p_operation_id)<>'respond' then
      raise exception using errcode='23505',message='hosting_conflict';
    end if;
    return private.hosting_projection(actor,prior_hosting);
  end if;
  select * into h from public.hostings where id=p_hosting_id for update;
  if h.id is null or h.host_user_id=actor or h.status<>'recruiting' or h.end_at<=now() then
    raise exception using errcode='P0002',message='hosting_unavailable';
  end if;
  select * into inv from public.hosting_invitations where hosting_id=p_hosting_id and invitee_user_id=actor for update;
  if inv.hosting_id is null then raise exception using errcode='P0002',message='hosting_unavailable'; end if;
  -- An invitee may change the accepted time or withdraw while the hosting is open (ios-hosting 3.4).
  -- Optimistic concurrency still rejects any stale version.
  if inv.version<>p_expected_version then raise exception using errcode='40001',message='hosting_conflict'; end if;
  if (p_status='accepted' and jsonb_array_length(p_intervals)=0) or (p_status='declined' and jsonb_array_length(p_intervals)<>0) then
    raise exception using errcode='23514',message='hosting_unavailable';
  end if;
  for item in select value from jsonb_array_elements(p_intervals) with ordinality as intervals(value,ordinality) order by ordinality loop
    begin a:=(item->>'start')::timestamptz; b:=(item->>'end')::timestamptz;
    exception when others then raise exception using errcode='23514',message='hosting_unavailable'; end;
    if jsonb_typeof(item)<>'object' or a is null or b is null or a>=b or a<h.start_at or b>h.end_at
      -- Time that is already over cannot be offered.
      or b<=now()
      or extract(epoch from a) - floor(extract(epoch from a) / 900) * 900 <> 0
      or extract(epoch from b) - floor(extract(epoch from b) / 900) * 900 <> 0 then
      raise exception using errcode='23514',message='hosting_unavailable';
    end if;
    if previous_end is not null and a<previous_end then raise exception using errcode='23514',message='hosting_unavailable'; end if;
    previous_end:=b;
  end loop;
  update public.hosting_invitations set status=p_status,intervals=p_intervals,version=version+1,last_operation_id=p_operation_id
    where hosting_id=p_hosting_id and invitee_user_id=actor;
  insert into private.hosting_operations(actor_user_id,operation_id,operation_kind,payload,hosting_id)
    values(actor,p_operation_id,'respond',payload,p_hosting_id);
  return private.hosting_projection(actor,p_hosting_id);
end; $$;

create or replace function public.hosting_cancel(p_hosting_id uuid,p_operation_id uuid,p_expected_version integer)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare actor uuid := private.hosting_actor(); h public.hostings%rowtype; payload jsonb; prior_payload jsonb; prior_hosting uuid; prior_kind text;
begin
  if p_hosting_id is null or p_operation_id is null or p_expected_version is null or p_expected_version<1 then raise exception using errcode='23514',message='hosting_unavailable'; end if;
  payload:=jsonb_build_object('hostingId',p_hosting_id,'expectedVersion',p_expected_version);
  perform pg_advisory_xact_lock(hashtextextended(actor::text||':hosting:'||p_operation_id::text,0));
  select o.operation_kind,o.payload,o.hosting_id into prior_kind,prior_payload,prior_hosting from private.hosting_operations o
    where o.actor_user_id=actor and o.operation_id=p_operation_id;
  if found then
    if prior_kind<>'cancel' or prior_payload<>payload then raise exception using errcode='23505',message='hosting_conflict'; end if;
    return private.hosting_projection(actor,prior_hosting);
  end if;
  select * into h from public.hostings where id=p_hosting_id;
  if h.id is null or h.host_user_id<>actor then raise exception using errcode='P0002',message='hosting_unavailable'; end if;
  -- Serialize cancellation with every availability interval operation by the owner.
  perform pg_advisory_xact_lock(hashtextextended(actor::text,0));
  select * into h from public.hostings where id=p_hosting_id for update;
  if h.status<>'recruiting' or h.end_at<=now() then raise exception using errcode='P0002',message='hosting_unavailable'; end if;
  if h.version<>p_expected_version then raise exception using errcode='40001',message='hosting_conflict'; end if;
  update public.hostings set status='cancelled',version=version+1,last_operation_id=p_operation_id where id=p_hosting_id;
  insert into private.hosting_operations(actor_user_id,operation_id,operation_kind,payload,hosting_id)
    values(actor,p_operation_id,'cancel',payload,p_hosting_id);
  return private.hosting_projection(actor,p_hosting_id);
end; $$;

-- The host's free time stays protected for as long as the hosting can be answered or cancelled.
create or replace function private.guard_hosted_availability_change()
returns trigger language plpgsql security definer set search_path=''
as $$
declare owner_id uuid; old_start timestamptz; old_end timestamptz; new_start timestamptz; new_end timestamptz;
begin
  owner_id:=old.owner_user_id; old_start:=old.start_at; old_end:=old.end_at;
  if tg_op='UPDATE' then new_start:=new.start_at; new_end:=new.end_at; end if;
  if exists(select 1 from private.availability_union_guard g where g.transaction_id=txid_current() and g.owner_user_id=owner_id) then
    if tg_op='DELETE' then return old; end if;
    return new;
  end if;
  if private.account_is_active(owner_id) and exists(select 1 from public.hostings h where h.host_user_id=owner_id and h.status='recruiting'
    and h.end_at>now() and h.start_at<old_end and h.end_at>old_start
    and (tg_op='DELETE' or new_start is distinct from old_start or new_end is distinct from old_end)) then
    raise exception using errcode='23P01',message='availability_hosting_conflict';
  end if;
  if tg_op='UPDATE' and private.account_is_active(owner_id) and exists(select 1 from public.hostings h where h.host_user_id=owner_id and h.status='recruiting'
    and h.end_at>now() and h.start_at<new_end and h.end_at>new_start) then
    raise exception using errcode='23P01',message='availability_hosting_conflict';
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end; $$;
