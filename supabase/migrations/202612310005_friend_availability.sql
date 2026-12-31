-- Friends see each other's registered free time (invitation-hints Requirement 10).
-- Additive only: a profile column, a read-only function and an acknowledgement. Owner-only access to
-- public.availability_slots (RLS) stays as it is; friends read only what this function returns.

-- Nobody is acknowledged by default, new profiles included: people using an app version that still
-- explains the former meaning must not be shared until they confirm in one that explains this (10.4).
alter table public.user_profiles add column availability_sharing_acknowledged_at timestamptz;

create function public.availability_sharing_acknowledge() returns jsonb
language plpgsql volatile security definer set search_path=''
as $$ declare actor uuid:=private.invitation_hint_actor(); begin
 -- Showing all of one's free time includes showing where it overlaps, so hints are confirmed too.
 update public.user_profiles set
   availability_sharing_acknowledged_at=coalesce(availability_sharing_acknowledged_at,now()),
   availability_meaning_acknowledged_at=coalesce(availability_meaning_acknowledged_at,now())
 where user_id=actor and (availability_sharing_acknowledged_at is null or availability_meaning_acknowledged_at is null);
 return jsonb_build_object('acknowledged',true);
end; $$;

-- Free time of approved friends in the next 14 days, only between two people who both confirmed.
-- Touching slots are merged, so neither the category nor how the time was entered can be told.
create function public.friend_availability() returns jsonb
language plpgsql volatile security definer set search_path=''
as $$
declare
  actor uuid:=private.invitation_hint_actor();
  -- The current quarter hour is included, so time that is free right now shows without its past part.
  window_start timestamptz:=to_timestamp(floor(extract(epoch from now())/900)*900);
  window_end timestamptz:=now()+interval '14 days';
begin
  if (select availability_sharing_acknowledged_at is null from public.user_profiles where user_id=actor) then
    return jsonb_build_object('acknowledged',false,'friends','[]'::jsonb);
  end if;
  return jsonb_build_object('acknowledged',true,'friends',(
    with friends as (
      select f.user_high_id friend_id from public.friendships f where f.user_low_id=actor and f.active
      union all
      select f.user_low_id from public.friendships f where f.user_high_id=actor and f.active
    ), eligible as (
      select p.user_id friend_id from friends fr join public.user_profiles p on p.user_id=fr.friend_id
      where p.availability_sharing_acknowledged_at is not null
        and private.account_is_active(p.user_id)
        and not private.safety_blocked(actor,p.user_id)
    ), pieces as (
      select e.friend_id,piece from eligible e
      cross join lateral (
        select range_agg(tstzrange(s.start_at,s.end_at)) theirs from public.availability_slots s
        where s.owner_user_id=e.friend_id and s.end_at>now() and s.start_at<window_end
      ) t
      cross join lateral unnest(t.theirs*tstzmultirange(tstzrange(window_start,window_end))) piece
    ), people as (
      select friend_id,jsonb_agg(jsonb_build_object('start',lower(piece),'end',upper(piece)) order by lower(piece)) intervals
      from pieces group by friend_id
    )
    select coalesce(jsonb_agg(jsonb_build_object('friendId',friend_id,'intervals',intervals) order by friend_id),'[]'::jsonb) from people));
end; $$;

revoke all on function public.friend_availability() from public,anon,authenticated,service_role;
revoke all on function public.availability_sharing_acknowledge() from public,anon,authenticated,service_role;
grant execute on function public.friend_availability() to authenticated;
grant execute on function public.availability_sharing_acknowledge() to authenticated;
