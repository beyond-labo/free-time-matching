begin;
select plan(14);

insert into auth.users(id) values ('69000000-0000-4000-8000-000000000001'),('69000000-0000-4000-8000-000000000002');
insert into public.user_profiles(user_id,nickname,preset_icon_key) values
 ('69000000-0000-4000-8000-000000000001','Host','sun.max.fill'),('69000000-0000-4000-8000-000000000002','Guest','figure.run');
insert into public.friendships(user_low_id,user_high_id,last_operation_id) values
 ('69000000-0000-4000-8000-000000000001','69000000-0000-4000-8000-000000000002',gen_random_uuid());

set local role authenticated;
set local request.jwt.claim.sub='69000000-0000-4000-8000-000000000001';
select set_config('test.id',public.hosting_create(date_trunc('hour',now())+interval '2 hours',date_trunc('hour',now())+interval '5 hours',
 'online',null,null,'[{"type":"friend","id":"69000000-0000-4000-8000-000000000002"}]'::jsonb,null,'privateUntilAccepted','69000000-0000-4000-8000-0000000000a1')->>'id',true);

-- now() is fixed in a transaction, so move the saved rows: the hosting began two hours ago.
reset role;
set local session_replication_role=replica;
update public.hostings set start_at=date_trunc('hour',now())-interval '2 hours',end_at=date_trunc('hour',now())+interval '1 hour' where id=current_setting('test.id')::uuid;
update public.availability_slots set start_at=date_trunc('hour',now())-interval '2 hours',end_at=date_trunc('hour',now())+interval '1 hour' where owner_user_id='69000000-0000-4000-8000-000000000001';
set local session_replication_role=origin;
create function pg_temp.answer(p_status text,p_from interval,p_to interval,p_version integer) returns jsonb language sql as $$
 select public.hosting_respond(current_setting('test.id')::uuid,p_status,case when p_status='declined' then '[]'::jsonb else
  jsonb_build_array(jsonb_build_object('start',date_trunc('hour',now())+p_from,'end',date_trunc('hour',now())+p_to)) end,gen_random_uuid(),p_version) $$;

set local role authenticated;
select is(public.hosting_get(current_setting('test.id')::uuid)->>'status','open','the host sees a started hosting as open');
select throws_ok($$delete from public.availability_slots$$,'23P01','availability_hosting_conflict','free time stays protected while the hosting is open');
set local request.jwt.claim.sub='69000000-0000-4000-8000-000000000002';
select is(public.hosting_snapshot()->0->>'status','open','the invitee sees a started hosting as open');
select throws_ok($$select pg_temp.answer('accepted','-2 hours','-1 hour',1)$$,'23514','hosting_unavailable','time that is over cannot be offered');
select is(pg_temp.answer('accepted','0 hours','1 hour',1)->'myInvitation'->>'status','accepted','the invitee can accept the rest after the start');
select is(pg_temp.answer('accepted','-2 hours','1 hour',2)->'myInvitation'->>'version','3','a range that began earlier but is not over is accepted');
select is(pg_temp.answer('declined',null,null,3)->'myInvitation'->>'status','declined','the invitee can withdraw after the start');
set local request.jwt.claim.sub='69000000-0000-4000-8000-000000000001';
select is(public.hosting_cancel(current_setting('test.id')::uuid,gen_random_uuid(),1)->>'status','cancelled','the host can cancel after the start');

-- Once the end has passed the hosting is expired everywhere.
reset role;
set local session_replication_role=replica;
update public.hostings set status='recruiting',start_at=date_trunc('hour',now())-interval '3 hours',end_at=date_trunc('hour',now()) where id=current_setting('test.id')::uuid;
update public.availability_slots set start_at=date_trunc('hour',now())-interval '3 hours',end_at=date_trunc('hour',now()) where owner_user_id='69000000-0000-4000-8000-000000000001';
set local session_replication_role=origin;
set local role authenticated;
select is(public.hosting_get(current_setting('test.id')::uuid)->>'status','expired','the hosting expires at its end');
select throws_ok($$select public.hosting_cancel(current_setting('test.id')::uuid,gen_random_uuid(),2)$$,'P0002','hosting_unavailable','an expired hosting cannot be cancelled');
select lives_ok($$delete from public.availability_slots$$,'free time is released at the end');
set local request.jwt.claim.sub='69000000-0000-4000-8000-000000000002';
select throws_ok($$select pg_temp.answer('declined',null,null,4)$$,'P0002','hosting_unavailable','an expired hosting cannot be answered');
reset role;
select ok(has_function_privilege('authenticated','public.hosting_respond(uuid,text,jsonb,uuid,integer)','execute') and not has_function_privilege('anon','public.hosting_respond(uuid,text,jsonb,uuid,integer)','execute'),'response privileges are unchanged');
select ok(has_function_privilege('authenticated','public.hosting_cancel(uuid,uuid,integer)','execute') and not has_function_privilege('anon','public.hosting_cancel(uuid,uuid,integer)','execute'),'cancel privileges are unchanged');

select * from finish();
rollback;
