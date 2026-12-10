-- GOAE · Sistema de solicitudes de Entrenamiento Básico
-- Ejecutar una sola vez en Supabase > SQL Editor.
-- La clave service_role NO se utiliza en el navegador.

create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;

create table if not exists public.officer_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null check (char_length(display_name) between 2 and 60),
  photo_url text,
  is_available boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.training_requests (
  id uuid primary key default gen_random_uuid(),
  recruit_name text not null check (char_length(recruit_name) between 2 and 60),
  roblox_username text not null check (char_length(roblox_username) between 2 and 40),
  status text not null default 'pending' check (status in ('pending','accepted','completed','cancelled')),
  accepted_by uuid references public.officer_profiles(id) on delete set null,
  accepted_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Tabla privada: el token de seguimiento de cada recluta nunca se expone a los oficiales.
create table if not exists private.training_request_secrets (
  request_id uuid primary key references public.training_requests(id) on delete cascade,
  token_hash text not null
);

-- El código se guarda como hash en un esquema privado. La comprobación ocurre en el servidor.
create table if not exists private.officer_invite_codes (
  code_hash text primary key,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
insert into private.officer_invite_codes(code_hash,active)
values (encode(extensions.digest('42093026GOAE','sha256'),'hex'),true)
on conflict (code_hash) do update set active=true;

alter table public.officer_profiles enable row level security;
alter table public.training_requests enable row level security;
alter table private.training_request_secrets enable row level security;
alter table private.officer_invite_codes enable row level security;

-- Los oficiales autenticados pueden leer solicitudes para competir por ellas.
drop policy if exists "officers read training requests" on public.training_requests;
create policy "officers read training requests" on public.training_requests
for select to authenticated
using (exists(select 1 from public.officer_profiles p where p.id=auth.uid()));

-- Cada oficial solo puede leer y editar su propio perfil.
drop policy if exists "officer reads own profile" on public.officer_profiles;
create policy "officer reads own profile" on public.officer_profiles
for select to authenticated using (id=auth.uid());
drop policy if exists "officer updates own profile" on public.officer_profiles;
create policy "officer updates own profile" on public.officer_profiles
for update to authenticated using (id=auth.uid()) with check (id=auth.uid());

-- El perfil se crea exclusivamente mediante claim_officer_code(). No se permite INSERT directo.
revoke all on public.officer_profiles from anon, authenticated;
grant select, update on public.officer_profiles to authenticated;
revoke all on public.training_requests from anon, authenticated;
grant select on public.training_requests to authenticated;
revoke all on private.training_request_secrets from anon, authenticated;
revoke all on private.officer_invite_codes from anon, authenticated;

-- Fotos de perfil públicas; escritura limitada a la carpeta del propio usuario.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('officer-photos','officer-photos',true,4194304,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=true,file_size_limit=4194304,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
drop policy if exists "Public can view officer photos" on storage.objects;
create policy "Public can view officer photos" on storage.objects for select using (bucket_id='officer-photos');
drop policy if exists "Officers upload own photo" on storage.objects;
create policy "Officers upload own photo" on storage.objects for insert to authenticated
with check (bucket_id='officer-photos' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Officers update own photo" on storage.objects;
create policy "Officers update own photo" on storage.objects for update to authenticated
using (bucket_id='officer-photos' and (storage.foldername(name))[1]=auth.uid()::text)
with check (bucket_id='officer-photos' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Officers delete own photo" on storage.objects;
create policy "Officers delete own photo" on storage.objects for delete to authenticated
using (bucket_id='officer-photos' and (storage.foldername(name))[1]=auth.uid()::text);

-- Recluta: crear solicitud anónima y recibir un identificador + token secreto.
create or replace function public.create_training_request(p_recruit_name text,p_roblox_username text,p_token text)
returns jsonb language plpgsql security definer set search_path=public,private,extensions as $$
declare v_id uuid; v_created timestamptz;
begin
  if length(trim(coalesce(p_recruit_name,''))) not between 2 and 60 then raise exception 'Introduce un nombre válido (2-60 caracteres).'; end if;
  if length(trim(coalesce(p_roblox_username,''))) not between 2 and 40 then raise exception 'Introduce un usuario de Roblox válido.'; end if;
  if length(coalesce(p_token,'')) < 20 then raise exception 'No se pudo generar el token de seguimiento.'; end if;
  insert into public.training_requests(recruit_name,roblox_username) values(trim(p_recruit_name),trim(p_roblox_username)) returning id,created_at into v_id,v_created;
  insert into private.training_request_secrets(request_id,token_hash) values(v_id,encode(extensions.digest(p_token,'sha256'),'hex'));
  return jsonb_build_object('id',v_id,'created_at',v_created,'status','pending');
end; $$;

-- El recluta consulta el estado usando su token privado; no requiere cuenta.
create or replace function public.get_training_request(p_request_id uuid,p_token text)
returns jsonb language plpgsql security definer set search_path=public,private,extensions as $$
declare v_request public.training_requests%rowtype; v_officer jsonb;
begin
  if not exists(select 1 from private.training_request_secrets s where s.request_id=p_request_id and s.token_hash=encode(extensions.digest(coalesce(p_token,''),'sha256'),'hex')) then
    raise exception 'No se ha podido verificar esta solicitud.';
  end if;
  select * into v_request from public.training_requests where id=p_request_id;
  if not found then raise exception 'Solicitud no encontrada.'; end if;
  if v_request.accepted_by is not null then
    select jsonb_build_object('display_name',display_name,'photo_url',photo_url) into v_officer from public.officer_profiles where id=v_request.accepted_by;
  end if;
  return jsonb_build_object('id',v_request.id,'status',v_request.status,'created_at',v_request.created_at,'accepted_at',v_request.accepted_at,'officer',v_officer);
end; $$;

-- Lista pública limitada: solo nombre y fotografía de los oficiales que se han marcado disponibles.
create or replace function public.get_available_officers()
returns jsonb language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(jsonb_build_object('display_name',display_name,'photo_url',photo_url) order by display_name),'[]'::jsonb)
  from public.officer_profiles where is_available=true;
$$;

-- Alta protegida. Requiere usuario autenticado y código válido.
create or replace function public.claim_officer_code(p_code text,p_display_name text)
returns jsonb language plpgsql security definer set search_path=public,private,extensions,auth as $$
declare v_uid uuid:=auth.uid();
begin
  if v_uid is null then raise exception 'Inicia sesión antes de validar el código de oficial.'; end if;
  if length(trim(coalesce(p_display_name,''))) not between 2 and 60 then raise exception 'Introduce un nombre de oficial válido.'; end if;
  if not exists(select 1 from private.officer_invite_codes where active=true and code_hash=encode(extensions.digest(coalesce(p_code,''),'sha256'),'hex')) then
    raise exception 'Código de oficial incorrecto.';
  end if;
  insert into public.officer_profiles(id,display_name) values(v_uid,trim(p_display_name))
  on conflict(id) do update set display_name=excluded.display_name,updated_at=now();
  return jsonb_build_object('success',true,'message','Código validado. Cuenta de oficial activada.');
end; $$;

-- Operación atómica: si dos oficiales pulsan a la vez, solo uno consigue aceptar.
create or replace function public.accept_training_request(p_request_id uuid)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_uid uuid:=auth.uid(); v_row public.training_requests%rowtype;
begin
  if v_uid is null or not exists(select 1 from public.officer_profiles where id=v_uid) then raise exception 'Solo los oficiales registrados pueden aceptar solicitudes.'; end if;
  update public.training_requests set status='accepted',accepted_by=v_uid,accepted_at=now(),updated_at=now()
  where id=p_request_id and status='pending' returning * into v_row;
  if not found then raise exception 'Esta solicitud ya fue aceptada o dejó de estar disponible.'; end if;
  return jsonb_build_object('success',true,'request_id',v_row.id,'accepted_at',v_row.accepted_at);
end; $$;

create or replace function public.complete_training_request(p_request_id uuid)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_uid uuid:=auth.uid(); v_id uuid;
begin
  update public.training_requests set status='completed',completed_at=now(),updated_at=now()
  where id=p_request_id and accepted_by=v_uid and status='accepted' returning id into v_id;
  if v_id is null then raise exception 'No puedes completar esta solicitud o ya está cerrada.'; end if;
  return jsonb_build_object('success',true,'request_id',v_id);
end; $$;

-- Permisos de ejecución de las funciones.
grant execute on function public.create_training_request(text,text,text) to anon,authenticated;
grant execute on function public.get_training_request(uuid,text) to anon,authenticated;
grant execute on function public.get_available_officers() to anon,authenticated;
grant execute on function public.claim_officer_code(text,text) to authenticated;
grant execute on function public.accept_training_request(uuid) to authenticated;
grant execute on function public.complete_training_request(uuid) to authenticated;

-- Realtime para el panel de oficiales.
do $$ begin
  alter publication supabase_realtime add table public.training_requests;
exception when duplicate_object then null;
when undefined_object then null;
end $$;
