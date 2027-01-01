-- Time with a 参加OK is not free (invitation-hints Requirement 11). It is taken out when free time is
-- read and never out of public.availability_slots, so cancelling the hosting or taking the answer
-- back makes the time free again without restoring any row.

-- When a person has promised their time: as the host, the times the invitees accepted; as an invitee,
-- the times they accepted themselves. The rest of a hosting's candidate time stays free.
create function private.promised_times(p_user uuid) returns tstzmultirange
language sql stable security definer set search_path=''
as $$
  with promises as (
    select i.intervals,i.invitee_user_id other_id
    from public.hostings h join public.hosting_invitations i on i.hosting_id=h.id
    where h.host_user_id=p_user and h.status='recruiting' and h.end_at>now() and i.status='accepted'
    union all
    select i.intervals,h.host_user_id
    from public.hosting_invitations i join public.hostings h on h.id=i.hosting_id
    where i.invitee_user_id=p_user and h.status='recruiting' and h.end_at>now() and i.status='accepted'
  )
  select coalesce(range_agg(tstzrange((item->>'start')::timestamptz,(item->>'end')::timestamptz)),'{}'::tstzmultirange)
  from promises p cross join lateral jsonb_array_elements(p.intervals) item
  where private.account_is_active(p.other_id);
$$;
revoke all on function private.promised_times(uuid) from public,anon,authenticated,service_role;

-- Identical to 202612310005 except that promised time is left out.
create or replace function public.friend_availability() returns jsonb
language plpgsql volatile security definer set search_path=''
as $$
declare
  actor uuid:=private.invitation_hint_actor();
  -- The current quarter hour is included, so time that is free right now shows without its past part.
  window_start timestamptz:=to_timestamp(floor(extract(epoch from now())/900)*900);
  window_end timestamptz:=now()+interval '14 days';
  acknowledged boolean;
  visible boolean;
begin
  select p.availability_sharing_acknowledged_at is not null,p.availability_visible_to_friends
    into acknowledged,visible from public.user_profiles p where p.user_id=actor;
  return jsonb_build_object('acknowledged',acknowledged,'visible',visible,'friends',(
    with friends as (
      select f.user_high_id friend_id from public.friendships f where f.user_low_id=actor and f.active
      union all
      select f.user_low_id from public.friendships f where f.user_high_id=actor and f.active
    ), eligible as (
      select p.user_id friend_id from friends fr join public.user_profiles p on p.user_id=fr.friend_id
      where p.availability_visible_to_friends
        and private.account_is_active(p.user_id)
        and not private.safety_blocked(actor,p.user_id)
    ), pieces as (
      select e.friend_id,piece from eligible e
      cross join lateral (
        select range_agg(tstzrange(s.start_at,s.end_at)) theirs from public.availability_slots s
        where s.owner_user_id=e.friend_id and s.end_at>now() and s.start_at<window_end
      ) t
      cross join lateral unnest((t.theirs-private.promised_times(e.friend_id))*tstzmultirange(tstzrange(window_start,window_end))) piece
    ), people as (
      select friend_id,jsonb_agg(jsonb_build_object('start',lower(piece),'end',upper(piece)) order by lower(piece)) intervals
      from pieces group by friend_id
    )
    select coalesce(jsonb_agg(jsonb_build_object('friendId',friend_id,'intervals',intervals) order by friend_id),'[]'::jsonb) from people));
end; $$;

-- Identical to 202612310005 except that both people's promised time is left out.
create or replace function public.invitation_hints() returns jsonb
language plpgsql volatile security definer set search_path=''
as $$
declare
  actor uuid:=private.invitation_hint_actor();
  window_start timestamptz:=to_timestamp(ceil(extract(epoch from now())/900)*900);
  window_end timestamptz:=now()+interval '14 days';
  mine tstzmultirange;
  hints jsonb;
  hint_count integer;
begin
  -- The window starts at the next quarter hour, so a hint never starts in the past (2.1, 2.2).
  select coalesce(range_agg(tstzrange(s.start_at,s.end_at)),'{}'::tstzmultirange)*tstzmultirange(tstzrange(window_start,window_end))
    into mine from public.availability_slots s where s.owner_user_id=actor and s.end_at>window_start and s.start_at<window_end;
  mine:=mine-private.promised_times(actor);

  with friends as (
    select f.user_high_id friend_id from public.friendships f where f.user_low_id=actor and f.active
    union all
    select f.user_low_id from public.friendships f where f.user_high_id=actor and f.active
  ), eligible as (
    -- Approved, active, showing their free time and not blocked either way (1.1–1.4, 10.5).
    select p.user_id friend_id,p.nickname,p.preset_icon_key
    from friends fr join public.user_profiles p on p.user_id=fr.friend_id
    where p.availability_visible_to_friends
      and private.account_is_active(p.user_id)
      and not private.safety_blocked(actor,p.user_id)
  ), pieces as (
    select e.friend_id,e.nickname,e.preset_icon_key,piece
    from eligible e
    cross join lateral (
      select range_agg(tstzrange(s.start_at,s.end_at)) theirs from public.availability_slots s
      where s.owner_user_id=e.friend_id and s.end_at>window_start and s.start_at<window_end
    ) t
    cross join lateral unnest((t.theirs-private.promised_times(e.friend_id))*mine) piece
    where t.theirs is not null
  ), candidates as (
    -- At least one hour; longer ones are cut 24 hours after their start (2.3).
    select friend_id,nickname,preset_icon_key,lower(piece) start_at,least(upper(piece),lower(piece)+interval '24 hours') end_at
    from pieces where upper(piece)-lower(piece)>=interval '1 hour'
  ), open_candidates as (
    -- A candidate that overlaps a recruiting hosting between the two is skipped (2.5).
    select c.* from candidates c
    where not exists(
      select 1 from public.hostings h join public.hosting_invitations i on i.hosting_id=h.id
      where h.status='recruiting' and i.status<>'declined'
        and ((h.host_user_id=actor and i.invitee_user_id=c.friend_id) or (h.host_user_id=c.friend_id and i.invitee_user_id=actor))
        and h.start_at<c.end_at and h.end_at>c.start_at)
  ), earliest as (
    -- One hint per friend: the earliest remaining candidate (2.4).
    select distinct on (friend_id) * from open_candidates order by friend_id,start_at
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'friend',jsonb_build_object('id',friend_id,'nickname',nickname,'iconKey',preset_icon_key),
      'start',start_at,'end',end_at) order by start_at,friend_id),'[]'::jsonb),count(*)
    into hints,hint_count from earliest;

  if hint_count>0 then
    insert into private.invitation_hint_daily as d(day,responses_with_hints,hints_returned)
    values((now() at time zone 'Asia/Tokyo')::date,1,hint_count)
    on conflict(day) do update set responses_with_hints=d.responses_with_hints+1,hints_returned=d.hints_returned+excluded.hints_returned;
  end if;
  return jsonb_build_object('acknowledged',true,'hints',hints);
end; $$;
