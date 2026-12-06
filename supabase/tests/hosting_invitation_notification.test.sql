begin;
select plan(13);

select has_trigger('public','hosting_invitations','scheduling_notify_hosting_invitation','invitation insert schedules the receive notification');
select col_is_null('private','scheduling_notifications','proposal_id','invitation notifications have no proposal');
select table_privs_are('private','scheduling_notifications','authenticated',array[]::text[],'notification rows stay private');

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
select is((select count(*)::integer from private.scheduling_notifications where kind='invitation'),2,'each invitee gets exactly one notification, also after replay and a failed create');
select is((select array_agg(user_id order by user_id) from private.scheduling_notifications where kind='invitation'),
 array['62000000-0000-4000-8000-000000000002','62000000-0000-4000-8000-000000000003']::uuid[],'host is never notified of their own invitation');
select ok((select bool_and(hosting_id=current_setting('test.hosting_id')::uuid and proposal_id is null) from private.scheduling_notifications where kind='invitation'),'invitation notification references the hosting only');
select is((select count(*)::integer from private.scheduling_deliveries),1,'only the enabled device of an invitee gets a delivery');
select is((select recipient_id from private.scheduling_deliveries),'62000000-0000-4000-8000-000000000002'::uuid,'delivery goes to the invitee');
select is(public.automatic_scheduling_delivery_claim(),
 jsonb_build_array(jsonb_build_object('id',(select id from private.scheduling_deliveries),'token',repeat('c',64),'environment','sandbox','kind','invitation')),
 'claim hands the worker the invitation kind without hosting content');
select throws_ok($$insert into private.scheduling_notifications(user_id,kind) values('62000000-0000-4000-8000-000000000002','invitation')$$,
 '23514',null,'invitation notification requires a hosting');
select throws_ok($$insert into private.scheduling_notifications(user_id,hosting_id,kind) values('62000000-0000-4000-8000-000000000002',current_setting('test.hosting_id')::uuid,'proposal')$$,
 '23514',null,'proposal kinds cannot point at a hosting');

select * from finish();
rollback;
