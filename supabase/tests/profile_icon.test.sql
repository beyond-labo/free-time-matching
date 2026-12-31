begin;
select plan(19);

insert into auth.users(id) values
  ('00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000002'),
  ('00000000-0000-0000-0000-000000000003');
insert into public.user_profiles(user_id,nickname,preset_icon_key) values
  ('00000000-0000-0000-0000-000000000001','One','sun.max.fill'),
  ('00000000-0000-0000-0000-000000000002','Two','leaf.fill#green');
create temp table seen(name text primary key,value text);
grant all on seen to authenticated;

select ok(not has_table_privilege('authenticated','private.profile_images','select'),'images are not readable directly');
select ok(not has_function_privilege('anon','public.profile_image(uuid)','execute'),'anonymous callers cannot read an image');
select ok(not has_function_privilege('anon','public.save_profile_image(text,text)','execute'),'anonymous callers cannot save an image');

set local role authenticated;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000001';

select lives_ok($$update public.user_profiles set preset_icon_key='figure.run#pink'$$,'a template takes a listed color');
select throws_ok($$update public.user_profiles set preset_icon_key='figure.run#black'$$,'23514',null,'an unlisted color is rejected');
select throws_ok($$update public.user_profiles set preset_icon_key='person.fill#pink'$$,'23514',null,'an unlisted template is rejected');
select throws_ok($$update public.user_profiles set preset_icon_key='image:00000000-0000-0000-0000-0000000000aa'$$,
  '23514','profile_icon_unavailable','an image that does not exist is rejected');
select throws_ok($$select public.save_profile_image('One','R0lGODlhAQABAAAAACw=')$$,'23514',null,'only a JPEG is stored');
select throws_ok($$select public.save_profile_image('One',encode('\xffd8ff'::bytea||decode(repeat('00',65536),'hex'),'base64'))$$,
  '23514',null,'an image over 64 KiB is rejected');
select is((select preset_icon_key from public.user_profiles),'figure.run#pink','a rejected image leaves the profile as it was');

insert into seen select 'first',public.save_profile_image('One!','/9j/4AAA')->>'preset_icon_key';
select is((select nickname||' '||preset_icon_key from public.user_profiles),'One! '||(select value from seen where name='first'),
  'the name and the image are saved together');
select lives_ok($$update public.user_profiles set nickname='One',preset_icon_key=preset_icon_key$$,'saving a name keeps the image');

set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000002';
select is(public.profile_image((select substr(value,7)::uuid from seen where name='first')),'/9j/4AAA','another user who was given the id reads the image');
select throws_ok($$update public.user_profiles set preset_icon_key=(select value from seen where name='first')$$,
  '23514','profile_icon_unavailable','another user cannot take the image as their own');

set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000001';
insert into seen select 'second',public.save_profile_image('One','/9j/4AAB')->>'preset_icon_key';
select is(public.profile_image((select substr(value,7)::uuid from seen where name='first')),null,'a replaced image is gone');
select is(public.profile_image((select substr(value,7)::uuid from seen where name='second')),'/9j/4AAB','the new image is served');

update public.user_profiles set preset_icon_key='leaf.fill';
reset role;
select is((select count(*)::int from private.profile_images),0,'going back to a template erases the image');

set local role authenticated;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000001';
select public.save_profile_image('One','/9j/4AAA');
reset role;
delete from auth.users where id='00000000-0000-0000-0000-000000000001';
select is((select count(*)::int from private.profile_images),0,'deleting the account erases the image');

insert into public.account_deletion_requests(user_id,idempotency_key,reference,status_token_hash)
values('00000000-0000-0000-0000-000000000002','delete-two','DEL-TWO',repeat('a',64));
set local role authenticated;
set local request.jwt.claim.sub='00000000-0000-0000-0000-000000000002';
select throws_like($$select public.save_profile_image('Two','/9j/4AAA')$$,'%account_deletion_in_progress%','a leaving account cannot save an image');

select * from finish();
rollback;
