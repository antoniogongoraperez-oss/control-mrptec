// Edge Function: admin-users
// Gestión de usuarios (crear, editar, restablecer contraseña, activar/desactivar).
// Solo la puede usar un supervisor activo. Usa la service role key, que
// NUNCA sale del servidor de Supabase.
import { createClient } from "npm:@supabase/supabase-js@2";

const EMAIL_DOMAIN = Deno.env.get("LOGIN_EMAIL_DOMAIN") ?? "mrp-ops.local";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const cleanUsername = (u: unknown) =>
  String(u ?? "").trim().toLowerCase().replace(/\s+/g, "");

const validUsername = (u: string) => /^[a-z0-9._-]{2,40}$/.test(u);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

  // 1) ¿Quién llama?
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!jwt) return json({ error: "No autenticado" }, 401);
  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
  const { data: who, error: whoErr } = await admin.auth.getUser(jwt);
  if (whoErr || !who?.user) return json({ error: "No autenticado" }, 401);
  const { data: caller } = await admin
    .from("profiles").select("id, app_id, role, is_active").eq("id", who.user.id).maybeSingle();
  if (!caller || caller.role !== "supervisor" || !caller.is_active) {
    return json({ error: "Solo un supervisor puede administrar usuarios" }, 403);
  }

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "JSON inválido" }, 400); }
  const action = String(body.action ?? "");

  const findByAppId = async (appId: string) => {
    const { data } = await admin.from("profiles").select("*").eq("app_id", appId).maybeSingle();
    return data;
  };

  try {
    // ── CREAR ───────────────────────────────────────────────────────
    if (action === "create") {
      const username = cleanUsername(body.username);
      const name = String(body.name ?? "").trim();
      const role = String(body.role ?? "engineer");
      const password = String(body.password ?? "");
      if (!name || !validUsername(username)) return json({ error: "Nombre o usuario inválido (usa letras, números, punto o guion)" }, 400);
      if (!["supervisor", "engineer"].includes(role)) return json({ error: "Rol inválido" }, 400);
      if (password.length < 8) return json({ error: "La contraseña debe tener al menos 8 caracteres" }, 400);

      const { data: dup } = await admin.from("profiles").select("id").eq("username", username).maybeSingle();
      if (dup) return json({ error: `El usuario "${username}" ya existe` }, 409);

      const appId = "usr_" + crypto.randomUUID().replace(/-/g, "").slice(0, 10);
      const { data: created, error } = await admin.auth.admin.createUser({
        email: `${username}@${EMAIL_DOMAIN}`, password, email_confirm: true,
        user_metadata: { username, name },
      });
      if (error || !created.user) return json({ error: error?.message ?? "No se pudo crear" }, 400);

      const { error: pErr } = await admin.from("profiles").insert({
        id: created.user.id, app_id: appId, username, name, role, is_active: true,
      });
      if (pErr) {
        await admin.auth.admin.deleteUser(created.user.id);
        return json({ error: pErr.message }, 400);
      }
      return json({ ok: true, app_id: appId });
    }

    const target = await findByAppId(String(body.app_id ?? ""));
    if (!target) return json({ error: "Usuario no encontrado" }, 404);

    // ── EDITAR ──────────────────────────────────────────────────────
    if (action === "update") {
      const username = cleanUsername(body.username);
      const name = String(body.name ?? "").trim();
      const role = String(body.role ?? target.role);
      if (!name || !validUsername(username)) return json({ error: "Nombre o usuario inválido" }, 400);
      if (!["supervisor", "engineer"].includes(role)) return json({ error: "Rol inválido" }, 400);
      if (target.id === caller.id && role !== "supervisor") {
        return json({ error: "No puedes quitarte el rol de supervisor a ti mismo" }, 400);
      }
      if (username !== target.username) {
        const { data: dup } = await admin.from("profiles").select("id").eq("username", username).maybeSingle();
        if (dup) return json({ error: `El usuario "${username}" ya existe` }, 409);
        const { error } = await admin.auth.admin.updateUserById(target.id, {
          email: `${username}@${EMAIL_DOMAIN}`, email_confirm: true,
        });
        if (error) return json({ error: error.message }, 400);
      }
      const { error } = await admin.from("profiles").update({ username, name, role }).eq("id", target.id);
      if (error) return json({ error: error.message }, 400);
      return json({ ok: true });
    }

    // ── RESTABLECER CONTRASEÑA ──────────────────────────────────────
    if (action === "reset_password") {
      const password = String(body.password ?? "");
      if (password.length < 8) return json({ error: "La contraseña debe tener al menos 8 caracteres" }, 400);
      const { error } = await admin.auth.admin.updateUserById(target.id, { password });
      if (error) return json({ error: error.message }, 400);
      return json({ ok: true });
    }

    // ── ACTIVAR / DESACTIVAR ────────────────────────────────────────
    if (action === "set_active") {
      if (target.id === caller.id) return json({ error: "No puedes desactivarte a ti mismo" }, 400);
      const active = Boolean(body.active);
      const { error: aErr } = await admin.auth.admin.updateUserById(target.id, {
        ban_duration: active ? "none" : "876000h",
      });
      if (aErr) return json({ error: aErr.message }, 400);
      const { error } = await admin.from("profiles").update({ is_active: active }).eq("id", target.id);
      if (error) return json({ error: error.message }, 400);
      return json({ ok: true });
    }

    return json({ error: "Acción desconocida" }, 400);
  } catch (e) {
    return json({ error: (e as Error).message ?? "Error interno" }, 500);
  }
});
