-- The invitation notification says who invited and what to do (notification 5.1, backend-hosting 7.5).
-- The content is read when a delivery is claimed and is never stored in the notification tables, so
-- a cancelled hosting, a block or a deleted account since the request leaves nothing to show.

-- Owned by backend-hosting. Null when there is nothing the recipient may still see; the Worker then
-- sends the generic text.
create function private.hosting_notification_content(p_hosting_id uuid,p_recipient uuid)
returns jsonb language sql stable security definer set search_path=''
as $$
 select jsonb_build_object('hostName',p.nickname,'activity',h.activity,'category',h.category)
 from public.hostings h
 join public.hosting_invitations i on i.hosting_id=h.id and i.invitee_user_id=p_recipient
 join public.user_profiles p on p.user_id=h.host_user_id
 where h.id=p_hosting_id and h.status='recruiting' and h.end_at>now()
   and private.account_is_active(h.host_user_id) and not private.safety_blocked(h.host_user_id,p_recipient);
$$;

-- The one place that maps a kind to the requester's content function; requesters keep passing only ids.
create function private.notification_content(p_kind text,p_subject_id uuid,p_recipient uuid)
returns jsonb language sql stable security definer set search_path=''
as $$ select case p_kind when 'hosting_invitation' then private.hosting_notification_content(p_subject_id,p_recipient) end; $$;

revoke all on function private.hosting_notification_content(uuid,uuid),private.notification_content(text,uuid,uuid)
  from public,anon,authenticated,service_role;

-- As in 202612070001, with content added to each claimed delivery. An older Worker ignores the key.
create or replace function public.notification_delivery_claim() returns jsonb language plpgsql security definer set search_path=''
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
     'kind',n.kind,'recipientId',c.recipient_id,
     'content',private.notification_content(n.kind,n.subject_id,c.recipient_id)) order by c.created_at,c.id),'[]'::jsonb)
 into result_value from claimed c join private.notifications n on n.id=c.notification_id;
 return result_value;
end; $$;
