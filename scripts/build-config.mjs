// Genera public/config.js a partir de variables de entorno.
// En Vercel: Settings → Environment Variables → SUPABASE_URL y SUPABASE_ANON_KEY.
// La anon/publishable key es pública por diseño; la seguridad la pone RLS.
import { writeFileSync, existsSync, readFileSync } from 'node:fs';

// Permite un .env local sencillo (KEY=VALUE) para desarrollo
if (existsSync('.env')) {
  for (const line of readFileSync('.env', 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
    if (m && !process.env[m[1]]) process.env[m[1]] = m[2].replace(/^["']|["']$/g, '');
  }
}

const url = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL;
const key = process.env.SUPABASE_ANON_KEY || process.env.SUPABASE_PUBLISHABLE_KEY || process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY || process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
const domain = process.env.LOGIN_EMAIL_DOMAIN || 'mrp-ops.local';

if (!url || !key) {
  console.error('✕ Faltan SUPABASE_URL y/o SUPABASE_ANON_KEY en las variables de entorno.');
  process.exit(1);
}
const jwtRole = (() => {
  try { return JSON.parse(Buffer.from(key.split('.')[1], 'base64url').toString()).role; } catch { return null; }
})();
if (key.startsWith('sb_secret_') || jwtRole === 'service_role') {
  console.error('✕ Pusiste la SERVICE ROLE / secret key. Esa NO va en el frontend. Usa la anon/publishable key.');
  process.exit(1);
}

const cfg = { SUPABASE_URL: url, SUPABASE_ANON_KEY: key, LOGIN_EMAIL_DOMAIN: domain };
writeFileSync('public/config.js', `window.MRP_CONFIG = ${JSON.stringify(cfg, null, 2)};\n`);
console.log('✓ public/config.js generado para', url);
