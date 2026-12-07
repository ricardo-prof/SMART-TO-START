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

drop function if exists public.smart_to_start_update_room(text,jsonb);

create or replace function public.smart_to_start_create_room(p_code text, p_state jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.smart_to_start_rooms(code, state) values (upper(p_code), p_state);
end; $$;

create or replace function public.smart_to_start_claim_player(p_code text, p_slot integer, p_name text, p_client_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_state jsonb; v_owner text;
begin
  if p_slot < 0 or p_slot > 6 then raise exception 'Jogador inválido'; end if;
  if length(trim(coalesce(p_name,''))) < 2 or length(trim(p_name)) > 32 then raise exception 'O nome deve ter entre 2 e 32 caracteres'; end if;
  select state into v_state from public.smart_to_start_rooms where code=upper(p_code) for update;
  if v_state is null then raise exception 'Sala não encontrada'; end if;
  v_owner := v_state->'players'->p_slot->>'clientId';
  if v_owner is not null and v_owner <> '' and v_owner <> p_client_id then
    raise exception 'Este jogador já está ocupado noutro dispositivo';
  end if;
  v_state := jsonb_set(v_state, array['players',p_slot::text,'name'], to_jsonb(trim(p_name)), true);
  v_state := jsonb_set(v_state, array['players',p_slot::text,'clientId'], to_jsonb(p_client_id), true);
  update public.smart_to_start_rooms set state=v_state, updated_at=now() where code=upper(p_code);
  return v_state;
end; $$;

create or replace function public.smart_to_start_update_room(p_code text, p_state jsonb, p_client_id text)
returns void language plpgsql security definer set search_path = public as $$
declare v_current jsonb; v_turn integer; v_owner text;
begin
  select state into v_current from public.smart_to_start_rooms where code=upper(p_code) for update;
  if v_current is null then raise exception 'Sala não encontrada'; end if;
  v_turn := coalesce((v_current->>'turn')::integer,0);
  v_owner := v_current->'players'->v_turn->>'clientId';
  if v_owner is null or v_owner <> p_client_id then
    raise exception 'Não é a tua vez de jogar';
  end if;
  update public.smart_to_start_rooms set state=p_state, updated_at=now() where code=upper(p_code);
end; $$;

grant execute on function public.smart_to_start_create_room(text,jsonb) to anon, authenticated;
grant execute on function public.smart_to_start_claim_player(text,integer,text,text) to anon, authenticated;
grant execute on function public.smart_to_start_update_room(text,jsonb,text) to anon, authenticated;
do $$ begin
  alter publication supabase_realtime add table public.smart_to_start_rooms;
exception when duplicate_object then null;
end $$;
alter table public.smart_to_start_rooms replica identity full;

create or replace function public.smart_to_start_claim_player(p_code text, p_slot integer, p_name text, p_client_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_state jsonb; v_owner text; v_active integer;
begin
 if p_slot<0 or p_slot>6 then raise exception 'Jogador inválido'; end if;
 if length(trim(coalesce(p_name,'')))<2 or length(trim(p_name))>32 then raise exception 'O nome deve ter entre 2 e 32 caracteres'; end if;
 select state into v_state from public.smart_to_start_rooms where code=upper(p_code) for update;
 if v_state is null then raise exception 'Sala não encontrada'; end if;
 v_owner:=v_state->'players'->p_slot->>'clientId';
 if v_owner is not null and v_owner<>'' and v_owner<>p_client_id then raise exception 'Este jogador já está ocupado'; end if;
 v_state:=jsonb_set(v_state,array['players',p_slot::text,'name'],to_jsonb(trim(p_name)),true);
 v_state:=jsonb_set(v_state,array['players',p_slot::text,'clientId'],to_jsonb(p_client_id),true);
 select count(*) into v_active from jsonb_array_elements(v_state->'players') p where coalesce(p->>'clientId','')<>'';
 if v_active=1 or coalesce((v_state->>'turn')::integer,-1)=-1 then v_state:=jsonb_set(v_state,'{turn}',to_jsonb(p_slot),true); end if;
 update public.smart_to_start_rooms set state=v_state,updated_at=now() where code=upper(p_code);
 return v_state;
end; $$;

create or replace function public.smart_to_start_rename_player(p_code text,p_slot integer,p_name text,p_client_id text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_state jsonb; v_owner text;
begin
 if length(trim(coalesce(p_name,'')))<2 or length(trim(p_name))>32 then raise exception 'O nome deve ter entre 2 e 32 caracteres'; end if;
 select state into v_state from public.smart_to_start_rooms where code=upper(p_code) for update;
 if v_state is null then raise exception 'Sala não encontrada'; end if;
 v_owner:=v_state->'players'->p_slot->>'clientId';
 if v_owner is distinct from p_client_id then raise exception 'Só podes alterar o teu próprio nome'; end if;
 v_state:=jsonb_set(v_state,array['players',p_slot::text,'name'],to_jsonb(trim(p_name)),true);
 update public.smart_to_start_rooms set state=v_state,updated_at=now() where code=upper(p_code);
 return v_state;
end; $$;

create or replace function public.smart_to_start_release_player(p_code text,p_slot integer,p_client_id text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_state jsonb; v_owner text; v_next integer;
begin
 select state into v_state from public.smart_to_start_rooms where code=upper(p_code) for update;
 if v_state is null then raise exception 'Sala não encontrada'; end if;
 v_owner:=v_state->'players'->p_slot->>'clientId';
 if v_owner is distinct from p_client_id then raise exception 'Não podes libertar este lugar'; end if;
 v_state:=jsonb_set(v_state,array['players',p_slot::text,'clientId'],'null'::jsonb,true);
 if coalesce((v_state->>'turn')::integer,-1)=p_slot then
  select (ord-1)::integer into v_next from jsonb_array_elements(v_state->'players') with ordinality as x(p,ord)
  where coalesce(p->>'clientId','')<>'' and coalesce((p->>'done')::boolean,false)=false
  order by case when ord-1>p_slot then 0 else 1 end,ord limit 1;
  v_state:=jsonb_set(v_state,'{turn}',to_jsonb(coalesce(v_next,-1)),true);
 end if;
 update public.smart_to_start_rooms set state=v_state,updated_at=now() where code=upper(p_code);
 return v_state;
end; $$;

grant execute on function public.smart_to_start_claim_player(text,integer,text,text) to anon,authenticated;
grant execute on function public.smart_to_start_rename_player(text,integer,text,text) to anon,authenticated;
grant execute on function public.smart_to_start_release_player(text,integer,text) to anon,authenticated;
