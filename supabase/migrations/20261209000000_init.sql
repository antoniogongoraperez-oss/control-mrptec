-- =====================================================================
-- MRP Technology Solutions — Control Operativo
-- Esquema inicial: perfiles (ligados a Supabase Auth), catálogo,
-- actividades y avisos. Todo protegido con RLS.
-- =====================================================================

-- ---------------------------------------------------------------------
-- PERFILES
-- app_id conserva el id "corto" que usa la app (ej. 'carlos'), porque
-- las actividades guardan engineerId con ese valor.
-- ---------------------------------------------------------------------
create table public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  app_id      text not null unique,
  username    text not null unique,
  name        text not null,
  role        text not null check (role in ('supervisor','engineer')),
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- Helpers (security definer para no disparar RLS recursivo sobre profiles)
create or replace function public.current_app_id()
returns text language sql stable security definer set search_path = public as $$
  select app_id from public.profiles where id = auth.uid() and is_active
$$;

create or replace function public.is_supervisor()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'supervisor' and is_active
  )
$$;

create or replace function public.is_active_user()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and is_active)
$$;

-- ---------------------------------------------------------------------
-- CATÁLOGO, ACTIVIDADES, AVISOS
-- El objeto completo vive en `data` (jsonb) para no reescribir la app;
-- las columnas que importan para permisos/consultas son generadas.
-- ---------------------------------------------------------------------
create table public.categories (
  id          text primary key,
  data        jsonb not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);

create table public.activities (
  id           text primary key,
  data         jsonb not null,
  created_at   timestamptz not null default now(),
  engineer_id  text generated always as (coalesce(data->>'engineerId','')) stored,
  status       text generated always as (data->>'status') stored,
  act_date     text generated always as (data->>'date') stored,
  updated_at   timestamptz not null default now(),
  updated_by   uuid default auth.uid()
);
create index activities_engineer_idx on public.activities (engineer_id);
create index activities_date_idx     on public.activities (act_date);

create table public.announcements (
  id          text primary key,
  data        jsonb not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);

-- updated_at automático
create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end $$;

create trigger trg_categories_touch    before update on public.categories    for each row execute function public.touch_updated_at();
create trigger trg_activities_touch    before update on public.activities    for each row execute function public.touch_updated_at();
create trigger trg_announcements_touch before update on public.announcements for each row execute function public.touch_updated_at();

create or replace function public.touch_profile()
returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;
create trigger trg_profiles_touch before update on public.profiles for each row execute function public.touch_profile();

-- ---------------------------------------------------------------------
-- RLS
-- ---------------------------------------------------------------------
alter table public.profiles      enable row level security;
alter table public.categories    enable row level security;
alter table public.activities    enable row level security;
alter table public.announcements enable row level security;

-- PROFILES: todos los usuarios activos leen (para nombres); solo la
-- Edge Function (service role) escribe. No hay políticas de escritura.
create policy profiles_select on public.profiles
  for select to authenticated using (public.is_active_user() or id = auth.uid());

-- CATEGORIES: leen todos, escribe el supervisor.
create policy categories_select on public.categories
  for select to authenticated using (public.is_active_user());
create policy categories_write on public.categories
  for all to authenticated using (public.is_supervisor()) with check (public.is_supervisor());

-- ANNOUNCEMENTS: leen todos, escribe el supervisor. El "Enterado" del
-- ingeniero pasa por la función ack_announcement().
create policy announcements_select on public.announcements
  for select to authenticated using (public.is_active_user());
create policy announcements_write on public.announcements
  for all to authenticated using (public.is_supervisor()) with check (public.is_supervisor());

-- ACTIVITIES
create policy activities_select on public.activities
  for select to authenticated using (public.is_active_user());

create policy activities_sup_all on public.activities
  for all to authenticated using (public.is_supervisor()) with check (public.is_supervisor());

-- Ingeniero: crea solo actividades propias
create policy activities_eng_insert on public.activities
  for insert to authenticated
  with check (engineer_id = public.current_app_id());

-- Ingeniero: modifica las suyas o toma una de la bandeja abierta (engineer_id = '')
create policy activities_eng_update on public.activities
  for update to authenticated
  using (engineer_id = public.current_app_id() or engineer_id = '')
  with check (engineer_id = public.current_app_id() or engineer_id = '');

-- Ingeniero: borra solo las suyas
create policy activities_eng_delete on public.activities
  for delete to authenticated
  using (engineer_id = public.current_app_id());

-- ---------------------------------------------------------------------
-- "Enterado" de avisos para ingenieros
-- ---------------------------------------------------------------------
create or replace function public.ack_announcement(p_id text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_app_id text;
  v_name   text;
begin
  select app_id, name into v_app_id, v_name
  from public.profiles where id = auth.uid() and is_active;
  if v_app_id is null then
    raise exception 'Usuario no autorizado';
  end if;

  update public.announcements
     set data = jsonb_set(
                  data, '{acks}',
                  coalesce(data->'acks', '{}'::jsonb) || jsonb_build_object(
                    v_app_id,
                    jsonb_build_object(
                      'at',   to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
                      'name', v_name)),
                  true)
   where id = p_id
     and not coalesce(data->'acks' ? v_app_id, false);
end $$;

revoke all on function public.ack_announcement(text) from public, anon;
grant execute on function public.ack_announcement(text) to authenticated;

-- Los helpers solo tienen sentido para usuarios autenticados
revoke all on function public.current_app_id()  from public, anon;
revoke all on function public.is_supervisor()   from public, anon;
revoke all on function public.is_active_user()  from public, anon;
grant execute on function public.current_app_id()  to authenticated;
grant execute on function public.is_supervisor()   to authenticated;
grant execute on function public.is_active_user()  to authenticated;

-- ---------------------------------------------------------------------
-- REALTIME
-- ---------------------------------------------------------------------
alter publication supabase_realtime add table public.profiles;
alter publication supabase_realtime add table public.categories;
alter publication supabase_realtime add table public.activities;
alter publication supabase_realtime add table public.announcements;
-- Para que los DELETE lleguen con el id completo
alter table public.activities    replica identity full;
alter table public.announcements replica identity full;
alter table public.categories    replica identity full;

-- ---------------------------------------------------------------------
-- DATOS INICIALES: catálogo de actividades
-- ---------------------------------------------------------------------
insert into public.categories (id, data) values
  ('cat01', '{"id":"cat01","name":"REVISION DASHBOARD","weight":1.0,"evidence":"Captura de pantalla del dashboard"}'),
  ('cat02', '{"id":"cat02","name":"REVISION VALIDADORES","weight":1.5,"evidence":"Lista de validadores revisados"}'),
  ('cat03', '{"id":"cat03","name":"ATENCION FOLIO","weight":2.0,"evidence":"Número de folio atendido"}'),
  ('cat04', '{"id":"cat04","name":"REVISION REPORTE MRP 7 a.m","weight":1.5,"evidence":"Captura del reporte MRP"}'),
  ('cat05', '{"id":"cat05","name":"REVISION REPORTE MRP 12 p.m","weight":1.5,"evidence":"Captura del reporte MRP"}'),
  ('cat06', '{"id":"cat06","name":"REVISION REPORTE MRP 5 p.m","weight":1.5,"evidence":"Captura del reporte MRP"}'),
  ('cat07', '{"id":"cat07","name":"ATENCION CAJEROS (GRUPO)","weight":2.5,"evidence":"Reporte de cajeros atendidos"}'),
  ('cat08', '{"id":"cat08","name":"RECEPCION/ENTREGA VALIDADORES VORTEX","weight":2.0,"evidence":"Acta de entrega/recepción"}'),
  ('cat09', '{"id":"cat09","name":"REVISION DE UNIDAD/VALIDADOR POR PETICION (GRUPO)","weight":2.5,"evidence":"Reporte de revisión"}'),
  ('cat10', '{"id":"cat10","name":"PRUEBAS AIPA VALIDADORES","weight":3.0,"evidence":"Resultados de pruebas AIPA"}'),
  ('cat11', '{"id":"cat11","name":"APOYO EN CAMPO PRUEBAS","weight":2.5,"evidence":"Reporte de campo"}'),
  ('cat12', '{"id":"cat12","name":"APOYO EN CAMPO NOCTURNO","weight":3.0,"evidence":"Reporte nocturno firmado"}'),
  ('cat13', '{"id":"cat13","name":"MANTENIMIENTO PREVENTIVO","weight":2.0,"evidence":"Check list de mantenimiento"}'),
  ('cat14', '{"id":"cat14","name":"CONFIGURACION EQUIPOS","weight":2.5,"evidence":"Registro de configuración"}'),
  ('cat15', '{"id":"cat15","name":"REPORTE INCIDENCIA","weight":2.0,"evidence":"Ticket de incidencia"}'),
  ('cat16', '{"id":"cat16","name":"CAPACITACION OPERADORES","weight":2.0,"evidence":"Lista de asistencia"}'),
  ('cat17', '{"id":"cat17","name":"ACTUALIZACION SOFTWARE","weight":2.5,"evidence":"Log de actualización"}'),
  ('cat18', '{"id":"cat18","name":"REVISION COMUNICACIONES","weight":1.5,"evidence":"Reporte de comunicaciones"}');
