// Crea los usuarios iniciales en Supabase Auth + profiles.
// Se corre UNA vez desde tu PC, con la service role key en una variable
// de entorno de la terminal (nunca en el repo ni en Vercel).
//
//   $env:SUPABASE_URL="https://xxxx.supabase.co"
//   $env:SUPABASE_SERVICE_ROLE_KEY="eyJ..."
//   npm run seed:users
import { randomInt } from 'node:crypto';

const URL_ = process.env.SUPABASE_URL;
const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
const DOMAIN = process.env.LOGIN_EMAIL_DOMAIN || 'mrp-ops.local';
if (!URL_ || !KEY) {
  console.error('✕ Define SUPABASE_URL y SUPABASE_SERVICE_ROLE_KEY en la terminal antes de correr esto.');
  process.exit(1);
}

// app_id se mantiene igual que en la versión anterior para no romper nada
const USERS = [
  { app_id: 'supervisor', username: 'supervisor', name: 'Supervisor', role: 'supervisor' },
  { app_id: 'daniel',     username: 'daniel',     name: 'Daniel',     role: 'engineer' },
  { app_id: 'carlos',     username: 'carlos',     name: 'Carlos',     role: 'engineer' },
  { app_id: 'antonio',    username: 'antonio',    name: 'Antonio',    role: 'engineer' },
  { app_id: 'jesus',      username: 'jesus',      name: 'Jesús',      role: 'engineer' },
];

const headers = { apikey: KEY, 'Content-Type': 'application/json' };
if (KEY.startsWith('eyJ')) headers.Authorization = `Bearer ${KEY}`; // llaves legacy (JWT)
const genPass = () => {
  const abc = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789';
  let p = 'Mrp-';
  for (let i = 0; i < 10; i++) p += abc[randomInt(abc.length)];
  return p;
};

const out = [];
for (const u of USERS) {
  const exists = await fetch(`${URL_}/rest/v1/profiles?username=eq.${u.username}&select=id`, { headers }).then(r => r.json());
  if (Array.isArray(exists) && exists.length) { console.log(`• ${u.username}: ya existe, se omite`); continue; }

  const password = genPass();
  const res = await fetch(`${URL_}/auth/v1/admin/users`, {
    method: 'POST', headers,
    body: JSON.stringify({ email: `${u.username}@${DOMAIN}`, password, email_confirm: true, user_metadata: { username: u.username, name: u.name } }),
  });
  let body = await res.json();
  if (!res.ok) {
    // Si el usuario de Auth ya existe (corrida anterior a medias), lo reutilizamos
    const email = `${u.username}@${DOMAIN}`;
    const list = await fetch(`${URL_}/auth/v1/admin/users?per_page=1000`, { headers }).then(r => r.json());
    const found = (list.users || []).find(x => (x.email || '').toLowerCase() === email);
    if (!found) { console.error(`✕ ${u.username}:`, body.msg || body.message || body.error_description || res.status); continue; }
    const upd = await fetch(`${URL_}/auth/v1/admin/users/${found.id}`, {
      method: 'PUT', headers, body: JSON.stringify({ password, email_confirm: true }),
    });
    if (!upd.ok) { console.error(`✕ ${u.username}: no se pudo actualizar`, await upd.text()); continue; }
    body = { id: found.id };
  }

  const pr = await fetch(`${URL_}/rest/v1/profiles`, {
    method: 'POST', headers: { ...headers, Prefer: 'return=minimal' },
    body: JSON.stringify({ id: body.id, ...u, is_active: true }),
  });
  if (!pr.ok) { console.error(`✕ perfil ${u.username}:`, await pr.text()); continue; }
  out.push({ usuario: u.username, contraseña: password, rol: u.role });
}

if (out.length) {
  console.log('\n✓ Usuarios creados. Copia estas contraseñas temporales AHORA, no se vuelven a mostrar:\n');
  console.table(out);
  console.log('El supervisor puede cambiarlas después en Gestión de Usuarios → 🔑 Contraseña.');
}
