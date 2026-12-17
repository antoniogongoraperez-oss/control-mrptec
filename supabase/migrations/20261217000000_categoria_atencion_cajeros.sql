-- Categoría "ATENCION CAJEROS": al elegirla, la app pide el cajero atendido
-- (lista de Cajeros / TVM). Solo se crea si todavía no existe con ese nombre.
insert into public.categories (id, data)
select 'cat_atencion_cajeros',
       '{"id":"cat_atencion_cajeros","name":"ATENCION CAJEROS","weight":2.5,"evidence":"Reporte de cajero atendido"}'::jsonb
where not exists (
  select 1 from public.categories
  where upper(trim(data->>'name')) = 'ATENCION CAJEROS'
);
