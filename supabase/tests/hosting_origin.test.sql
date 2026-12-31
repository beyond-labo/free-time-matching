begin;
select plan(13);

select has_column('public','hostings','origin','hostings record where they came from');
select col_default_is('public','hostings','origin','manual','ordinary is the default');
select is((select count(*)::integer from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='hosting_create'),1,'one create signature for PostgREST');
select ok(has_function_privilege('authenticated','public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text,text)','execute'),'signed-in caller can create');
select ok(not has_function_privilege('anon','public.hosting_create(timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text,text)','execute'),'anonymous caller cannot create');

insert into auth.users(id) values ('67000000-0000-4000-8000-000000000001'),('67000000-0000-4000-8000-000000000002');
insert into public.user_profiles(user_id,nickname,preset_icon_key) values
 ('67000000-0000-4000-8000-000000000001','Host','sun.max.fill'),('67000000-0000-4000-8000-000000000002','Guest','figure.run');
insert into public.friendships(user_low_id,user_high_id,last_operation_id) values
 ('67000000-0000-4000-8000-000000000001','67000000-0000-4000-8000-000000000002',gen_random_uuid());

set local role authenticated;
set local request.jwt.claim.sub='67000000-0000-4000-8000-000000000001';
-- Without origin (as the current Worker and old apps call it) the hosting is ordinary (8.3).
select set_config('test.manual',public.hosting_create(date_trunc('hour',now())+interval '2 hours',date_trunc('hour',now())+interval '3 hours',
 'online',null,'game','[{"type":"friend","id":"67000000-0000-4000-8000-000000000002"}]'::jsonb,null,'privateUntilAccepted','67000000-0000-4000-8000-0000000000a1')->>'id',true);
select set_config('test.hint',public.hosting_create(p_start_at=>date_trunc('hour',now())+interval '4 hours',p_end_at=>date_trunc('hour',now())+interval '5 hours',
 p_mode=>'online',p_area=>null,p_category=>null,p_targets=>'[{"type":"friend","id":"67000000-0000-4000-8000-000000000002"}]'::jsonb,
 p_availability_category=>null,p_availability_visibility=>'privateUntilAccepted',p_operation_id=>'67000000-0000-4000-8000-0000000000a2',p_origin=>'hint')->>'id',true);
select is(public.hosting_create(p_start_at=>date_trunc('hour',now())+interval '4 hours',p_end_at=>date_trunc('hour',now())+interval '5 hours',
 p_mode=>'online',p_area=>null,p_category=>null,p_targets=>'[{"type":"friend","id":"67000000-0000-4000-8000-000000000002"}]'::jsonb,
 p_availability_category=>null,p_availability_visibility=>'privateUntilAccepted',p_operation_id=>'67000000-0000-4000-8000-0000000000a2',p_origin=>'hint')->>'id',
 current_setting('test.hint'),'hint retry returns the same hosting');
select throws_ok($$select public.hosting_create(date_trunc('hour',now())+interval '4 hours',date_trunc('hour',now())+interval '5 hours',
 'online',null,null,'[{"type":"friend","id":"67000000-0000-4000-8000-000000000002"}]'::jsonb,null,'privateUntilAccepted','67000000-0000-4000-8000-0000000000a2')$$,
 '23505','hosting_conflict','retry without the hint is a different request');
select throws_ok($$select public.hosting_create(date_trunc('hour',now())+interval '6 hours',date_trunc('hour',now())+interval '7 hours',
 'online',null,null,'[{"type":"friend","id":"67000000-0000-4000-8000-000000000002"}]'::jsonb,null,'privateUntilAccepted',gen_random_uuid(),'suggested')$$,
 '23514','hosting_unavailable','unknown origin is rejected');
select ok(public.hosting_snapshot()::text not like '%origin%' and public.hosting_get(current_setting('test.hint')::uuid)::text not like '%origin%','host projections carry no origin');
set local request.jwt.claim.sub='67000000-0000-4000-8000-000000000002';
select ok(public.hosting_snapshot()::text not like '%origin%' and public.hosting_get(current_setting('test.hint')::uuid)::text not like '%origin%','invitee projections carry no origin');
reset role;

select is((select origin from public.hostings where id=current_setting('test.manual')::uuid),'manual','absent origin is saved as ordinary');
select is((select origin from public.hostings where id=current_setting('test.hint')::uuid),'hint','hint is saved on the host''s hosting');
select is((select count(*)::integer from public.hosting_invitations where hosting_id=current_setting('test.hint')::uuid),1,'a hint hosting invites like any other');

select * from finish();
rollback;
