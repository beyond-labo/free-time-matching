-- himatch: destructive-migration-reviewed
-- Expand only: the icon check is replaced by a wider one, so every stored profile and the previous
-- Worker keep working. The only DELETE runs in a trigger and removes an image its owner no longer uses.

-- user_profiles.preset_icon_key now holds one of:
--   <template>            the template in the default color, as before
--   <template>#<color>    the template in a chosen color
--   image:<uuid>          the owner's uploaded image in private.profile_images
-- Friends, requests, hostings, hints and blocks already pass this value through unchanged.
alter table public.user_profiles drop constraint user_profiles_preset_icon_key_check;
alter table public.user_profiles add constraint user_profiles_preset_icon_key_check check (
  preset_icon_key ~ '^(sun\.max\.fill|leaf\.fill|gamecontroller\.fill|figure\.run)(#(blue|teal|green|orange|red|pink|brown))?$'
  or preset_icon_key ~ '^image:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
);

create table private.profile_images (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  jpeg bytea not null,
  created_at timestamptz not null default clock_timestamp(),
  constraint profile_images_jpeg_check check (
    octet_length(jpeg) between 4 and 65536 and substring(jpeg from 1 for 3) = '\xffd8ff'::bytea
  )
);
create index profile_images_user on private.profile_images(user_id);
alter table private.profile_images enable row level security;
revoke all on private.profile_images from public,anon,authenticated,service_role;

-- An image key is accepted only for the owner's own image, whichever path writes the profile.
create function private.profile_icon_guard() returns trigger
language plpgsql security definer set search_path=''
as $$ begin
 if new.preset_icon_key like 'image:%' and not exists(
   select 1 from private.profile_images i
   where i.user_id=new.user_id and 'image:'||i.id::text=new.preset_icon_key
 ) then
   raise exception using errcode='23514',message='profile_icon_unavailable';
 end if;
 return new;
end; $$;
create trigger user_profiles_icon_guard before insert or update of preset_icon_key on public.user_profiles
for each row execute function private.profile_icon_guard();

-- Replacing an image, or going back to a template, erases the previous image.
create function private.profile_icon_cleanup() returns trigger
language plpgsql security definer set search_path=''
as $$ begin
 delete from private.profile_images i
 where i.user_id=new.user_id and 'image:'||i.id::text<>new.preset_icon_key;
 return null;
end; $$;
create trigger user_profiles_icon_cleanup after insert or update of preset_icon_key on public.user_profiles
for each row execute function private.profile_icon_cleanup();

-- Saves the name and a new image together, so neither is left without the other.
create function public.save_profile_image(p_nickname text,p_image text) returns jsonb
language plpgsql security definer set search_path=''
as $$ declare actor uuid:=auth.uid(); image_id uuid; saved public.user_profiles%rowtype; begin
 if actor is null then raise exception using errcode='42501',message='profile_unavailable'; end if;
 if not private.account_is_active(actor) then raise exception 'account_deletion_in_progress'; end if;
 insert into private.profile_images(user_id,jpeg) values(actor,decode(p_image,'base64')) returning id into image_id;
 insert into public.user_profiles as p(user_id,nickname,preset_icon_key)
 values(actor,p_nickname,'image:'||image_id::text)
 on conflict(user_id) do update set nickname=excluded.nickname,preset_icon_key=excluded.preset_icon_key
 returning p.* into saved;
 return jsonb_build_object('user_id',saved.user_id,'nickname',saved.nickname,'preset_icon_key',saved.preset_icon_key);
end; $$;

-- The random id is handed out only together with a profile the caller may already see (a friend, a
-- request, an invitation or a resolved invite code), so knowing it is the permission. It changes with
-- every new image. Null for an unknown or replaced image and for an owner who is leaving.
create function public.profile_image(p_id uuid) returns text
language plpgsql stable security definer set search_path=''
as $$ declare actor uuid:=auth.uid(); begin
 if actor is null then raise exception using errcode='42501',message='profile_unavailable'; end if;
 if not private.account_is_active(actor) then raise exception 'account_deletion_in_progress'; end if;
 return (select translate(encode(i.jpeg,'base64'),E'\n','') from private.profile_images i
   where i.id=p_id and private.account_is_active(i.user_id));
end; $$;

revoke all on function private.profile_icon_guard() from public,anon,authenticated,service_role;
revoke all on function private.profile_icon_cleanup() from public,anon,authenticated,service_role;
revoke all on function public.save_profile_image(text,text) from public,anon,authenticated,service_role;
revoke all on function public.profile_image(uuid) from public,anon,authenticated,service_role;
grant execute on function public.save_profile_image(text,text) to authenticated;
grant execute on function public.profile_image(uuid) to authenticated;

comment on table private.profile_images is
  'Uploaded profile images (small JPEG). Reached only through save_profile_image and profile_image.';
