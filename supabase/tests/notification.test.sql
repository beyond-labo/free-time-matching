begin;
select plan(39);

-- Privileges: the outbox is never a client API.
select table_privs_are('private','notifications','authenticated',array[]::text[],'notifications are private');
select table_privs_are('private','notification_devices','authenticated',array[]::text[],'device tokens are private');
select table_privs_are('private','notification_deliveries','authenticated',array[]::text[],'deliveries are private');
select ok(not has_function_privilege('authenticated','private.notification_request(uuid,text,text,uuid)','execute'),'client cannot request notifications');
select ok(not has_function_privilege('authenticated','private.notification_withdraw(text,uuid)','execute'),'client cannot withdraw notifications');
select ok(not has_function_privilege('authenticated','public.notification_delivery_claim()','execute'),'client cannot claim deliveries');
select ok(not has_function_privilege('authenticated','public.notification_delivery_finish(uuid,text)','execute'),'client cannot finish deliveries');
select ok(not has_function_privilege('anon','public.notification_device(text,text,boolean)','execute'),'anonymous caller cannot register devices');
select ok(has_function_privilege('service_role','public.notification_delivery_claim()','execute'),'worker can claim deliveries');

insert into auth.users(id) values
 ('63000000-0000-4000-8000-000000000001'),('63000000-0000-4000-8000-000000000002'),
 ('63000000-0000-4000-8000-000000000003'),('63000000-0000-4000-8000-000000000004');
insert into public.user_profiles(user_id,nickname,preset_icon_key) values
 ('63000000-0000-4000-8000-000000000001','One','sun.max.fill'),
 ('63000000-0000-4000-8000-000000000002','Two','figure.run'),
 ('63000000-0000-4000-8000-000000000003','Three','leaf.fill'),
 ('63000000-0000-4000-8000-000000000004','Four','leaf.fill');

-- Device registration.
set local role authenticated;
set local request.jwt.claim.sub='63000000-0000-4000-8000-000000000001';
select is(public.notification_device(repeat('a',64),'sandbox',true),'{"enabled":true}'::jsonb,'response carries only the enabled flag');
select throws_ok($$select public.notification_device('ABC','sandbox',true)$$,'23514','notification_invalid','malformed token is rejected');
select throws_ok($$select public.notification_device(repeat('a',64),'staging',true)$$,'23514','notification_invalid','unknown environment is rejected');
select throws_ok($$select public.notification_device(repeat('a',64),'sandbox',null)$$,'23514','notification_invalid','missing enabled flag is rejected');
set local request.jwt.claim.sub='63000000-0000-4000-8000-000000000002';
select public.notification_device(repeat('b',64),'production',true);
reset role;

-- Requests.
select throws_ok($$select private.notification_request('63000000-0000-4000-8000-000000000001','proposal','hosting',gen_random_uuid())$$,
 '23514','notification_kind_invalid','unknown kind is rejected');
select throws_ok($$select private.notification_request('63000000-0000-4000-8000-000000000001','hosting_invitation','proposal',gen_random_uuid())$$,
 '23514','notification_kind_invalid','subject type must match the kind');
select private.notification_request('63000000-0000-4000-8000-000000000001','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a1');
select private.notification_request('63000000-0000-4000-8000-000000000001','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a1');
select is((select count(*)::integer from private.notifications where subject_id='63000000-0000-4000-8000-0000000000a1'),1,'same request is stored once');
select is((select count(*)::integer from private.notification_deliveries q join private.notifications n on n.id=q.notification_id
 where n.subject_id='63000000-0000-4000-8000-0000000000a1'),1,'one delivery per enabled device');
select private.notification_request('63000000-0000-4000-8000-000000000003','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a1');
select is((select count(*)::integer from private.notifications where recipient_id='63000000-0000-4000-8000-000000000003'),1,'recipient without device still gets the notification');
select is((select count(*)::integer from private.notification_deliveries where recipient_id='63000000-0000-4000-8000-000000000003'),0,'recipient without device gets no delivery');
insert into public.account_deletion_requests(user_id,idempotency_key,reference,status_token_hash) values('63000000-0000-4000-8000-000000000004','notification-4','NTF-4',repeat('4',64));
select lives_ok($$select private.notification_request('63000000-0000-4000-8000-000000000004','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a1')$$,'inactive recipient does not fail the requester');
select is((select count(*)::integer from private.notifications where recipient_id='63000000-0000-4000-8000-000000000004'),0,'inactive recipient gets nothing');
set local role authenticated;
set local request.jwt.claim.sub='63000000-0000-4000-8000-000000000004';
select throws_ok($$select public.notification_device(repeat('d',64),'sandbox',true)$$,'P0001','account_deletion_in_progress','account in deletion cannot register a device');
reset role;

-- A device registered after the request receives nothing for it.
set local role authenticated;
set local request.jwt.claim.sub='63000000-0000-4000-8000-000000000003';
select public.notification_device(repeat('c',64),'sandbox',true);
reset role;
select is((select count(*)::integer from private.notification_deliveries where recipient_id='63000000-0000-4000-8000-000000000003'),0,'later device does not receive an earlier request');

-- Withdraw stops undelivered deliveries of the subject only.
select private.notification_request('63000000-0000-4000-8000-000000000002','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a2');
select private.notification_withdraw('hosting','63000000-0000-4000-8000-0000000000a2');
select is((select status from private.notification_deliveries where recipient_id='63000000-0000-4000-8000-000000000002'),'stopped','withdraw stops the subject''s deliveries');
select is((select status from private.notification_deliveries where recipient_id='63000000-0000-4000-8000-000000000001'),'pending','withdraw leaves other subjects alone');

-- Claim and finish.
select set_config('test.claim',public.notification_delivery_claim()::text,true);
select is(current_setting('test.claim')::jsonb,jsonb_build_array(jsonb_build_object(
 'id',(select id from private.notification_deliveries where recipient_id='63000000-0000-4000-8000-000000000001'),
 'token',repeat('a',64),'environment','sandbox','kind','hosting_invitation','recipientId','63000000-0000-4000-8000-000000000001','content',null)),
 'claim returns token, kind and recipient, and no content for a subject that does not exist');
select is(jsonb_array_length(public.notification_delivery_claim()),0,'live lease prevents a duplicate claim');
select public.notification_delivery_finish((current_setting('test.claim')::jsonb->0->>'id')::uuid,'retry');
select is(jsonb_array_length(public.notification_delivery_claim()),1,'retry returns the delivery to the queue');
select public.notification_delivery_finish((current_setting('test.claim')::jsonb->0->>'id')::uuid,'sent');
select is((select status from private.notification_deliveries where id=(current_setting('test.claim')::jsonb->0->>'id')::uuid),'sent','sent is recorded');
select throws_ok($$select public.notification_delivery_finish(gen_random_uuid(),'lost')$$,'23514','notification_invalid','unknown outcome is rejected');

-- invalid_token disables the token regardless of owner and stops its queue.
select private.notification_request('63000000-0000-4000-8000-000000000001','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a3');
select private.notification_request('63000000-0000-4000-8000-000000000001','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a4');
select set_config('test.claim',(public.notification_delivery_claim()->0)::text,true);
select public.notification_delivery_finish((current_setting('test.claim')::jsonb->>'id')::uuid,'invalid_token');
select ok(not (select enabled from private.notification_devices where token=repeat('a',64)),'invalid token disables the device');
select is((select count(*)::integer from private.notification_deliveries where token=repeat('a',64) and status in ('pending','leased')),0,'invalid token stops its undelivered queue');

-- Ownership transfer and stale sign-out.
select private.notification_request('63000000-0000-4000-8000-000000000003','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a5');
set local role authenticated;
set local request.jwt.claim.sub='63000000-0000-4000-8000-000000000001';
select public.notification_device(repeat('c',64),'sandbox',true);
reset role;
select is((select user_id from private.notification_devices where token=repeat('c',64)),'63000000-0000-4000-8000-000000000001'::uuid,'token moves to the new owner');
select is((select status from private.notification_deliveries where token=repeat('c',64) and recipient_id='63000000-0000-4000-8000-000000000003'),'stopped','previous owner''s queue is stopped on transfer');
set local role authenticated;
set local request.jwt.claim.sub='63000000-0000-4000-8000-000000000003';
select is(public.notification_device(repeat('c',64),'sandbox',false),'{"enabled":false}'::jsonb,'stale sign-out answers disabled');
reset role;
select ok((select enabled from private.notification_devices where token=repeat('c',64)),'stale sign-out does not disable the new owner');

-- Claim sweeps deliveries whose device no longer matches.
select private.notification_request('63000000-0000-4000-8000-000000000001','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a6');
update private.notification_devices set environment='production' where token=repeat('c',64);
select is(jsonb_array_length(public.notification_delivery_claim()),0,'environment change stops the old delivery');

-- Deletion request stops devices and the queue.
update private.notification_devices set environment='sandbox' where token=repeat('c',64);
select private.notification_request('63000000-0000-4000-8000-000000000001','hosting_invitation','hosting','63000000-0000-4000-8000-0000000000a7');
insert into public.account_deletion_requests(user_id,idempotency_key,reference,status_token_hash) values('63000000-0000-4000-8000-000000000001','notification-1','NTF-1',repeat('1',64));
select ok(not (select enabled from private.notification_devices where token=repeat('c',64)),'deletion request disables devices');
select is((select count(*)::integer from private.notification_deliveries where recipient_id='63000000-0000-4000-8000-000000000001' and status in ('pending','leased')),0,'deletion request stops the queue');

select * from finish();
rollback;
