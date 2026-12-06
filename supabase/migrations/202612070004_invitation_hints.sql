-- Invitation hints: when a host's and a friend's free time overlap, the host's home shows it.
-- Additive only: a profile column, read-only computation, and a per-day counter without personal values.

-- Existing people have not seen the new meaning of free time yet; people who create a profile from
-- now on read it before signing up, so their profile is acknowledged on creation (6.3, 6.4).
alter table public.user_profiles add column availability_meaning_acknowledged_at timestamptz;
alter table public.user_profiles alter column availability_meaning_acknowledged_at set default now();

create function private.invitation_hint_actor() returns uuid
language plpgsql volatile security definer set search_path=''
as $$ declare actor uuid:=auth.uid(); begin
 if actor is null then raise exception using errcode='42501',message='invitation_hints_unavailable'; end if;
 if not private.account_is_active(actor) then raise exception 'account_deletion_in_progress'; end if;
 if not exists(select 1 from public.user_profiles where user_id=actor) then
   raise exception using errcode='42501',message='invitation_hints_unavailable';
 end if;
 return actor;
end; $$;

create function public.availability_meaning_acknowledge() returns jsonb
language plpgsql volatile security definer set search_path=''
as $$ declare actor uuid:=private.invitation_hint_actor(); begin
 update public.user_profiles set availability_meaning_acknowledged_at=now()
 where user_id=actor and availability_meaning_acknowledged_at is null;
 return jsonb_build_object('acknowledged',true);
end; $$;

-- The primary key serves the lower side of a pair; this serves the higher side of the caller's friends.
create index friendships_high_active on public.friendships(user_high_id) where active;

-- Counts only how often hints were returned and how many: no person, time or content (8.2).
create table private.invitation_hint_daily (
  day date primary key,
  responses_with_hints integer not null default 0 check(responses_with_hints>=0),
  hints_returned integer not null default 0 check(hints_returned>=0)
);
alter table private.invitation_hint_daily enable row level security;
revoke all on private.invitation_hint_daily from public,anon,authenticated,service_role;

-- Reads friends' free time only inside this function and returns only where it overlaps the
-- caller's own free time (3.1–3.3). Changes no free time, hosting or friendship (2.6); the only
-- write is the daily counter, hence volatile.
create function public.invitation_hints() returns jsonb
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
  if (select availability_meaning_acknowledged_at is null from public.user_profiles where user_id=actor) then
    return jsonb_build_object('acknowledged',false,'hints','[]'::jsonb);
  end if;
  -- The window starts at the next quarter hour, so a hint never starts in the past (2.1, 2.2).
  select coalesce(range_agg(tstzrange(s.start_at,s.end_at)),'{}'::tstzmultirange)*tstzmultirange(tstzrange(window_start,window_end))
    into mine from public.availability_slots s where s.owner_user_id=actor and s.end_at>window_start and s.start_at<window_end;

  with friends as (
    select f.user_high_id friend_id from public.friendships f where f.user_low_id=actor and f.active
    union all
    select f.user_low_id from public.friendships f where f.user_high_id=actor and f.active
  ), eligible as (
    -- Approved, active, acknowledged and not blocked either way (1.1–1.4).
    select p.user_id friend_id,p.nickname,p.preset_icon_key
    from friends fr join public.user_profiles p on p.user_id=fr.friend_id
    where p.availability_meaning_acknowledged_at is not null
      and private.account_is_active(p.user_id)
      and not private.safety_blocked(actor,p.user_id)
  ), pieces as (
    select e.friend_id,e.nickname,e.preset_icon_key,piece
    from eligible e
    cross join lateral (
      select range_agg(tstzrange(s.start_at,s.end_at)) theirs from public.availability_slots s
      where s.owner_user_id=e.friend_id and s.end_at>window_start and s.start_at<window_end
    ) t
    cross join lateral unnest(t.theirs*mine) piece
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

-- Per day (Asia/Tokyo): hints returned, hostings by origin, and their invitations with how many
-- were accepted. Each acceptance count sits next to its invitation count, its denominator (8.1).
create view private.invitation_hint_metrics as
with hosting_days as (
  select (h.created_at at time zone 'Asia/Tokyo')::date as day,h.origin,
    count(distinct h.id) hostings,count(i.invitee_user_id) invitations,
    count(i.invitee_user_id) filter (where i.status='accepted') accepted
  from public.hostings h left join public.hosting_invitations i on i.hosting_id=h.id
  group by 1,2
), days as (
  select day from private.invitation_hint_daily union select day from hosting_days
)
select d.day,
  coalesce(m.responses_with_hints,0) responses_with_hints,
  coalesce(m.hints_returned,0) hints_returned,
  coalesce(hint.hostings,0) hint_hostings,
  coalesce(hint.invitations,0) hint_invitations,
  coalesce(hint.accepted,0) hint_invitations_accepted,
  coalesce(manual.hostings,0) manual_hostings,
  coalesce(manual.invitations,0) manual_invitations,
  coalesce(manual.accepted,0) manual_invitations_accepted
from days d
left join private.invitation_hint_daily m on m.day=d.day
left join hosting_days hint on hint.day=d.day and hint.origin='hint'
left join hosting_days manual on manual.day=d.day and manual.origin='manual';
revoke all on private.invitation_hint_metrics from public,anon,authenticated,service_role;
grant select on private.invitation_hint_metrics to service_role;

revoke all on function private.invitation_hint_actor() from public,anon,authenticated,service_role;
revoke all on function public.invitation_hints() from public,anon,authenticated,service_role;
revoke all on function public.availability_meaning_acknowledge() from public,anon,authenticated,service_role;
grant execute on function public.invitation_hints() to authenticated;
grant execute on function public.availability_meaning_acknowledge() to authenticated;
