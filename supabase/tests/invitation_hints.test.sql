begin;
select plan(30);

select ok(has_function_privilege('authenticated','public.invitation_hints()','execute'),'signed-in caller can load hints');
select ok(not has_function_privilege('anon','public.invitation_hints()','execute'),'anonymous caller cannot load hints');
select ok(not has_table_privilege('authenticated','private.invitation_hint_daily','select'),'client cannot read the counter');
select ok(not has_table_privilege('authenticated','private.invitation_hint_metrics','select'),'client cannot read the metrics');
select ok(has_table_privilege('service_role','private.invitation_hint_metrics','select'),'service role is granted the metrics');
select columns_are('private','invitation_hint_daily',array['day','responses_with_hints','hints_returned'],'counter keeps no person, time or content');
select col_is_null('public','user_profiles','availability_meaning_acknowledged_at','existing profiles stay unacknowledged');
select col_default_is('public','user_profiles','availability_meaning_acknowledged_at','now()','new profiles are acknowledged on creation');

-- A: host. B, I, J, K: friends with overlaps. C: turned their free time off. D: blocked. E: deleting.
-- F: former friend. G: not a friend. H: overlap shorter than an hour.
insert into auth.users(id) select ('68000000-0000-4000-8000-0000000000'||n)::uuid from unnest(array['0a','0b','0c','0d','0e','0f','01','02','03','04','05']) n;
insert into public.user_profiles(user_id,nickname,preset_icon_key) values
 ('68000000-0000-4000-8000-00000000000a','A','sun.max.fill'),('68000000-0000-4000-8000-00000000000b','B','figure.run'),
 ('68000000-0000-4000-8000-00000000000c','C','leaf.fill'),('68000000-0000-4000-8000-00000000000d','D','leaf.fill'),
 ('68000000-0000-4000-8000-00000000000e','E','leaf.fill'),('68000000-0000-4000-8000-00000000000f','F','leaf.fill'),
 ('68000000-0000-4000-8000-000000000001','G','leaf.fill'),('68000000-0000-4000-8000-000000000002','H','leaf.fill'),
 ('68000000-0000-4000-8000-000000000003','I','leaf.fill'),('68000000-0000-4000-8000-000000000004','J','leaf.fill'),
 ('68000000-0000-4000-8000-000000000005','K','leaf.fill');
update public.user_profiles set availability_meaning_acknowledged_at=null,availability_visible_to_friends=false where user_id='68000000-0000-4000-8000-00000000000c';
-- B never confirmed the former meaning; that no longer hides anything.
update public.user_profiles set availability_meaning_acknowledged_at=null where user_id='68000000-0000-4000-8000-00000000000b';
insert into public.friendships(user_low_id,user_high_id,active,last_operation_id)
 select '68000000-0000-4000-8000-00000000000a'::uuid,f::uuid,f<>'68000000-0000-4000-8000-00000000000f',gen_random_uuid()
 from unnest(array['68000000-0000-4000-8000-00000000000b','68000000-0000-4000-8000-00000000000c','68000000-0000-4000-8000-00000000000d',
  '68000000-0000-4000-8000-00000000000e','68000000-0000-4000-8000-00000000000f']) f;
insert into public.friendships(user_low_id,user_high_id,last_operation_id)
 select f::uuid,'68000000-0000-4000-8000-00000000000a'::uuid,gen_random_uuid()
 from unnest(array['68000000-0000-4000-8000-000000000002','68000000-0000-4000-8000-000000000003','68000000-0000-4000-8000-000000000004','68000000-0000-4000-8000-000000000005']) f;
insert into private.safety_blocks(user_id,blocked_user_id) values('68000000-0000-4000-8000-00000000000d','68000000-0000-4000-8000-00000000000a');
insert into public.account_deletion_requests(user_id,idempotency_key,reference,status_token_hash) values('68000000-0000-4000-8000-00000000000e','hints-e-request','HNT-E',repeat('e',64));

select set_config('test.base',(date_trunc('day',now())+interval '2 days')::text,true);
select set_config('test.now_hour',date_trunc('hour',now())::text,true);
create temp table slot_plan(owner text,from_h numeric,to_h numeric,relative_to text) on commit drop;
insert into slot_plan values
 -- A: around now, a 30-hour block from base, and base+40..44.
 ('0a',-1,3,'now'),('0a',0,30,'base'),('0a',40,44,'base'),
 -- Overlaps with A.
 ('0b',10,13,'base'),('0b',50,52,'base'),
 ('0c',10,13,'base'),('0d',10,13,'base'),('0e',10,13,'base'),('0f',10,13,'base'),('01',10,13,'base'),
 ('02',2,2.75,'base'),
 ('03',4,6,'base'),('03',41,43,'base'),
 ('04',0,30,'base'),
 ('05',-1,3,'now');
-- Slots that began an hour ago are inserted as they would look after time has passed.
set local session_replication_role=replica;
insert into public.availability_slots(id,owner_user_id,start_at,end_at)
select gen_random_uuid(),('68000000-0000-4000-8000-0000000000'||owner)::uuid,
 (case relative_to when 'base' then current_setting('test.base') else current_setting('test.now_hour') end)::timestamptz+make_interval(mins=>(from_h*60)::int),
 (case relative_to when 'base' then current_setting('test.base') else current_setting('test.now_hour') end)::timestamptz+make_interval(mins=>(to_h*60)::int)
from slot_plan;
set local session_replication_role=origin;

-- A recruits I over base+4..5, so I's first overlap is skipped (2.5); a hint hosting with B elsewhere.
set local role authenticated;
set local request.jwt.claim.sub='68000000-0000-4000-8000-00000000000a';
select public.hosting_create(current_setting('test.base')::timestamptz+interval '4 hours',current_setting('test.base')::timestamptz+interval '5 hours',
 'online',null,null,'[{"type":"friend","id":"68000000-0000-4000-8000-000000000003"}]'::jsonb,null,'privateUntilAccepted',gen_random_uuid());
select public.hosting_create(p_start_at=>current_setting('test.base')::timestamptz+interval '60 hours',p_end_at=>current_setting('test.base')::timestamptz+interval '61 hours',
 p_mode=>'online',p_area=>null,p_category=>null,p_targets=>'[{"type":"friend","id":"68000000-0000-4000-8000-00000000000b"}]'::jsonb,
 p_availability_category=>null,p_availability_visibility=>'privateUntilAccepted',p_operation_id=>gen_random_uuid(),p_origin=>'hint');
reset role;
select set_config('test.state',(select md5(string_agg(x,',' order by x)) from (
  select owner_user_id::text||start_at||end_at x from public.availability_slots
  union all select id::text||status||version from public.hostings
  union all select user_low_id::text||user_high_id||active from public.friendships) s),true);

set local role authenticated;
set local request.jwt.claim.sub='68000000-0000-4000-8000-00000000000a';
select set_config('test.hints',public.invitation_hints()::text,true);
reset role;

select is((current_setting('test.hints')::jsonb->>'acknowledged')::boolean,true,'caller gets hints');
select is((select jsonb_agg(h->'friend'->>'nickname') from jsonb_array_elements(current_setting('test.hints')::jsonb->'hints') h),
 '["K","J","B","I"]'::jsonb,'only eligible friends, earliest first');
select is((current_setting('test.hints')::jsonb->'hints'->0->>'start')::timestamptz,to_timestamp(ceil(extract(epoch from now())/900)*900),'a hint never starts before the next quarter hour');
select is((current_setting('test.hints')::jsonb->'hints'->1->>'end')::timestamptz,current_setting('test.base')::timestamptz+interval '24 hours','a long overlap is cut at 24 hours');
select is((current_setting('test.hints')::jsonb->'hints'->2->>'start')::timestamptz,current_setting('test.base')::timestamptz+interval '10 hours','one hint per friend from the earliest overlap');
select is((current_setting('test.hints')::jsonb->'hints'->3->>'start')::timestamptz,current_setting('test.base')::timestamptz+interval '41 hours','an overlap with a recruiting hosting is skipped');
select is((select array_agg(distinct k order by k) from jsonb_array_elements(current_setting('test.hints')::jsonb->'hints') h, jsonb_object_keys(h) k),
 array['end','friend','start'],'a hint carries only the friend and the time');
select is((select array_agg(distinct k order by k) from jsonb_array_elements(current_setting('test.hints')::jsonb->'hints') h, jsonb_object_keys(h->'friend') k),
 array['iconKey','id','nickname'],'the friend carries only id, name and icon');
select ok(current_setting('test.hints') not like '%'||(to_jsonb(current_setting('test.base')::timestamptz+interval '50 hours')#>>'{}')||'%','a friend''s time outside the caller''s free time is not returned');
select is((select md5(string_agg(x,',' order by x)) from (
  select owner_user_id::text||start_at||end_at x from public.availability_slots
  union all select id::text||status||version from public.hostings
  union all select user_low_id::text||user_high_id||active from public.friendships) s),current_setting('test.state'),'free time, hostings and friendships are unchanged');

-- Metrics count responses and hints only.
select is((select responses_with_hints||'/'||hints_returned from private.invitation_hint_daily),'1/4','one response with four hints is counted');
select is((select hint_hostings||'/'||hint_invitations||'/'||manual_hostings||'/'||manual_invitations from private.invitation_hint_metrics
 where day=(now() at time zone 'Asia/Tokyo')::date),'1/1/1/1','metrics separate hint and ordinary hostings with their invitations');
select columns_are('private','invitation_hint_metrics',array['day','responses_with_hints','hints_returned','hint_hostings','hint_invitations',
 'hint_invitations_accepted','manual_hostings','manual_invitations','manual_invitations_accepted'],'metrics hold counts only');

-- Removing the friendship removes the hint at the next load (1.4).
update public.friendships set active=false where user_low_id='68000000-0000-4000-8000-00000000000a' and user_high_id='68000000-0000-4000-8000-00000000000b';
set local role authenticated;
set local request.jwt.claim.sub='68000000-0000-4000-8000-00000000000a';
select ok(public.invitation_hints()::text not like '%"B"%','removed friend gets no hint');
reset role;

-- Hints do not wait for the former confirmation; older app versions may still send it.
update public.user_profiles set availability_meaning_acknowledged_at=null where user_id='68000000-0000-4000-8000-00000000000a';
set local role authenticated;
set local request.jwt.claim.sub='68000000-0000-4000-8000-00000000000a';
select is((select (h->>'acknowledged')||'/'||jsonb_array_length(h->'hints') from (select public.invitation_hints() h) s),'true/3','a caller who never confirmed gets hints');
select is(public.availability_meaning_acknowledge(),'{"acknowledged":true}'::jsonb,'acknowledgement answers acknowledged');
reset role;
select set_config('test.ack',(select availability_meaning_acknowledged_at::text from public.user_profiles where user_id='68000000-0000-4000-8000-00000000000a'),true);
select isnt(current_setting('test.ack'),'','acknowledgement is recorded');
set local role authenticated;
set local request.jwt.claim.sub='68000000-0000-4000-8000-00000000000a';
select lives_ok($$select public.availability_meaning_acknowledge()$$,'acknowledging again succeeds');
reset role;
select is((select availability_meaning_acknowledged_at::text from public.user_profiles where user_id='68000000-0000-4000-8000-00000000000a'),current_setting('test.ack'),'acknowledging again keeps the first time');
select ok((select availability_meaning_acknowledged_at is null from public.user_profiles where user_id='68000000-0000-4000-8000-00000000000c'),'acknowledgement changes only the caller');
select ok((select availability_meaning_acknowledged_at is not null from public.user_profiles where user_id='68000000-0000-4000-8000-000000000003'),'a profile created now is acknowledged');

-- An account in deletion cannot load hints.
set local role authenticated;
set local request.jwt.claim.sub='68000000-0000-4000-8000-00000000000e';
select throws_ok($$select public.invitation_hints()$$,'P0001','account_deletion_in_progress','account in deletion cannot load hints');
reset role;

select * from finish();
rollback;
