-- Lets the host write what to do in their own words (backend-hosting Requirement 9).
-- A hosting has a preset category or free text, never both. The 40-character limit people see is
-- counted in graphemes by the Worker; this constraint only bounds what can be stored.
alter table public.hostings add column activity text,
  add constraint hostings_activity_check check (
    activity is null or (category is null and activity=btrim(activity) and char_length(activity) between 1 and 400)
  );

-- The current projection with activity beside category for both the host and the invitees.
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
      'status',case when h.status='cancelled' then 'cancelled' when h.start_at<=now() then 'expired' else 'open' end,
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
    'status',case when h.status='cancelled' then 'cancelled' when h.start_at<=now() then 'expired' else 'open' end,
    'version',h.version,'createdAt',h.created_at,
    'host',(select jsonb_build_object('userId',p.user_id,'nickname',p.nickname,'presetIconKey',p.preset_icon_key)
      from public.user_profiles p where p.user_id=h.host_user_id),
    'myInvitation',jsonb_build_object('status',invitation.status,'version',invitation.version,'intervals',invitation.intervals)
  );
end; $$;

-- One signature, as in 202612070003: an absent p_activity is a hosting without free text.
drop function public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text);
create function public.hosting_create(
  p_start_at timestamptz,p_end_at timestamptz,p_mode text,p_area text,p_category text,
  p_targets jsonb,p_availability_category text,p_availability_visibility text,p_operation_id uuid,p_origin text default 'manual',p_activity text default null
)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare actor uuid := private.hosting_actor(); request_payload jsonb; saved_payload jsonb;
  saved_hosting uuid; hosting_id uuid; target jsonb; target_id uuid; low_id uuid; high_id uuid;
begin
  if p_operation_id is null or p_start_at is null or p_end_at is null or p_start_at>=p_end_at
    or p_mode is null or p_mode not in ('online','offline')
    or p_targets is null or jsonb_typeof(p_targets)<>'array' or jsonb_array_length(p_targets)<1 or jsonb_array_length(p_targets)>50
    or p_availability_visibility is null
    or (p_mode='online' and p_area is not null) or (p_mode='offline' and (p_area is null or p_area not in ('shinjuku','shibuya','discussLater')))
    or p_category is not null and p_category not in ('game','meal','call','work')
    or p_availability_category is not null and p_availability_category not in ('game','meal','call','work')
    or p_availability_visibility not in ('privateUntilAccepted','shareOnHosting')
    or p_origin is null or p_origin not in ('manual','hint')
    or p_activity is not null and (p_category is not null or p_activity<>btrim(p_activity) or char_length(p_activity) not between 1 and 400) then
    raise exception using errcode='23514',message='hosting_unavailable';
  end if;
  request_payload:=jsonb_build_object('start',p_start_at,'end',p_end_at,'mode',p_mode,'area',p_area,'category',p_category,
    'targets',p_targets,'availabilityCategory',p_availability_category,'availabilityVisibility',p_availability_visibility)
    -- Optional values add a key only when given, so retries of operations saved before they existed still match.
    || case when p_origin='hint' then jsonb_build_object('origin','hint') else '{}'::jsonb end
    || case when p_activity is not null then jsonb_build_object('activity',p_activity) else '{}'::jsonb end;
  perform pg_advisory_xact_lock(hashtextextended(actor::text||':hosting:'||p_operation_id::text,0));
  select o.payload,o.hosting_id into saved_payload,saved_hosting from private.hosting_operations o
    where o.actor_user_id=actor and o.operation_id=p_operation_id;
  if found then
    if saved_payload<>request_payload then raise exception using errcode='23505',message='hosting_conflict'; end if;
    return private.hosting_projection(actor,saved_hosting);
  end if;

  if p_start_at<now() or p_end_at>now()+interval '14 days'
    or mod(extract(epoch from p_start_at),900)<>0 or mod(extract(epoch from p_end_at),900)<>0 then
    raise exception using errcode='23514',message='hosting_unavailable';
  end if;

  if exists(select 1 from (select value->>'id' friend_id,count(*) n from jsonb_array_elements(p_targets) group by value->>'id') d where n>1)
    or exists(select 1 from jsonb_array_elements(p_targets) t where coalesce(t->>'type','')<>'friend' or coalesce(t->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$') then
    raise exception using errcode='23514',message='hosting_unavailable';
  end if;
  for target in select value from jsonb_array_elements(p_targets) order by value->>'id' loop
    target_id:=(target->>'id')::uuid;
    if target_id=actor or not private.account_is_active(target_id) then raise exception using errcode='42501',message='hosting_unavailable'; end if;
    low_id:=least(actor,target_id); high_id:=greatest(actor,target_id);
    -- Serialize with remove_friendship, which locks this same relation row.
    perform 1 from public.friendships f
      where f.user_low_id=low_id and f.user_high_id=high_id and f.active for update;
    if not found then
      raise exception using errcode='42501',message='hosting_unavailable';
    end if;
  end loop;

  -- Same transaction: a failed invitation insert rolls back both the hosting and availability union.
  perform public.availability_union_interval(p_start_at,p_end_at,p_availability_category,p_availability_visibility,p_operation_id);
  insert into public.hostings(host_user_id,start_at,end_at,mode,area,category,availability_category,availability_visibility,last_operation_id,origin,activity)
  values(actor,p_start_at,p_end_at,p_mode,p_area,p_category,p_availability_category,p_availability_visibility,p_operation_id,p_origin,p_activity)
  returning id into hosting_id;
  insert into public.hosting_invitations(hosting_id,invitee_user_id)
    select hosting_id,(value->>'id')::uuid from jsonb_array_elements(p_targets);
  insert into private.hosting_operations(actor_user_id,operation_id,operation_kind,payload,hosting_id)
  values(actor,p_operation_id,'create',request_payload,hosting_id);
  return private.hosting_projection(actor,hosting_id);
end; $$;


revoke all on function public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text,text) to authenticated;
