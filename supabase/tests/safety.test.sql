begin;
select plan(65);

-- Privileges: Safety data is reachable only through the RPCs.
select table_privs_are('private','safety_blocks','authenticated',array[]::text[],'blocks are private');
select table_privs_are('private','safety_reports','authenticated',array[]::text[],'reports are private');
select table_privs_are('private','safety_operations','authenticated',array[]::text[],'operations are private');
select ok(not has_function_privilege('anon','public.safety_block(uuid,uuid)','execute'),'anonymous caller cannot block');
select ok(not has_function_privilege('authenticated','private.safety_blocked(uuid,uuid)','execute'),'client cannot call the judgement');
select ok(not has_function_privilege('authenticated','private.safety_apply_block(uuid,uuid)','execute'),'client cannot apply effects');
select ok(has_function_privilege('authenticated','public.safety_report(uuid,text,uuid,uuid)','execute'),'signed-in caller can report');
select has_trigger('public','friendships','safety_friendship_block_guard','friendship guard is Safety''s');
select hasnt_trigger('public','friendships','scheduling_friendship_block_guard','old friendship guard is gone');
select has_trigger('public','hosting_invitations','safety_invitation_block_guard','invitation guard is Safety''s');

insert into auth.users(id) values
 ('64000000-0000-4000-8000-000000000001'),('64000000-0000-4000-8000-000000000002'),
 ('64000000-0000-4000-8000-000000000003'),('64000000-0000-4000-8000-000000000004'),
 ('64000000-0000-4000-8000-000000000005'),('64000000-0000-4000-8000-000000000006');
insert into public.user_profiles(user_id,nickname,preset_icon_key) values
 ('64000000-0000-4000-8000-000000000001','One','sun.max.fill'),
 ('64000000-0000-4000-8000-000000000002','Two','figure.run'),
 ('64000000-0000-4000-8000-000000000003','Three','leaf.fill'),
 ('64000000-0000-4000-8000-000000000004','Four','leaf.fill'),
 ('64000000-0000-4000-8000-000000000005','Five','leaf.fill'),
 ('64000000-0000-4000-8000-000000000006','Six','leaf.fill');
-- 1-2 friends, 1-3 former friends, 4 asked 1, 5 has no contact, 1-6 friends (old path).
insert into public.friendships(user_low_id,user_high_id,active,last_operation_id) values
 ('64000000-0000-4000-8000-000000000001','64000000-0000-4000-8000-000000000002',true,gen_random_uuid()),
 ('64000000-0000-4000-8000-000000000001','64000000-0000-4000-8000-000000000003',false,gen_random_uuid()),
 ('64000000-0000-4000-8000-000000000001','64000000-0000-4000-8000-000000000006',true,gen_random_uuid());
insert into public.friendship_requests(requester_id,addressee_id,last_operation_id) values
 ('64000000-0000-4000-8000-000000000004','64000000-0000-4000-8000-000000000001',gen_random_uuid());
insert into public.friend_invite_codes(owner_user_id,code,code_hash,expires_at) values
 ('64000000-0000-4000-8000-000000000002','HIMA-SAFE-TWWW-AAAA-AAAA',repeat('e',64),now()+interval '7 days');

-- Hostings in both directions between 1 and 2.
set local role authenticated;
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select set_config('test.h1',public.hosting_create(date_trunc('hour',now())+interval '2 hours',date_trunc('hour',now())+interval '3 hours',
 'online',null,'game','[{"type":"friend","id":"64000000-0000-4000-8000-000000000002"}]'::jsonb,'game','privateUntilAccepted',gen_random_uuid())->>'id',true);
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000002';
select set_config('test.h2',public.hosting_create(date_trunc('hour',now())+interval '4 hours',date_trunc('hour',now())+interval '5 hours',
 'online',null,'meal','[{"type":"friend","id":"64000000-0000-4000-8000-000000000001"}]'::jsonb,'meal','privateUntilAccepted',gen_random_uuid())->>'id',true);
reset role;
select set_config('test.slots',(select count(*)::text from public.availability_slots),true);

-- Creating a block: contact rule and the common error (1.2, 1.3).
set local role authenticated;
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select throws_ok($$select public.safety_block('64000000-0000-4000-8000-000000000005',gen_random_uuid())$$,'P0002','safety_unavailable','no contact cannot be blocked');
select throws_ok($$select public.safety_block('64000000-0000-4000-8000-000000000001',gen_random_uuid())$$,'P0002','safety_unavailable','self cannot be blocked');
select throws_ok($$select public.safety_block(gen_random_uuid(),gen_random_uuid())$$,'P0002','safety_unavailable','unknown person answers the same');
select throws_ok($$select public.safety_block(null,gen_random_uuid())$$,'23514','safety_invalid','missing target is invalid');
select throws_ok($$select public.safety_block('64000000-0000-4000-8000-000000000002',null)$$,'23514','safety_invalid','missing operation is invalid');
select is(public.safety_block('64000000-0000-4000-8000-000000000003','64000000-0000-4000-8000-0000000000b1'),'{"blocked":true}'::jsonb,'former friend can be blocked');
select is(public.safety_block('64000000-0000-4000-8000-000000000002','64000000-0000-4000-8000-0000000000b2'),'{"blocked":true}'::jsonb,'friend can be blocked');
select is(public.safety_block('64000000-0000-4000-8000-000000000004','64000000-0000-4000-8000-0000000000b3'),'{"blocked":true}'::jsonb,'requester can be blocked');
reset role;

-- Effects (2.1, 2.2, 2.3, 2.6).
select ok(not (select active from public.friendships where user_low_id='64000000-0000-4000-8000-000000000001' and user_high_id='64000000-0000-4000-8000-000000000002'),'block removes the friendship');
select is((select status from public.friendship_requests where requester_id='64000000-0000-4000-8000-000000000004'),'cancelled','block cancels the pending request');
select is((select status||intervals::text from public.hosting_invitations where hosting_id=current_setting('test.h1')::uuid),'declined[]','invitation to the blocked person is declined');
select is((select status||intervals::text from public.hosting_invitations where hosting_id=current_setting('test.h2')::uuid),'declined[]','invitation from the blocked person is declined');
select is((select count(*)::text from public.availability_slots),current_setting('test.slots'),'availability is untouched');
select is((select status from public.hostings where id=current_setting('test.h1')::uuid),'recruiting','the hosting itself stays');

-- Idempotency and conflict (1.4, 6.1, 6.2).
set local role authenticated;
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select is(public.safety_block('64000000-0000-4000-8000-000000000002','64000000-0000-4000-8000-0000000000b2'),'{"blocked":true}'::jsonb,'replay answers the saved result');
select throws_ok($$select public.safety_block('64000000-0000-4000-8000-000000000003','64000000-0000-4000-8000-0000000000b2')$$,'23505','safety_conflict','operation reused with another target conflicts');
select is(public.safety_block('64000000-0000-4000-8000-000000000002',gen_random_uuid()),'{"blocked":true}'::jsonb,'blocking again succeeds');
reset role;
select is((select count(*)::integer from private.safety_blocks where user_id='64000000-0000-4000-8000-000000000001'),3,'no duplicate blocks');
select columns_are('private','safety_operations',array['user_id','operation_id','kind','digest','created_at'],'operations keep only a digest of the input');

-- List (4.1) and secrecy (3.1).
set local role authenticated;
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select is((select jsonb_agg(e->>'nickname') from jsonb_array_elements(public.safety_blocks()) e),'["Four","Two","Three"]'::jsonb,'list is newest first');
select is((select array_agg(distinct k order by k) from jsonb_array_elements(public.safety_blocks()) e, jsonb_object_keys(e) k),
 array['iconKey','nickname','userId'],'list carries only id, name and icon');
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000002';
select is(public.safety_blocks(),'[]'::jsonb,'blocked person sees no block');

-- Refusals while blocked (2.4).
select throws_ok($$select public.resolve_friend_invite_code(repeat('f',64))$$,'P0001','invite_code_unavailable','unknown code error');
reset role;
insert into public.friend_invite_codes(owner_user_id,code,code_hash,expires_at) values
 ('64000000-0000-4000-8000-000000000001','HIMA-SAFE-QNEE-AAAA-AAAA',repeat('d',64),now()+interval '7 days');
set local role authenticated;
select throws_ok($$select public.resolve_friend_invite_code(repeat('d',64))$$,'P0001','invite_code_unavailable','blocker''s code resolves like an invalid code');
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select throws_ok($$select public.resolve_friend_invite_code(repeat('e',64))$$,'P0001','invite_code_unavailable','blocked person''s code resolves like an invalid code');
reset role;
select throws_ok($$update public.friendships set active=true where user_low_id='64000000-0000-4000-8000-000000000001' and user_high_id='64000000-0000-4000-8000-000000000002'$$,
 'P0001','friendship_unavailable','friendship cannot form while blocked');
select throws_ok($$insert into public.friendship_requests(requester_id,addressee_id,last_operation_id) values('64000000-0000-4000-8000-000000000002','64000000-0000-4000-8000-000000000001',gen_random_uuid())$$,
 'P0001','friendship_unavailable','request cannot be sent while blocked');
select throws_ok($$update public.hosting_invitations set status='pending',intervals=null where hosting_id=current_setting('test.h1')::uuid$$,
 '42501','hosting_unavailable','invitation cannot be reopened while blocked');
select ok(private.scheduling_blocked('64000000-0000-4000-8000-000000000002','64000000-0000-4000-8000-000000000001'),'old judgement reads Safety');

-- Reports (5.1–5.6).
set local role authenticated;
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select throws_ok($$select public.safety_report('64000000-0000-4000-8000-000000000005','spam',null,gen_random_uuid())$$,'P0002','safety_unavailable','no contact cannot be reported');
select throws_ok($$select public.safety_report('64000000-0000-4000-8000-000000000003','rude',null,gen_random_uuid())$$,'P0002','safety_unavailable','unknown reason answers the same');
select is(public.safety_report('64000000-0000-4000-8000-000000000003','spam',null,'64000000-0000-4000-8000-0000000000c1'),'{"reported":true}'::jsonb,'former friend can be reported');
select is(public.safety_report('64000000-0000-4000-8000-000000000003','spam',null,'64000000-0000-4000-8000-0000000000c1'),'{"reported":true}'::jsonb,'report replay succeeds');
select is(public.safety_report('64000000-0000-4000-8000-000000000002','harassment',current_setting('test.h2')::uuid,gen_random_uuid()),'{"reported":true}'::jsonb,'invitee can report the host from the hosting');
select throws_ok($$select public.safety_report('64000000-0000-4000-8000-000000000002','other',current_setting('test.h1')::uuid,gen_random_uuid())$$,'P0002','safety_unavailable','host cannot report from own hosting');
reset role;
select is((select count(*)::integer from private.safety_reports where reporter_id='64000000-0000-4000-8000-000000000001'),2,'reports are saved once');
select is((select hosting_id from private.safety_reports where reason='harassment'),current_setting('test.h2')::uuid,'report keeps the hosting');
select is((select count(*)::integer from private.safety_blocks),3,'reports change no block');
-- A person whose profile is already gone drops out of the list (4.5).
delete from public.user_profiles where user_id='64000000-0000-4000-8000-000000000004';
set local role authenticated;
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select is((select jsonb_agg(e->>'nickname') from jsonb_array_elements(public.safety_blocks()) e),'["Two","Three"]'::jsonb,'deleted person is not listed');
reset role;

-- Unblock (4.2, 4.3, 4.4).
set local role authenticated;
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000002';
select throws_ok($$select public.safety_unblock('64000000-0000-4000-8000-000000000001',gen_random_uuid())$$,'P0002','safety_unavailable','only the blocker can unblock');
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select is(public.safety_unblock('64000000-0000-4000-8000-000000000002','64000000-0000-4000-8000-0000000000d1'),'{"blocked":false}'::jsonb,'unblock answers not blocked');
select is(public.safety_unblock('64000000-0000-4000-8000-000000000002','64000000-0000-4000-8000-0000000000d1'),'{"blocked":false}'::jsonb,'unblock replay succeeds');
select throws_ok($$select public.safety_unblock('64000000-0000-4000-8000-000000000002',gen_random_uuid())$$,'P0002','safety_unavailable','nothing left to unblock');
select is(public.resolve_friend_invite_code(repeat('e',64))->>'nickname','Two','code resolves again after unblock');
reset role;
select ok(not (select active from public.friendships where user_low_id='64000000-0000-4000-8000-000000000001' and user_high_id='64000000-0000-4000-8000-000000000002'),'unblock does not restore the friendship');
select is((select status from public.hosting_invitations where hosting_id=current_setting('test.h1')::uuid),'declined','unblock does not restore invitations');
select lives_ok($$update public.friendships set active=true where user_low_id='64000000-0000-4000-8000-000000000001' and user_high_id='64000000-0000-4000-8000-000000000002'$$,'friendship can form again after unblock');

-- Old RPCs delegate to Safety (8.4).
set local role authenticated;
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select lives_ok($$select public.automatic_scheduling_block('64000000-0000-4000-8000-000000000006',gen_random_uuid())$$,'old block RPC still answers');
select lives_ok($$select public.automatic_scheduling_report_friend('64000000-0000-4000-8000-000000000004','other',gen_random_uuid())$$,'old report RPC still answers');
reset role;
select ok(exists(select 1 from private.safety_blocks where user_id='64000000-0000-4000-8000-000000000001' and blocked_user_id='64000000-0000-4000-8000-000000000006'),'old block RPC writes a Safety block');
select is((select count(*)::integer from private.scheduling_blocks),0,'old block table is no longer written');
select is((select count(*)::integer from private.safety_reports where target_user_id='64000000-0000-4000-8000-000000000004'),1,'old report RPC writes a Safety report');

-- Account deletion (7.1, 7.2, 7.3).
delete from auth.users where id='64000000-0000-4000-8000-000000000003';
select is((select count(*)::integer from private.safety_blocks where blocked_user_id='64000000-0000-4000-8000-000000000003'),0,'deleting the blocked person removes the block');
select is((select count(*)::integer from private.safety_reports where reason='spam' and target_user_id is null and reporter_id is not null),1,'report loses the deleted person but keeps the reason');
insert into public.account_deletion_requests(user_id,idempotency_key,reference,status_token_hash) values('64000000-0000-4000-8000-000000000001','safety-1','SAF-1',repeat('5',64));
set local role authenticated;
set local request.jwt.claim.sub='64000000-0000-4000-8000-000000000001';
select throws_ok($$select public.safety_block('64000000-0000-4000-8000-000000000002',gen_random_uuid())$$,'P0001','account_deletion_in_progress','account in deletion cannot block');
reset role;

select * from finish();
rollback;
