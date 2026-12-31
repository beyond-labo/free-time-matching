begin;
select plan(27);

select ok(has_function_privilege('authenticated','public.friend_availability()','execute'),'signed-in caller can load friends'' free time');
select ok(not has_function_privilege('anon','public.friend_availability()','execute'),'anonymous caller cannot load it');
select ok(not has_function_privilege('anon','public.availability_sharing_acknowledge()','execute'),'anonymous caller cannot acknowledge');
select ok(not has_function_privilege('anon','public.availability_visibility_set(boolean)','execute'),'anonymous caller cannot change visibility');
select col_not_null('public','user_profiles','availability_visible_to_friends','visibility is always decided');
select col_default_is('public','user_profiles','availability_visible_to_friends','true','existing and new profiles show their free time');

-- A: caller. B: friend. C: friend who turned it off. D: blocked A. E: deleting. F: former friend.
-- G: not a friend. H: friend blocked by A. I: friend without upcoming free time.
insert into auth.users(id) select ('69000000-0000-4000-8000-0000000000'||n)::uuid from unnest(array['0a','0b','0c','0d','0e','0f','10','11','12']) n;
insert into public.user_profiles(user_id,nickname,preset_icon_key,availability_visible_to_friends)
 select ('69000000-0000-4000-8000-0000000000'||n)::uuid,n,'leaf.fill',n<>'0c'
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
-- Nobody has read the notice yet: it gates nothing.
select set_config('test.friends',public.friend_availability()::text,true);
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000b';
select is(jsonb_array_length(public.friend_availability()->'friends'),1,'the friend sees the caller''s free time without any confirmation');
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000c';
select is(jsonb_array_length(public.friend_availability()->'friends'),1,'a person who turned it off still sees friends'' free time');
select is((public.friend_availability()->>'visible')::boolean,false,'and is told that theirs is off');
reset role;

select is(jsonb_array_length(current_setting('test.friends')::jsonb->'friends'),1,'turned off, blocked either way, deleting, former and non friends are left out');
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

select is(current_setting('test.friends')::jsonb-'friends','{"acknowledged":false,"visible":true}'::jsonb,'the caller learns that the notice is unread and their own setting');

-- The notice and the setting change only the caller.
set local role authenticated;
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000a';
select is(public.availability_sharing_acknowledge(),'{"acknowledged":true}'::jsonb,'the notice is recorded');
select is((public.friend_availability()->>'acknowledged')::boolean,true,'and not offered again');
select is(public.availability_visibility_set(false),'{"visible":false}'::jsonb,'the caller turns it off');
select throws_ok($$select public.availability_visibility_set(null)$$,'P0001','availability_visibility_invalid','a missing value is refused');
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000b';
select is(jsonb_array_length(public.friend_availability()->'friends'),0,'the friend no longer sees it at the next load');
set local request.jwt.claim.sub='69000000-0000-4000-8000-00000000000a';
select is(public.availability_visibility_set(true),'{"visible":true}'::jsonb,'the caller turns it on again');
reset role;
select is((select count(*)::int from public.user_profiles where user_id::text like '69000000-%' and user_id<>'69000000-0000-4000-8000-00000000000a'
 and (availability_sharing_acknowledged_at is not null or availability_visible_to_friends<>(user_id<>'69000000-0000-4000-8000-00000000000c'))),0,'other people''s notice and setting are unchanged');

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
