begin;
select plan(30);

-- Nothing of automatic scheduling is left (7.2, 7.6).
select is((select count(*)::integer from pg_tables where schemaname='private' and tablename like 'scheduling\_%'),0,'no automatic scheduling table is left');
select is((select count(*)::integer from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='public' and p.proname like 'automatic\_scheduling\_%') or (n.nspname='private' and p.proname like 'scheduling\_%')),0,'no automatic scheduling function is left');
select is((select count(*)::integer from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname like '%\_before\_scheduling'),0,'no renamed implementation is left');
select is((select count(*)::integer from pg_trigger where not tgisinternal and tgname like 'scheduling\_%'),0,'no automatic scheduling trigger is left');

-- The eight functions are back under their own names with their privileges (7.4).
select ok(has_function_privilege('authenticated','public.availability_union_interval(timestamptz,timestamptz,text,text,uuid)','execute'),'signed-in caller can add free time');
select ok(not has_function_privilege('anon','public.availability_union_interval(timestamptz,timestamptz,text,text,uuid)','execute'),'anonymous caller cannot add free time');
select ok(has_function_privilege('authenticated','public.availability_subtract_interval(timestamptz,timestamptz,uuid)','execute'),'signed-in caller can remove free time');
select ok(not has_function_privilege('anon','public.availability_subtract_interval(timestamptz,timestamptz,uuid)','execute'),'anonymous caller cannot remove free time');
select ok(has_function_privilege('authenticated','public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text,text)','execute'),'signed-in caller can create a hosting');
select ok(not has_function_privilege('anon','public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text,text)','execute'),'anonymous caller cannot create a hosting');
select ok(not has_function_privilege('service_role','public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text,text)','execute'),'service role still cannot create a hosting');
select ok(has_function_privilege('authenticated','public.hosting_respond(uuid,text,jsonb,uuid,integer)','execute'),'signed-in caller can respond');
select ok(not has_function_privilege('anon','public.hosting_respond(uuid,text,jsonb,uuid,integer)','execute'),'anonymous caller cannot respond');
select ok(has_function_privilege('authenticated','public.hosting_cancel(uuid,uuid,integer)','execute'),'signed-in caller can cancel');
select ok(not has_function_privilege('anon','public.hosting_cancel(uuid,uuid,integer)','execute'),'anonymous caller cannot cancel');
select ok(has_function_privilege('authenticated','public.send_friend_request(text,uuid)','execute'),'signed-in caller can send a request');
select ok(not has_function_privilege('anon','public.send_friend_request(text,uuid)','execute'),'anonymous caller cannot send a request');
select ok(has_function_privilege('authenticated','public.transition_friend_request(uuid,text,uuid,integer)','execute'),'signed-in caller can answer a request');
select ok(not has_function_privilege('anon','public.transition_friend_request(uuid,text,uuid,integer)','execute'),'anonymous caller cannot answer a request');
select ok(has_function_privilege('authenticated','public.remove_friendship(uuid,uuid,integer)','execute'),'signed-in caller can remove a friend');
select ok(not has_function_privilege('anon','public.remove_friendship(uuid,uuid,integer)','execute'),'anonymous caller cannot remove a friend');
select is((select count(*)::integer from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='hosting_create'),1,'one create signature for PostgREST');

-- The functions work under their own names; blocks keep being refused by Safety (7.4).
insert into auth.users(id) values('69000000-0000-4000-8000-000000000001'),('69000000-0000-4000-8000-000000000002'),('69000000-0000-4000-8000-000000000003');
insert into public.user_profiles(user_id,nickname,preset_icon_key) values
 ('69000000-0000-4000-8000-000000000001','Host','sun.max.fill'),('69000000-0000-4000-8000-000000000002','Guest','figure.run'),
 ('69000000-0000-4000-8000-000000000003','Blocked','leaf.fill');
insert into public.friendships(user_low_id,user_high_id,last_operation_id) values
 ('69000000-0000-4000-8000-000000000001','69000000-0000-4000-8000-000000000002',gen_random_uuid()),
 ('69000000-0000-4000-8000-000000000001','69000000-0000-4000-8000-000000000003',gen_random_uuid());
insert into private.safety_blocks(user_id,blocked_user_id) values('69000000-0000-4000-8000-000000000003','69000000-0000-4000-8000-000000000001');

set local role authenticated;
set local request.jwt.claim.sub='69000000-0000-4000-8000-000000000001';
select lives_ok($$select public.availability_union_interval(date_trunc('hour',now())+interval '30 hours',date_trunc('hour',now())+interval '32 hours',null,'privateUntilAccepted',gen_random_uuid())$$,'free time can be added');
select lives_ok($$select public.availability_subtract_interval(date_trunc('hour',now())+interval '31 hours',date_trunc('hour',now())+interval '32 hours',gen_random_uuid())$$,'free time can be removed');
select set_config('test.hosting',public.hosting_create(date_trunc('hour',now())+interval '2 hours',date_trunc('hour',now())+interval '3 hours',
 'online',null,null,'[{"type":"friend","id":"69000000-0000-4000-8000-000000000002"}]'::jsonb,null,'privateUntilAccepted',gen_random_uuid())->>'id',true);
select isnt(current_setting('test.hosting'),'','a hosting can be created without origin');
select throws_ok($$select public.hosting_create(date_trunc('hour',now())+interval '4 hours',date_trunc('hour',now())+interval '5 hours',
 'online',null,null,'[{"type":"friend","id":"69000000-0000-4000-8000-000000000003"}]'::jsonb,null,'privateUntilAccepted',gen_random_uuid())$$,
 '42501',null,'a blocked friend cannot be invited');
set local request.jwt.claim.sub='69000000-0000-4000-8000-000000000002';
select is(public.hosting_respond(current_setting('test.hosting')::uuid,'accepted',
 jsonb_build_array(jsonb_build_object('start',date_trunc('hour',now())+interval '2 hours','end',date_trunc('hour',now())+interval '3 hours')),
 gen_random_uuid(),1)->'myInvitation'->>'status','accepted','the invitee can respond');
set local request.jwt.claim.sub='69000000-0000-4000-8000-000000000001';
select is(public.hosting_cancel(current_setting('test.hosting')::uuid,gen_random_uuid(),1)->>'status','cancelled','the host can cancel');
select lives_ok($$select public.remove_friendship('69000000-0000-4000-8000-000000000002',gen_random_uuid(),1)$$,'a friend can be removed');
reset role;
select ok(not (select active from public.friendships where user_low_id='69000000-0000-4000-8000-000000000001' and user_high_id='69000000-0000-4000-8000-000000000002'),'the friendship is inactive');

select * from finish();
rollback;
