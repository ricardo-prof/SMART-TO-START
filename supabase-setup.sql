create table if not exists public.smart_to_start_rooms (
  code text primary key,
  state jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.smart_to_start_rooms enable row level security;
drop policy if exists "Rooms are readable by participants" on public.smart_to_start_rooms;
create policy "Rooms are readable by participants"
on public.smart_to_start_rooms for select to anon, authenticated using (true);
revoke insert, update, delete on public.smart_to_start_rooms from anon, authenticated;
grant select on public.smart_to_start_rooms to anon, authenticated;
create or replace function public.smart_to_start_create_room(p_code text, p_state jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.smart_to_start_rooms(code, state) values (upper(p_code), p_state);
end; $$;
create or replace function public.smart_to_start_update_room(p_code text, p_state jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.smart_to_start_rooms set state = p_state, updated_at = now() where code = upper(p_code);
  if not found then raise exception 'Sala não encontrada'; end if;
end; $$;
grant execute on function public.smart_to_start_create_room(text, jsonb) to anon, authenticated;
grant execute on function public.smart_to_start_update_room(text, jsonb) to anon, authenticated;
do $$ begin
  alter publication supabase_realtime add table public.smart_to_start_rooms;
exception when duplicate_object then null;
end $$;
alter table public.smart_to_start_rooms replica identity full;