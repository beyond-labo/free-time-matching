begin;
select plan(20);

select ok(not has_function_privilege('authenticated','private.promised_times(uuid)','execute'),'clients cannot ask when someone is promised');

-- H: host. G and K: invited friends. W: a friend of all three who is not invited.
insert into auth.users(id) select ('6a000000-0000-4000-8000-0000000000'||n)::uuid from unnest(array['01','02','03','04']) n;
insert into public.user_profiles(user_id,nickname,preset_icon_key)
 select ('6a000000-0000-4000-8000-0000000000'||n)::uuid,n,'leaf.fill' from unnest(array['01','02','03','04']) n;
insert into public.friendships(user_low_id,user_high_id,last_operation_id)
 select ('6a000000-0000-4000-8000-0000000000'||a)::uuid,('6a000000-0000-4000-8000-0000000000'||b)::uuid,gen_random_uuid()
 from (values('01','02'),('01','03'),('01','04'),('02','04'),('03','04')) f(a,b);

select set_config('test.base',(date_trunc('day',now())+interval '2 days')::text,true);
create function pg_temp.at(h numeric) returns timestamptz language sql as $$ select current_setting('test.base')::timestamptz+h*interval '1 hour' $$;
create function pg_temp.span(a numeric,b numeric) returns jsonb language sql as $$ select jsonb_build_array(jsonb_build_object('start',pg_temp.at(a),'end',pg_temp.at(b))) $$;
-- What the caller is told about one friend, as hours of the test day: '10-11,12-14'.
create function pg_temp.seen(friend text) returns text language sql as $$
 select string_agg(extract(epoch from (i->>'start')::timestamptz-pg_temp.at(0))/3600::int||'-'||extract(epoch from (i->>'end')::timestamptz-pg_temp.at(0))/3600::int,',' order by i->>'start')
 from jsonb_array_elements(public.friend_availability()->'friends') f, jsonb_array_elements(f->'intervals') i
 where f->>'friendId'='6a000000-0000-4000-8000-0000000000'||friend $$;
create function pg_temp.hint(friend text) returns text language sql as $$
 select extract(epoch from (h->>'start')::timestamptz-pg_temp.at(0))/3600::int||'-'||extract(epoch from (h->>'end')::timestamptz-pg_temp.at(0))/3600::int
 from jsonb_array_elements(public.invitation_hints()->'hints') h where h->'friend'->>'id'='6a000000-0000-4000-8000-0000000000'||friend $$;
create function pg_temp.act_as(n text) returns text language sql as $$ select set_config('request.jwt.claim.sub','6a000000-0000-4000-8000-0000000000'||n,true) $$;
-- Normalize numeric output such as 10.0000000000000000.
create function pg_temp.h(t text) returns text language sql as $$ select regexp_replace(t,'\.0+','','g') $$;

insert into public.availability_slots(id,owner_user_id,start_at,end_at)
 select gen_random_uuid(),('6a000000-0000-4000-8000-0000000000'||n)::uuid,pg_temp.at(10),pg_temp.at(14) from unnest(array['02','03','04']) n;

set local role authenticated;
select pg_temp.act_as('01');
select set_config('test.hosting',public.hosting_create(pg_temp.at(10),pg_temp.at(14),'online',null,null,
 '[{"type":"friend","id":"6a000000-0000-4000-8000-000000000002"},{"type":"friend","id":"6a000000-0000-4000-8000-000000000003"}]'::jsonb,
 null,'privateUntilAccepted',gen_random_uuid())->>'id',true);

select pg_temp.act_as('04');
select is(pg_temp.h(pg_temp.seen('01')),'10-14','an invitation nobody accepted leaves the host free');

select pg_temp.act_as('02');
select lives_ok($$select public.hosting_respond(current_setting('test.hosting')::uuid,'accepted',pg_temp.span(10,12),gen_random_uuid(),1)$$,'G accepts part of it');

select pg_temp.act_as('04');
select is(pg_temp.h(pg_temp.seen('01')),'12-14','the accepted part is no longer free for the host');
select is(pg_temp.h(pg_temp.seen('02')),'12-14','nor for the invitee');
select is(pg_temp.h(pg_temp.seen('03')),'10-14','an invitee who has not answered stays free');
select is(pg_temp.h(pg_temp.hint('02')),'12-14','a hint skips the friend''s promised time');
select pg_temp.act_as('02');
select is(pg_temp.h(pg_temp.hint('04')),'12-14','a hint skips the caller''s own promised time');
select is((select count(*)::int from public.availability_slots where start_at=pg_temp.at(10) and end_at=pg_temp.at(14)),1,'the registered row is unchanged');

select lives_ok($$select public.availability_union_interval(pg_temp.at(9),pg_temp.at(11),null,'privateUntilAccepted',gen_random_uuid())$$,'free time can be registered over a promise');
select pg_temp.act_as('04');
select is(pg_temp.h(pg_temp.seen('02')),'9-10,12-14','the promised part still is not free');

select pg_temp.act_as('03');
select lives_ok($$select public.hosting_respond(current_setting('test.hosting')::uuid,'accepted',pg_temp.span(13,14),gen_random_uuid(),1)$$,'K accepts another part');
select pg_temp.act_as('04');
select is(pg_temp.h(pg_temp.seen('01')),'12-13','every accepted part is taken out for the host');
select is(pg_temp.h(pg_temp.seen('03')),'10-13','an invitee loses only their own part');

-- Taking the answer back.
select pg_temp.act_as('03');
select lives_ok($$select public.hosting_respond(current_setting('test.hosting')::uuid,'declined','[]'::jsonb,gen_random_uuid(),2)$$,'K takes the answer back');
select pg_temp.act_as('04');
select is(pg_temp.h(pg_temp.seen('01'))||' '||pg_temp.h(pg_temp.seen('03')),'12-14 10-14','the time is free again for both');

-- All of it accepted: the host has nothing left to show.
select pg_temp.act_as('02');
select public.hosting_respond(current_setting('test.hosting')::uuid,'accepted',pg_temp.span(10,14),gen_random_uuid(),2);
select pg_temp.act_as('04');
select is(pg_temp.seen('01'),null,'a host without other free time is left out');

-- A promise with someone who is leaving no longer holds.
reset role;
insert into public.account_deletion_requests(user_id,idempotency_key,reference,status_token_hash)
 values('6a000000-0000-4000-8000-000000000002','promise-g-request','PRM-G',repeat('a',64));
set local role authenticated;
select is(pg_temp.h(pg_temp.seen('01')),'10-14','the host is free again when the invitee is leaving');
reset role;
delete from public.account_deletion_requests where user_id='6a000000-0000-4000-8000-000000000002';

-- Cancelling.
set local role authenticated;
select pg_temp.act_as('01');
select lives_ok($$select public.hosting_cancel(current_setting('test.hosting')::uuid,gen_random_uuid(),1)$$,'the host cancels');
select pg_temp.act_as('04');
select is(pg_temp.h(pg_temp.seen('01'))||' '||pg_temp.h(pg_temp.seen('02')),'10-14 9-14','the time is free again for both after cancelling');
reset role;

select * from finish();
rollback;
