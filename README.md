# MRP Technology Solutions — Control Operativo

App de control semanal de actividades (supervisor + ingenieros).
Frontend estático (`public/index.html`) en **Vercel**, datos y login en **Supabase**.

## Qué hay aquí

| Ruta | Qué es |
|---|---|
| `public/index.html` | La app. Ya no usa localStorage: lee y escribe en Supabase y se actualiza en tiempo real entre usuarios. |
| `scripts/build-config.mjs` | Genera `public/config.js` con la URL y la anon key a partir de variables de entorno (lo corre Vercel al desplegar). |
| `scripts/seed-users.mjs` | Crea los 5 usuarios iniciales con contraseñas aleatorias. Se corre una sola vez. |
| `supabase/migrations/…_init.sql` | Tablas, RLS, función de "Enterado", realtime y catálogo de actividades. |
| `supabase/functions/admin-users` | Edge Function para crear/editar usuarios, cambiar contraseñas y activar/desactivar (solo supervisor). |

## Seguridad (lo que cambió respecto al HTML original)

- Las contraseñas ya **no** están en el código ni en el navegador: viven en Supabase Auth (con hash).
- El login usa `usuario` → internamente `usuario@mrp-ops.local`. Nadie necesita correo real.
- RLS: un ingeniero solo puede crear/editar/borrar **sus** actividades o tomar una de la bandeja abierta; avisos y catálogo solo los edita el supervisor; una cuenta desactivada no ve nada.
- La **service role key** solo se usa en tu terminal (seed) y dentro de Supabase (Edge Function). **Nunca** va en Vercel ni en el repo.
- Contraseña mínima: 8 caracteres.

---

## Despliegue paso a paso (PowerShell)

Requisitos en la PC: **Git** y **Node.js 18+**.

### 1. Repositorio en GitHub

Crea un repositorio **vacío** en la cuenta de GitHub del cliente (sin README ni .gitignore) desde github.com → New repository. Luego:

```powershell
cd C:\Users\carlos\Projects\control-mrp\mrp-ops
git init
git add .
git commit -m "Control Operativo MRP: app + Supabase + Vercel"
git branch -M main
git remote add origin https://github.com/USUARIO_O_ORG/NOMBRE-REPO.git
git push -u origin main
```

Si Git te pide identidad la primera vez:

```powershell
git config --global user.name "Tu Nombre"
git config --global user.email "tu@correo.com"
```

### 2. Proyecto en Supabase

1. En supabase.com (cuenta del cliente) → **New project**. Anota el **Project ref** (lo que va antes de `.supabase.co`).
2. En **Authentication → Sign In / Providers → Email**: deja Email activado y **desactiva "Allow new users to sign up"** (los usuarios solo se crean desde la app).
3. Desde la carpeta del proyecto:

```powershell
cd C:\Users\carlos\Projects\control-mrp\mrp-ops
npx supabase login
npx supabase link --project-ref TU_PROJECT_REF
npx supabase db push
npx supabase functions deploy admin-users
```

`supabase login` abre el navegador para que inicies sesión. `link` te pedirá la contraseña de la base de datos del proyecto.

### 3. Usuarios iniciales

En Supabase → **Project Settings → API Keys** copia la **service_role / secret key**. Úsala solo en esta terminal:

```powershell
$env:SUPABASE_URL="https://TU_PROJECT_REF.supabase.co"
$env:SUPABASE_SERVICE_ROLE_KEY="PEGA_AQUI_LA_SERVICE_ROLE_KEY"
npm run seed:users
Remove-Item Env:SUPABASE_SERVICE_ROLE_KEY
```

Imprime una tabla con usuario y contraseña temporal de cada quien. Cópiala y repártela; no se vuelve a mostrar (si se pierde, el supervisor la cambia desde la app).

### 4. Vercel

1. vercel.com (cuenta del cliente) → **Add New → Project** → importa el repo de GitHub.
2. Framework Preset: **Other**. No toques Build/Output: los toma de `vercel.json`.
3. **Environment Variables**:
   - `SUPABASE_URL` = `https://TU_PROJECT_REF.supabase.co`
   - `SUPABASE_ANON_KEY` = la **anon / publishable** key (NO la service role; el build se niega si la pones).
4. **Deploy**.

Cada `git push` a `main` vuelve a desplegar solo:

```powershell
git add .
git commit -m "Describe el cambio"
git push
```

### Probar en local (opcional)

```powershell
Copy-Item .env.example .env
notepad .env
npm run dev
```

---

## Notas

- Las actividades de ejemplo del HTML original **no** se suben (era data de demo). El catálogo de 18 categorías sí.
- Si cambian el dominio interno de login, define `LOGIN_EMAIL_DOMAIN` igual en Vercel, en la terminal del seed y como secreto de la función (`npx supabase secrets set LOGIN_EMAIL_DOMAIN=...`).
- La evidencia sigue guardándose como nombre o URL (no se suben archivos). Si se quiere subir archivos reales, el siguiente paso es Supabase Storage.
