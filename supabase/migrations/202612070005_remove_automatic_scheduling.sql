-- Removes automatic scheduling (invitation-hints Requirement 7). Invitation hints replace it;
-- notifications and safety moved to their own modules before this runs.

-- Stop unless the replacements are in place: the notification and safety tables exist and the
-- old guards and the old invitation notification trigger are gone (7.3).
do $$ begin
 if to_regclass('private.notification_devices') is null or to_regclass('private.safety_blocks') is null then
   raise exception 'automatic scheduling removal needs the notification and safety modules';
 end if;
 if exists(select 1 from pg_trigger where not tgisinternal
     and tgname in ('scheduling_friendship_block_guard','scheduling_request_block_guard','scheduling_invitation_block_guard','scheduling_notify_hosting_invitation')) then
   raise exception 'automatic scheduling removal needs the old guards and notification trigger removed';
 end if;
end; $$;

-- Serialize with any write still running through the old wrappers.
select private.scheduling_lock();

-- Drop each serializing wrapper and give its name back to the implementation it wrapped. The
-- implementation receives the wrapper's execute privileges, so callers see no change (7.4).
create temp table scheduling_restore(name text,args text) on commit drop;
insert into scheduling_restore values
 ('availability_union_interval','timestamptz,timestamptz,text,text,uuid'),
 ('availability_subtract_interval','timestamptz,timestamptz,uuid'),
 ('hosting_create','timestamptz,timestamptz,text,text,text,jsonb,text,text,uuid,text'),
 ('hosting_respond','uuid,text,jsonb,uuid,integer'),
 ('hosting_cancel','uuid,uuid,integer'),
 ('send_friend_request','text,uuid'),
 ('transition_friend_request','uuid,text,uuid,integer'),
 ('remove_friendship','uuid,uuid,integer');
do $$ declare item record; grantee text; granted text[]; begin
 for item in select name,args from scheduling_restore loop
   granted:=array(select r from unnest(array['anon','authenticated','service_role']) r
     where has_function_privilege(r,format('public.%I(%s)',item.name,item.args),'execute'));
   execute format('drop function public.%I(%s)',item.name,item.args);
   execute format('alter function public.%I(%s) rename to %I',item.name||'_before_scheduling',item.args,item.name);
   execute format('revoke all on function public.%I(%s) from public,anon,authenticated,service_role',item.name,item.args);
   foreach grantee in array granted loop
     execute format('grant execute on function public.%I(%s) to %I',item.name,item.args,grantee);
   end loop;
 end loop;
end; $$;

-- Triggers on application tables and on auth.users.
drop trigger scheduling_lock_availability_slots on public.availability_slots;
drop trigger scheduling_lock_friendships on public.friendships;
drop trigger scheduling_lock_friendship_requests on public.friendship_requests;
drop trigger scheduling_lock_hostings on public.hostings;
drop trigger scheduling_lock_hosting_invitations on public.hosting_invitations;
drop trigger scheduling_lock_account_deletion_requests on public.account_deletion_requests;
drop trigger scheduling_changed_availability_slots on public.availability_slots;
drop trigger scheduling_changed_friendships on public.friendships;
drop trigger scheduling_lock_auth_users on auth.users;
drop trigger scheduling_user_deleting on auth.users;
drop trigger scheduling_friendship_revoked on public.friendships;
drop trigger scheduling_account_deletion on public.account_deletion_requests;

-- Every automatic scheduling function, public and private.
do $$ declare fn record; begin
 for fn in select p.oid::regprocedure signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where (n.nspname='public' and p.proname like 'automatic\_scheduling\_%')
      or (n.nspname='private' and p.proname like 'scheduling\_%') loop
   execute format('drop function %s',fn.signature);
 end loop;
end; $$;

-- Every automatic scheduling table, including the old blocks and reports that Safety stopped
-- writing. Dropped rows remain only in backups for their retention period (7.2, 7.6).
-- One statement without cascade: the tables reference only each other, and anything else that
-- depended on them stops the migration instead of being dropped silently.
do $$ begin
 execute (select 'drop table '||string_agg(format('private.%I',tablename),',') from pg_tables
   where schemaname='private' and tablename like 'scheduling\_%');
end; $$;
