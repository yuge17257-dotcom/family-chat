-- Run once in Supabase: SQL Editor > paste all > Run
create table public.members (
  email text primary key check (email = lower(email)),
  name  text not null
);
create table public.messages (
  id bigint generated always as identity primary key,
  sender_email text not null,
  sender_name  text not null,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
alter table public.members  enable row level security;
alter table public.messages enable row level security;

create function public.is_member() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.members where email = lower(auth.jwt()->>'email'));
$$;

-- the sender's name always comes from the members list, so nobody can pose as someone else
create function public.set_sender() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.sender_email := lower(auth.jwt()->>'email');
  select name into new.sender_name from public.members where email = new.sender_email;
  new.created_at := now();
  return new;
end $$;
create trigger set_sender before insert on public.messages
  for each row execute function public.set_sender();

revoke all on public.members, public.messages from anon, authenticated;
grant select on public.members, public.messages to authenticated;
grant insert (body) on public.messages to authenticated;

create policy "members read members"  on public.members  for select to authenticated using (public.is_member());
create policy "members read messages" on public.messages for select to authenticated using (public.is_member());
create policy "members send messages" on public.messages for insert to authenticated with check (public.is_member());

alter publication supabase_realtime add table public.messages;

-- delete messages older than 3 days (checked every hour)
create extension if not exists pg_cron;
select cron.schedule('delete-old-messages', '0 * * * *',
  $$delete from public.messages where created_at < now() - interval '3 days'$$);
