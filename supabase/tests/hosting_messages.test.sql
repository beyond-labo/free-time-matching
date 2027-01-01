begin;
select plan(30);

-- 1 hosts; 2 and 3 accept; 4 never answers; 5 is not invited.
insert into auth.users(id) select ('6a000000-0000-4000-8000-00000000000'||n)::uuid from generate_series(1,5) n;
insert into public.user_profiles(user_id,nickname,preset_icon_key)
 select ('6a000000-0000-4000-8000-00000000000'||n)::uuid,'P'||n,'sun.max.fill' from generate_series(1,5) n;
insert into public.friendships(user_low_id,user_high_id,last_operation_id)
 select '6a000000-0000-4000-8000-000000000001',('6a000000-0000-4000-8000-00000000000'||n)::uuid,gen_random_uuid() from generate_series(2,4) n;
insert into private.notification_devices(token,user_id,environment)
 select repeat(n::text,64),('6a000000-0000-4000-8000-00000000000'||n)::uuid,'sandbox' from generate_series(1,4) n;

create function pg_temp.act(n integer) returns void language sql as $$
 select set_config('request.jwt.claim.sub','6a000000-0000-4000-8000-00000000000'||n,true) $$;
create function pg_temp.hid() returns uuid language sql as $$ select current_setting('test.id')::uuid $$;
create function pg_temp.say(p_body text,p_op uuid default gen_random_uuid()) returns jsonb language sql as $$
 select public.hosting_message_send(pg_temp.hid(),p_body,p_op) $$;
create function pg_temp.answer(p_status text,p_version integer) returns jsonb language sql as $$
 select public.hosting_respond(pg_temp.hid(),p_status,case when p_status='declined' then '[]'::jsonb else
  jsonb_build_array(jsonb_build_object('start',date_trunc('hour',now())+interval '2 hours','end',date_trunc('hour',now())+interval '4 hours')) end,gen_random_uuid(),p_version) $$;

set local role authenticated;
select pg_temp.act(1);
select set_config('test.id',public.hosting_create(date_trunc('hour',now())+interval '2 hours',date_trunc('hour',now())+interval '4 hours','online',null,null,
 '[{"type":"friend","id":"6a000000-0000-4000-8000-000000000002"},{"type":"friend","id":"6a000000-0000-4000-8000-000000000003"},{"type":"friend","id":"6a000000-0000-4000-8000-000000000004"}]'::jsonb,
 null,'privateUntilAccepted',gen_random_uuid())->>'id',true);

select is(public.hosting_messages(pg_temp.hid()),'[]'::jsonb,'the host starts with no messages');
select throws_ok($$select pg_temp.say('hi')$$,'P0002','hosting_unavailable','nobody can read it before the first acceptance');
select pg_temp.act(2);
select throws_ok($$select public.hosting_messages(pg_temp.hid())$$,'P0002','hosting_unavailable','a pending invitee reads nothing');
select pg_temp.answer('accepted',1);
select is(jsonb_array_length(pg_temp.say('遅れるかも','6a000000-0000-4000-8000-0000000000a1')),1,'an accepted invitee writes');
select is(jsonb_array_length(pg_temp.say('遅れるかも','6a000000-0000-4000-8000-0000000000a1')),1,'a replay adds nothing');
select throws_ok($$select pg_temp.say('別の文','6a000000-0000-4000-8000-0000000000a1')$$,'23505','hosting_conflict','an operation is bound to its text');
select throws_ok($$select pg_temp.say(' a')$$,'23514','hosting_unavailable','untrimmed text is refused');
select throws_ok($$select pg_temp.say('')$$,'23514','hosting_unavailable','empty text is refused');
select pg_temp.say('10分くらい');

select pg_temp.act(1);
select is((select jsonb_agg(m->>'body') from jsonb_array_elements(public.hosting_messages(pg_temp.hid())) m),'["遅れるかも","10分くらい"]'::jsonb,'the host reads in order');
select is(public.hosting_messages(pg_temp.hid())->0->'sender'->>'nickname','P2','with the sender');
select is(public.hosting_messages(pg_temp.hid())->0->>'mine','false','and not as their own');
select set_config('test.message',public.hosting_messages(pg_temp.hid())->0->>'id',true);
select pg_temp.act(5);
select throws_ok($$select public.hosting_messages(pg_temp.hid())$$,'P0002','hosting_unavailable','an outsider reads nothing');
select throws_ok($$select pg_temp.say('hi')$$,'P0002','hosting_unavailable','an outsider writes nothing');
select throws_ok($$select public.safety_report_message(current_setting('test.message')::uuid,'spam',gen_random_uuid())$$,'P0002','safety_unavailable','an outsider reports nothing');

reset role;
select is((select count(*)::int from private.notifications where kind='hosting_message'),1,'a run of messages notifies the host once and the unanswered nobody');
select is(private.notification_content('hosting_message',current_setting('test.message')::uuid,'6a000000-0000-4000-8000-000000000001'),'{"senderName":"P2"}'::jsonb,'the push names the sender without the text');
select is(private.notification_content('hosting_message',current_setting('test.message')::uuid,'6a000000-0000-4000-8000-000000000004'),null,'and nothing for someone who cannot read it');

-- Two invitees who know each other only through the host.
set local role authenticated;
select pg_temp.act(3);
select pg_temp.answer('accepted',1);
select is(jsonb_array_length(public.hosting_messages(pg_temp.hid())),2,'a later acceptance reads the earlier messages');
select is(public.safety_report_message(current_setting('test.message')::uuid,'harassment','6a000000-0000-4000-8000-0000000000b1'),'{"reported":true}'::jsonb,'an invitee reports another invitee');
select is(public.safety_report_message(current_setting('test.message')::uuid,'harassment','6a000000-0000-4000-8000-0000000000b1'),'{"reported":true}'::jsonb,'a report can be replayed');
reset role;
select results_eq($$select target_user_id,message_body from private.safety_reports$$,$$select '6a000000-0000-4000-8000-000000000002'::uuid,'遅れるかも'::text$$,'one report keeps the sender and the text');
insert into private.safety_blocks(user_id,blocked_user_id) values('6a000000-0000-4000-8000-000000000003','6a000000-0000-4000-8000-000000000002');
set local role authenticated;
select is(public.hosting_messages(pg_temp.hid()),'[]'::jsonb,'a blocked sender disappears');

select pg_temp.act(2);
select throws_ok($$select public.safety_report_message(current_setting('test.message')::uuid,'spam',gen_random_uuid())$$,'P0002','safety_unavailable','nobody reports their own message');
select pg_temp.answer('declined',2);
select throws_ok($$select public.hosting_messages(pg_temp.hid())$$,'P0002','hosting_unavailable','taking the answer back ends access');
select pg_temp.act(1);
select is(public.hosting_messages(pg_temp.hid()),'[]'::jsonb,'and hides what they wrote');

reset role;
insert into private.hosting_messages(hosting_id,sender_user_id,body,operation_id)
 select pg_temp.hid(),'6a000000-0000-4000-8000-000000000001','x',gen_random_uuid() from generate_series(1,100);
set local role authenticated;
select throws_ok($$select pg_temp.say('101')$$,'23514','hosting_message_limit','one person writes at most 100');
select public.hosting_cancel(pg_temp.hid(),gen_random_uuid(),1);
select throws_ok($$select public.hosting_messages(pg_temp.hid())$$,'P0002','hosting_unavailable','a cancelled hosting closes');
select throws_ok($$select * from private.hosting_messages$$,'42501',null,'the table is not readable');
reset role;
select ok(not has_function_privilege('anon','public.hosting_message_send(uuid,text,uuid)','execute') and not has_function_privilege('anon','public.hosting_messages(uuid)','execute')
 and not has_function_privilege('anon','public.safety_report_message(uuid,text,uuid)','execute'),'anonymous callers are refused');
delete from auth.users where id='6a000000-0000-4000-8000-000000000001';
select is((select count(*)::int from private.hosting_messages),0,'deleting the host deletes the messages');

select * from finish();
rollback;
