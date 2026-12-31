begin;
select plan(20);

select ok(has_function_privilege('authenticated','public.friend_availability()','execute'),'signed-in caller can load friends'' free time');
select ok(not has_function_privilege('anon','public.friend_availability()','execute'),'anonymous caller cannot load it');
select ok(not has_function_privilege('anon','public.availability_sharing_acknowledge()','execute'),'anonymous caller cannot acknowledge');
select col_hasnt_default('public','user_profiles','availability_sharing_acknowledged_at','new profiles are not acknowledged by default');

-- A: caller. B: friend. C: friend who has not confirmed. D: blocked A. E: deleting. F: former friend.
-- G: not a friend. H: friend blocked by A. I: friend without upcoming free time.
insert into auth.users(id) select ('69000000-0000-4000-8000-0000000000'||n)::uuid from unnest(array['0a','0b','0c','0d','0e','0f','10','11','12']) n;
insert into public.user_profiles(user_id,nickname,preset_icon_key,availability_sharing_acknowledged_at)
 select ('69000000-0000-4000-8000-0000000000'||n)::uuid,n,'leaf.fill',case when n in ('0a','0c') then null else now() end
 from unnest(array['0a','0b','0c','0d','0e','0f','10','11','12']) n;
insert into public.friendships(user_low_id,user_high_id,active,last_operation_id)
 select '69000000-0000-4000-8000-00000000000a',('69000000-0000-4000-8000-0000000000'||n)::uuid,n<>'0f',gen_random_uuid()
 from unnest(array['0b','0c','0d','0e','0f','11','12']) n;
insert into private.safety_blocks(user_id,blocked_user_id) values
 ('69000000-0000-4000-8000-00000000000d','69000000-0000-4000-8000-00000000000a'),
 ('69000000-0000-4000-8000-00000000000a','69000000-0000-4000-8000-000000000011');
insert into public.account_deletion_requests(user_id,idempotency_key,reference,status_token_hash)
 values('69000000-0000-4000-8000-00000000000e','friend-e-request','FRD-E',repeat('e',64));

select set_config('test.base',(date_trunc('day',now())+interval '2 days')::text,true);
select set_config('test.hour',date_trunc('hour',now())::text,true);
-- Rows are inserted as they would look after time has passed.
set local session_replication_role=replica;
insert into public.availability_slots(id,owner_user_id,start_at,end_at,category)
 select gen_random_uuid(),('69000000-0000-4000-8000-0000000000'||n)::uuid,current_setting('test.base')::timestamptz+interval '10 hours',
  current_setting('test.base')::timestamptz+interval '13 hours','game'
 from unnest(array['0a','0b','0c','0d','0e','0f','10','11']) n;
insert into public.availability_slots(id,owner_user_id,start_at,end_at) values
 (gen_random_uuid(),'69000000-0000-4000-8000-00000000000b',current_setting('test.hour')::timestamptz-interval '2 hours',current_setting('test.hour')::timestamptz+interval '3 hours'),
 (gen_random_uuid(),'69000000-0000-4000-8000-00000000000b',current_setting('test.base')::timestamptz+interval '13 hours',current_setting('test.base')::timestamptz+interval '14 hours'),
 (gen_random_uuid(),'69000000-0000-4000-8000-000000000012',current_setting('test.hour')::timestamptz-interval '5 hours',current_setting('test.hour')::timestamptz-interval '3 hours');
set local session_replication_role=origin;

set local role authenticated;
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000a';
select is(public.friend_availability(),'{"acknowledged":false,"friends":[]}'::jsonb,'a caller who has not confirmed sees nobody');
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000b';
select is(public.friend_availability(),'{"acknowledged":true,"friends":[]}'::jsonb,'free time registered before confirming stays hidden from friends');
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000a';
select is(public.availability_sharing_acknowledge(),'{"acknowledged":true}'::jsonb,'acknowledgement answers acknowledged');
select set_config('test.friends',public.friend_availability()::text,true);
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000b';
select is(jsonb_array_length(public.friend_availability()->'friends'),1,'after confirming, the friend sees it');
reset role;

select is(jsonb_array_length(current_setting('test.friends')::jsonb->'friends'),1,'unconfirmed, blocked either way, deleting, former and non friends are left out');
select is(current_setting('test.friends')::jsonb->'friends'->0->>'friendId','69000000-0000-4000-8000-00000000000b','only the eligible friend remains');
select is(jsonb_array_length(current_setting('test.friends')::jsonb->'friends'->0->'intervals'),2,'touching free time is one interval');
select is((current_setting('test.friends')::jsonb->'friends'->0->'intervals'->0->>'start')::timestamptz,
 to_timestamp(floor(extract(epoch from now())/900)*900),'the past part is not returned');
select is((current_setting('test.friends')::jsonb->'friends'->0->'intervals'->1->>'end')::timestamptz,
 current_setting('test.base')::timestamptz+interval '14 hours','time outside the caller''s own free time is returned');
select is((select array_agg(distinct k order by k) from jsonb_array_elements(current_setting('test.friends')::jsonb->'friends') f, jsonb_object_keys(f) k),
 array['friendId','intervals'],'a friend carries only the id and the times');
select is((select array_agg(distinct k order by k) from jsonb_array_elements(current_setting('test.friends')::jsonb->'friends'->0->'intervals') i, jsonb_object_keys(i) k),
 array['end','start'],'a time carries no category or setting');

select ok((select availability_meaning_acknowledged_at is not null and availability_sharing_acknowledged_at is not null from public.user_profiles
 where user_id='69000000-0000-4000-8000-00000000000a'),'confirming sharing confirms hints too');
select ok((select availability_sharing_acknowledged_at is null from public.user_profiles where user_id='69000000-0000-4000-8000-00000000000c'),'acknowledgement changes only the caller');

-- Direct reads stay owner-only.
set local role authenticated;
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000a';
select is((select count(*)::int from public.availability_slots where owner_user_id<>'69000000-0000-4000-8000-00000000000a'),0,'friends'' slots cannot be read directly');
reset role;
update public.friendships set active=false where user_high_id='69000000-0000-4000-8000-00000000000b';
set local role authenticated;
select is(jsonb_array_length(public.friend_availability()->'friends'),0,'a removed friend disappears at the next load');
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000e';
select throws_ok($$select public.friend_availability()$$,'P0001','account_deletion_in_progress','account in deletion cannot load it');
reset role;

select * from finish();
rollback;
