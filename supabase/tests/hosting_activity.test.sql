begin;
select plan(13);

select has_column('public','hostings','activity','hostings can carry free text');
select is((select count(*)::integer from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='hosting_create'),1,'one create signature for PostgREST');
select ok(not has_function_privilege('anon','public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text,text)','execute'),'anonymous caller cannot create');

insert into auth.users(id) values ('68000000-0000-4000-8000-000000000001'),('68000000-0000-4000-8000-000000000002');
insert into public.user_profiles(user_id,nickname,preset_icon_key) values
 ('68000000-0000-4000-8000-000000000001','Host','sun.max.fill'),('68000000-0000-4000-8000-000000000002','Guest','figure.run');
insert into public.friendships(user_low_id,user_high_id,last_operation_id) values
 ('68000000-0000-4000-8000-000000000001','68000000-0000-4000-8000-000000000002',gen_random_uuid());

create function pg_temp.invite(p_category text,p_activity text,p_operation uuid) returns jsonb language sql as $$
 select public.hosting_create(p_start_at=>date_trunc('hour',now())+interval '2 hours',p_end_at=>date_trunc('hour',now())+interval '3 hours',
  p_mode=>'online',p_area=>null,p_category=>p_category,p_targets=>'[{"type":"friend","id":"68000000-0000-4000-8000-000000000002"}]'::jsonb,
  p_availability_category=>null,p_availability_visibility=>'privateUntilAccepted',p_operation_id=>p_operation,p_activity=>p_activity) $$;

set local role authenticated;
set local request.jwt.claim.sub='68000000-0000-4000-8000-000000000001';
select set_config('test.free',pg_temp.invite(null,'新しいボドゲ','68000000-0000-4000-8000-0000000000a1')::text,true);
select is(current_setting('test.free')::jsonb->>'activity','新しいボドゲ','host sees the free text');
select is(pg_temp.invite(null,'新しいボドゲ','68000000-0000-4000-8000-0000000000a1')->>'id',current_setting('test.free')::jsonb->>'id','retry returns the same hosting');
select throws_ok($$select pg_temp.invite(null,'映画','68000000-0000-4000-8000-0000000000a1')$$,'23505','hosting_conflict','retry with other text is a different request');
select throws_ok($$select pg_temp.invite('game','映画',gen_random_uuid())$$,'23514','hosting_unavailable','category and free text are exclusive');
select throws_ok($$select pg_temp.invite(null,'',gen_random_uuid())$$,'23514','hosting_unavailable','empty text is rejected');
select throws_ok($$select pg_temp.invite(null,' 映画',gen_random_uuid())$$,'23514','hosting_unavailable','untrimmed text is rejected');
select throws_ok($$select pg_temp.invite(null,repeat('a',401),gen_random_uuid())$$,'23514','hosting_unavailable','oversized text is rejected');
select is(pg_temp.invite('game',null,'68000000-0000-4000-8000-0000000000a2')->'activity','null'::jsonb,'a preset category has no free text');
set local request.jwt.claim.sub='68000000-0000-4000-8000-000000000002';
select is(public.hosting_get((current_setting('test.free')::jsonb->>'id')::uuid)->>'activity','新しいボドゲ','invitee sees the free text');
reset role;
select is((select payload ? 'activity' from private.hosting_operations where operation_id='68000000-0000-4000-8000-0000000000a2'),false,'the saved request is unchanged without free text');

select * from finish();
rollback;
