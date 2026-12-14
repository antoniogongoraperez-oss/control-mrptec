-- =====================================================================
-- Módulos nuevos: Cajeros/TVM, Recepción/Entrega de validadores,
-- y archivos de evidencia en Supabase Storage.
-- =====================================================================

-- ---------------------------------------------------------------------
-- CAJEROS / TVM: todos los usuarios activos consultan (y copian la
-- contraseña); solo el supervisor agrega, edita o elimina.
-- ---------------------------------------------------------------------
create table public.atms (
  id          text primary key,
  data        jsonb not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);
create trigger trg_atms_touch before update on public.atms
  for each row execute function public.touch_updated_at();

alter table public.atms enable row level security;
create policy atms_select on public.atms
  for select to authenticated using (public.is_active_user());
create policy atms_write on public.atms
  for all to authenticated using (public.is_supervisor()) with check (public.is_supervisor());

-- ---------------------------------------------------------------------
-- RECEPCIÓN / ENTREGA DE VALIDADORES
-- Un registro por validador. El ingeniero captura y consulta; solo el
-- supervisor edita o elimina.
-- ---------------------------------------------------------------------
create table public.validator_movements (
  id          text primary key,
  data        jsonb not null,
  created_by  text generated always as (coalesce(data->>'createdBy','')) stored,
  mov_date    text generated always as (data->>'date') stored,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);
create index validator_movements_date_idx on public.validator_movements (mov_date);
create trigger trg_validator_movements_touch before update on public.validator_movements
  for each row execute function public.touch_updated_at();

alter table public.validator_movements enable row level security;
create policy valmov_select on public.validator_movements
  for select to authenticated using (public.is_active_user());
create policy valmov_insert on public.validator_movements
  for insert to authenticated
  with check (public.is_supervisor() or created_by = public.current_app_id());
create policy valmov_sup_update on public.validator_movements
  for update to authenticated using (public.is_supervisor()) with check (public.is_supervisor());
create policy valmov_sup_delete on public.validator_movements
  for delete to authenticated using (public.is_supervisor());

-- Listas desplegables (quién entrega, quién recibe, unidades)
create table public.catalog_items (
  id          text primary key,
  data        jsonb not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);
create trigger trg_catalog_items_touch before update on public.catalog_items
  for each row execute function public.touch_updated_at();

alter table public.catalog_items enable row level security;
create policy catalog_items_select on public.catalog_items
  for select to authenticated using (public.is_active_user());
create policy catalog_items_write on public.catalog_items
  for all to authenticated using (public.is_supervisor()) with check (public.is_supervisor());

-- ---------------------------------------------------------------------
-- Privilegios (los proyectos nuevos no los dan solos)
-- ---------------------------------------------------------------------
grant all on public.atms, public.validator_movements, public.catalog_items to service_role;
grant select, insert, update, delete on public.atms, public.validator_movements, public.catalog_items to authenticated;
revoke all on public.atms, public.validator_movements, public.catalog_items from anon;

-- ---------------------------------------------------------------------
-- Tiempo real
-- ---------------------------------------------------------------------
alter publication supabase_realtime add table public.atms;
alter publication supabase_realtime add table public.validator_movements;
alter publication supabase_realtime add table public.catalog_items;
alter table public.atms                replica identity full;
alter table public.validator_movements replica identity full;
alter table public.catalog_items       replica identity full;

-- ---------------------------------------------------------------------
-- EVIDENCIAS: bucket privado. Cada quien sube a su carpeta
-- (<app_id>/...); todos los usuarios activos pueden ver; borra el dueño
-- o el supervisor. Límite: 20 MB por archivo.
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values ('evidencias', 'evidencias', false, 20971520)
on conflict (id) do nothing;

create policy evidencias_select on storage.objects
  for select to authenticated
  using (bucket_id = 'evidencias' and public.is_active_user());

create policy evidencias_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'evidencias'
    and public.is_active_user()
    and (storage.foldername(name))[1] = public.current_app_id()
  );

create policy evidencias_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'evidencias'
    and ((storage.foldername(name))[1] = public.current_app_id() or public.is_supervisor())
  );
