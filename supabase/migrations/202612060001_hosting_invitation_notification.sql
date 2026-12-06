-- Manual invitations (backend-hosting Requirement 7) reuse the automatic scheduling
-- notification outbox. Rows of kind 'invitation' reference a hosting instead of a proposal.
alter table private.scheduling_notifications
  alter column proposal_id drop not null,
  add column hosting_id uuid references public.hostings(id) on delete cascade;
do $$ declare c record; begin
 for c in select conname from pg_constraint
   where conrelid='private.scheduling_notifications'::regclass and contype='c' and pg_get_constraintdef(oid) like '%kind%' loop
   execute format('alter table private.scheduling_notifications drop constraint %I',c.conname);
 end loop;
end; $$;
alter table private.scheduling_notifications
  add constraint scheduling_notifications_kind_check check(kind in ('proposal','confirmed','cancelled','invitation')),
  add constraint scheduling_notifications_subject_check check(
    (kind='invitation' and hosting_id is not null and proposal_id is null)
    or (kind<>'invitation' and proposal_id is not null and hosting_id is null)),
  add constraint scheduling_notifications_hosting_unique unique(user_id,hosting_id,kind);
create index scheduling_notifications_hosting on private.scheduling_notifications(hosting_id) where hosting_id is not null;

-- Same transaction as the invitation insert: a failed create leaves no notification, and an
-- idempotent replay inserts no invitation, so it adds no notification. The body never carries
-- the hosting content; the delivery row only knows the notification kind.
create function private.scheduling_notify_invitation() returns trigger language plpgsql security definer set search_path=''
as $$ begin
 if new.status='pending' and private.account_is_active(new.invitee_user_id)
   and not exists(select 1 from public.hostings h where h.id=new.hosting_id and h.host_user_id=new.invitee_user_id) then
   with added as (
     insert into private.scheduling_notifications(user_id,hosting_id,kind)
     values(new.invitee_user_id,new.hosting_id,'invitation')
     on conflict do nothing returning id,user_id
   ) insert into private.scheduling_deliveries(notification_id,token,environment,recipient_id)
   select a.id,d.token,d.environment,a.user_id from added a join private.scheduling_devices d on d.user_id=a.user_id and d.enabled;
 end if;
 return null;
end; $$;
create trigger scheduling_notify_hosting_invitation after insert on public.hosting_invitations
for each row execute function private.scheduling_notify_invitation();

-- The automatic scheduling snapshot keeps its proposal-only notification contract.
create or replace function private.scheduling_snapshot(p_actor uuid) returns jsonb language sql stable security definer set search_path=''
as $$ select jsonb_build_object(
 'enabled',coalesce((select enabled from private.scheduling_settings where user_id=p_actor),false),
 'permissions',coalesce((select jsonb_agg(jsonb_build_object('friendId',f.friend_id,'enabled',coalesce(p.enabled,false)) order by f.friend_id)
   from (select case when user_low_id=p_actor then user_high_id else user_low_id end friend_id
     from public.friendships where p_actor in (user_low_id,user_high_id) and active) f
   left join private.scheduling_permissions p on p.user_id=p_actor and p.friend_id=f.friend_id
   where private.account_is_active(f.friend_id) and not private.scheduling_blocked(p_actor,f.friend_id)),'[]'::jsonb),
 'proposals',coalesce((select jsonb_agg(q.value order by q.start_at desc,q.id) from (
   select h.start_at,h.id,jsonb_build_object('id',h.id,'start',h.start_at,'end',h.end_at,'status',h.status,
     'myResponse',mine.response,'version',mine.version,'shareAcceptance',mine.share_acceptance)
     || case when (h.status='confirmed' or (h.status='pending' and peer.response='accepted' and peer.share_acceptance))
       and peer.user_id is not null and private.account_is_active(peer.user_id)
       and exists(select 1 from public.user_profiles u where u.user_id=peer.user_id)
       then jsonb_build_object('peer',(select jsonb_build_object('userId',u.user_id,'nickname',u.nickname,'presetIconKey',u.preset_icon_key)
         from public.user_profiles u where u.user_id=peer.user_id),'peerResponse','accepted') else '{}'::jsonb end
     || coalesce((select jsonb_build_object('feedback',jsonb_build_object('played',f.played,'bothersome',f.bothersome,'privacyConcern',f.privacy_concern))
       from private.scheduling_feedback f where f.user_id=p_actor and f.proposal_id=h.id),'{}'::jsonb) value
   from private.scheduling_proposals h join private.scheduling_responses mine on mine.proposal_id=h.id and mine.user_id=p_actor
   left join private.scheduling_responses peer on peer.proposal_id=h.id and peer.user_id<>p_actor
   order by h.start_at desc,h.id limit 200) q),'[]'::jsonb),
 'notifications',coalesce((select jsonb_agg(q.value order by q.created_at desc,q.id) from (
   select id,created_at,jsonb_build_object('id',id,'proposalId',proposal_id,'kind',kind,'createdAt',created_at) value
   from private.scheduling_notifications where user_id=p_actor and proposal_id is not null order by created_at desc,id limit 200) q),'[]'::jsonb)
 ); $$;

revoke all on function private.scheduling_notify_invitation() from public,anon,authenticated,service_role;
revoke all on function private.scheduling_snapshot(uuid) from public,anon,authenticated,service_role;
