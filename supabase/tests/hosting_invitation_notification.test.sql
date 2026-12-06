begin;
select plan(13);

select has_trigger('public','hosting_invitations','hosting_invitation_notify','invitation insert requests the receive notification');
select hasnt_trigger('public','hosting_invitations','scheduling_notify_hosting_invitation','automatic scheduling outbox no longer owns invitations');
select has_trigger('public','hostings','hosting_notification_withdraw','hosting delete withdraws its notifications');

insert into auth.users(id) values
 ('62000000-0000-4000-8000-000000000001'),('62000000-0000-4000-8000-000000000002'),
 ('62000000-0000-4000-8000-000000000003'),('62000000-0000-4000-8000-000000000004');
insert into public.user_profiles(user_id,nickname,preset_icon_key) values
 ('62000000-0000-4000-8000-000000000001','Host','sun.max.fill'),
 ('62000000-0000-4000-8000-000000000002','Guest','figure.run'),
 ('62000000-0000-4000-8000-000000000003','NoDevice','leaf.fill'),
 ('62000000-0000-4000-8000-000000000004','Stranger','leaf.fill');
insert into public.friendships(user_low_id,user_high_id,last_operation_id) values
 ('62000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002',gen_random_uuid()),
 ('62000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000003',gen_random_uuid());

set local role authenticated;
set local request.jwt.claim.sub='62000000-0000-4000-8000-000000000002';
select public.automatic_scheduling_device(repeat('c',64),'sandbox',true);
set local request.jwt.claim.sub='62000000-0000-4000-8000-000000000001';
select public.automatic_scheduling_device(repeat('d',64),'sandbox',true);

-- A rejected create (stranger is not a friend) leaves no notification behind.
select throws_ok($$select public.hosting_create(
 date_trunc('hour',now())+interval '2 hours',date_trunc('hour',now())+interval '3 hours','online',null,null,
 '[{"type":"friend","id":"62000000-0000-4000-8000-000000000002"},{"type":"friend","id":"62000000-0000-4000-8000-000000000004"}]'::jsonb,
 null,'privateUntilAccepted','62000000-0000-4000-8000-000000000030')$$,'42501',null,'non-friend target rejects the whole create');
select set_config('test.hosting_id',public.hosting_create(
 date_trunc('hour',now())+interval '2 hours',date_trunc('hour',now())+interval '3 hours','online',null,'game',
 '[{"type":"friend","id":"62000000-0000-4000-8000-000000000002"},{"type":"friend","id":"62000000-0000-4000-8000-000000000003"}]'::jsonb,
 null,'privateUntilAccepted','62000000-0000-4000-8000-000000000031')->>'id',true);
-- Replaying the same operation must not add notifications.
select public.hosting_create(
 date_trunc('hour',now())+interval '2 hours',date_trunc('hour',now())+interval '3 hours','online',null,'game',
 '[{"type":"friend","id":"62000000-0000-4000-8000-000000000002"},{"type":"friend","id":"62000000-0000-4000-8000-000000000003"}]'::jsonb,
 null,'privateUntilAccepted','62000000-0000-4000-8000-000000000031');

set local request.jwt.claim.sub='62000000-0000-4000-8000-000000000002';
select is(public.automatic_scheduling_snapshot()->'notifications','[]'::jsonb,'automatic scheduling snapshot does not expose invitation notifications');

reset role;
select is((select count(*)::integer from private.notifications where kind='hosting_invitation'),2,'each invitee gets exactly one notification, also after replay and a failed create');
select is((select array_agg(recipient_id order by recipient_id) from private.notifications where kind='hosting_invitation'),
 array['62000000-0000-4000-8000-000000000002','62000000-0000-4000-8000-000000000003']::uuid[],'host is never notified of their own invitation');
select ok((select bool_and(subject_type='hosting' and subject_id=current_setting('test.hosting_id')::uuid) from private.notifications),'invitation notification references the hosting only');
select is((select count(*)::integer from private.scheduling_notifications),0,'invitations no longer enter the automatic scheduling outbox');
select is((select count(*)::integer from private.notification_deliveries),1,'only the enabled device of an invitee gets a delivery');
select is((select recipient_id from private.notification_deliveries),'62000000-0000-4000-8000-000000000002'::uuid,'delivery goes to the invitee');
select is(public.notification_delivery_claim(),
 jsonb_build_array(jsonb_build_object('id',(select id from private.notification_deliveries),'token',repeat('c',64),'environment','sandbox',
   'kind','hosting_invitation','recipientId','62000000-0000-4000-8000-000000000002')),
 'claim hands the worker the kind and recipient without hosting content');
select public.notification_delivery_finish((select id from private.notification_deliveries),'retry');
delete from public.hostings where id=current_setting('test.hosting_id')::uuid;
select is((select status from private.notification_deliveries),'stopped','deleting the hosting stops its undelivered notification');

select * from finish();
rollback;
