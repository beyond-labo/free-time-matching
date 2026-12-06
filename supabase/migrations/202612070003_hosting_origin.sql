-- Records whether the host made a hosting from an invitation hint (backend-hosting Requirement 8).
-- The value is read only by the evaluation metrics and is never part of a hosting projection.
select private.scheduling_lock();

alter table public.hostings add column origin text not null default 'manual' check (origin in ('manual','hint'));

-- hosting_create keeps one signature so PostgREST never sees two candidates for the same named
-- arguments; p_origin is optional and an absent value is an ordinary hosting (8.3). The body is the
-- current implementation with origin validated, saved and, for hints, compared on retry.
drop function public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid);
drop function public.hosting_create_before_scheduling(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid);

create function public.hosting_create_before_scheduling(
  p_start_at timestamptz,p_end_at timestamptz,p_mode text,p_area text,p_category text,
  p_targets jsonb,p_availability_category text,p_availability_visibility text,p_operation_id uuid,p_origin text default 'manual'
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
    or p_origin is null or p_origin not in ('manual','hint') then
    raise exception using errcode='23514',message='hosting_unavailable';
  end if;
  request_payload:=jsonb_build_object('start',p_start_at,'end',p_end_at,'mode',p_mode,'area',p_area,'category',p_category,
    'targets',p_targets,'availabilityCategory',p_availability_category,'availabilityVisibility',p_availability_visibility)
    -- Only a hint adds the key, so retries of operations saved before this migration still match.
    || case when p_origin='hint' then jsonb_build_object('origin','hint') else '{}'::jsonb end;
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
  insert into public.hostings(host_user_id,start_at,end_at,mode,area,category,availability_category,availability_visibility,last_operation_id,origin)
  values(actor,p_start_at,p_end_at,p_mode,p_area,p_category,p_availability_category,p_availability_visibility,p_operation_id,p_origin)
  returning id into hosting_id;
  insert into public.hosting_invitations(hosting_id,invitee_user_id)
    select hosting_id,(value->>'id')::uuid from jsonb_array_elements(p_targets);
  insert into private.hosting_operations(actor_user_id,operation_id,operation_kind,payload,hosting_id)
  values(actor,p_operation_id,'create',request_payload,hosting_id);
  return private.hosting_projection(actor,hosting_id);
end; $$;

revoke all on function public.hosting_create_before_scheduling(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text) from public,anon,authenticated,service_role;

create function public.hosting_create(p_start_at timestamptz,p_end_at timestamptz,p_mode text,p_area text,p_category text,p_targets jsonb,p_availability_category text,p_availability_visibility text,p_operation_id uuid,p_origin text default 'manual') returns jsonb language plpgsql security definer set search_path=''
as $$ declare result_value jsonb; begin
 perform private.scheduling_write_begin();
 result_value:=public.hosting_create_before_scheduling(p_start_at,p_end_at,p_mode,p_area,p_category,p_targets,p_availability_category,p_availability_visibility,p_operation_id,p_origin);
 perform private.scheduling_write_end(); return result_value;
end; $$;
revoke all on function public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text) to authenticated;
