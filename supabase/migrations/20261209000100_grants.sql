-- Los proyectos nuevos de Supabase no otorgan privilegios automáticos
-- sobre tablas nuevas. RLS sigue decidiendo qué filas ve/edita cada quien;
-- esto solo abre la puerta de la tabla a los roles correctos.

grant usage on schema public to authenticated, service_role;

-- service_role (Edge Function y script de seed): acceso total
grant all on public.profiles, public.categories, public.activities, public.announcements to service_role;

-- usuarios con sesión: perfiles solo lectura; lo demás lo filtra RLS
grant select on public.profiles to authenticated;
grant select, insert, update, delete on public.categories, public.activities, public.announcements to authenticated;

-- funciones
grant execute on function public.current_app_id(), public.is_supervisor(), public.is_active_user(), public.ack_announcement(text)
  to authenticated, service_role;

-- anon (sin sesión) no toca nada
revoke all on public.profiles, public.categories, public.activities, public.announcements from anon;
