# nidou store — setup guide

The store is one static file (`index.html`) plus Supabase for the catalog, photos, login, and orders. Everything below uses free plans.

## What you need

- A free [Supabase](https://supabase.com) account.
- A free static host (Netlify Drop, Cloudflare Pages, GitHub Pages, or Vercel).
- Your owner email and a strong password for the admin account.

## 1. Create the Supabase project

1. Go to [supabase.com](https://supabase.com) → **New project**.
2. Pick a region near Algeria (for example Frankfurt / `eu-central-1`), set a database password, and create the project.

## 2. Run the SQL

1. In the Supabase dashboard open **SQL Editor → New query**.
2. Paste the full contents of [`supabase/schema.sql`](supabase/schema.sql) and click **Run**.
   This creates the tables, row-level security, the order function, and the `product-images` storage bucket.
   If you already ran `schema.sql` before the multiple-photos update, run [`supabase/upgrade-photos-cart.sql`](supabase/upgrade-photos-cart.sql) once in a new query to add the `images` column.
3. (Optional, for a ready-made catalog) Open a new query, paste [`supabase/seed.sql`](supabase/seed.sql), and click **Run**. It adds 4 categories and 41 products scanned from the boutique Instagram, with the photos in `assets/img/insta/`. 10 products are visible with the price from the post caption. 31 products (named in the captions but without a price) are added **hidden**: open `#admin` → **Products**, set the price, and switch them to visible.

## 3. Set your owner email

In **SQL Editor → New query**, run this with your real email (lowercase):

```sql
update public.app_settings
set admin_email = 'you@example.com', updated_at = now()
where id = 1;
```

This email is the only account that can read orders or change the catalog.

## 4. Create the admin login and turn off sign-ups

1. Go to **Authentication → Users → Add user → Create new user**.
2. Use the **same email** as in step 3 and a strong password. Turn on **Auto Confirm User** if the option is shown.
3. Go to **Authentication → Sign In / Providers** (the exact menu name can change) and turn **off** “Allow new users to sign up” for Email. Keep the Email provider enabled so you can sign in.
4. Do not create any other users. There is no sign-up screen in the store.

## 5. Add your keys to `index.html`

Open `index.html` in any text editor. At the top, find:

```js
window.NIDOU_CONFIG = {
  SUPABASE_URL: "",
  SUPABASE_ANON_KEY: "",
  ADMIN_EMAIL: ""
};
```

Fill it like this:

```js
window.NIDOU_CONFIG = {
  SUPABASE_URL: "https://YOUR-PROJECT-ID.supabase.co",
  SUPABASE_ANON_KEY: "YOUR-ANON-PUBLIC-KEY",
  ADMIN_EMAIL: "you@example.com"
};
```

- **Project URL** and **anon public key**: Supabase dashboard → **Project Settings → API**.
- `ADMIN_EMAIL` must match `app_settings.admin_email` from step 3.
- The anon key is made for the browser and is protected by row-level security. Never put the `service_role` key in `index.html`.

When these three fields are filled, the store switches from preview mode to live Supabase mode automatically.

## 6. Host it for free

Upload the whole folder (`index.html`, `assets/`, `_headers`, `vercel.json`, and this guide if you want) to any static host:

- **Netlify Drop** — drag the folder onto [app.netlify.com/drop](https://app.netlify.com/drop).
- **Cloudflare Pages** — create a Pages project and upload the folder.
- **GitHub Pages** — push the folder to a repository and enable Pages.
- **Vercel** — import the repository as a static project.

No build command is needed. After you get your URL, add it in Supabase under **Authentication → URL Configuration → Site URL** (good practice; password login works without email links).

## 7. Open the admin

There is **no admin button** on the store. Go to:

```
https://your-site-address/#admin
```

Sign in with the email and password from step 4. From there you can:

- See cash-on-delivery orders and mark them as done.
- Add, edit, and delete products and categories.
- Upload photos (stored in the `product-images` bucket) or use an image URL.
- Set prices, discounts, sizes, sort order, visibility, and “New drop” status.

## Preview mode (before Supabase is connected)

If the three config fields are empty, the store runs in preview mode with the Instagram catalog (10 visible products, 31 hidden drafts) and saves changes only in your browser (`localStorage`). Try the admin at `#admin` with:

- Email: `admin@nidou.dz`
- Password: `nidou-demo`

Preview mode turns off automatically as soon as `SUPABASE_URL` and `SUPABASE_ANON_KEY` are filled.

## Security — what the SQL enforces

- **Row-level security is on** for all tables.
- The public (not signed in) can read only **active** categories and products.
- Only the account whose email matches `app_settings.admin_email` can read orders, read order items, or insert/update/delete products, categories, and storage objects. This is checked with `public.is_admin()` from the signed-in user's JWT email.
- Direct inserts into `orders` and `order_items` are blocked. Orders are created only by `public.create_order(...)`.
- `create_order` reads the product price and discount from the database, checks that the product is active and the size exists, and calculates each line total and the order total itself. The browser never sends a price or total.
- The starter seed file and preview mode never contain real customer data.

## Notes

- **Free Supabase projects pause after inactivity.** If the store has been idle for a long time, open the Supabase dashboard and restore the project.
- **Speed and cache headers:** `_headers` (for Netlify and Cloudflare Pages) and `vercel.json` (for Vercel) give the fonts, catalog photos, and `supabase.js` a one-year cache, and send security headers (including `frame-ancestors`). GitHub Pages ignores both files and keeps its fixed 10-minute cache. If you want the one-year cache, host the same folder on Cloudflare Pages or Netlify.
- **Content Security Policy:** `index.html` has a CSP `<meta>` tag. It allows scripts and styles from the site and the page itself, images from the site or any HTTPS address, and data only to the Supabase project in `NIDOU_CONFIG`. If you move to another Supabase project, update the Supabase address in the `<meta>` tag, `_headers`, and `vercel.json`.
- **Photos:** `assets/img/insta/` holds the 900 px catalog photos plus `-240`, `-480`, and `-720` copies. The store picks the best size for each screen with `srcset`. Photos you add later from `#admin` upload as one file (resized to about 1600 px WebP).
- **Readable code:** the CSS and the app script inside `index.html` are minified to keep the page small. The three config values at the top of `index.html` are still easy to edit. Make product and price changes in `#admin`, not in the code.
- **Photos:** JPG, PNG, and WebP up to 12 MB are resized in the browser to about 1600 px WebP before upload to keep the store fast. GIFs up to 8 MB are uploaded as-is (use them only for small animations).
- **To change the owner email later:** update `app_settings.admin_email`, create or use that auth user, and change `ADMIN_EMAIL` in `index.html`.
- **Catalog photos:** `assets/img/insta/` holds the photos from the @boutique_nidou Instagram. `catalog-source.json` lists the source post of every product. The hero photos are Pexels stock; see [`CREDITS.md`](CREDITS.md).
- **Hidden draft products (preview mode too):** do not delete the browser data if you change prices in preview mode, or the 31 hidden drafts go back to their default. In live mode the changes are saved in Supabase.
- **Logo:** `assets/logo.svg` is a vector rebuild of your round `nidou` mark. You can replace the file with your original logo using the same name (`assets/logo.svg`) and it will update everywhere.
- **Local preview:** run `python3 -m http.server 3000` in this folder and open `http://localhost:3000`.

## Quick checklist

- [ ] `schema.sql` ran without errors
- [ ] `seed.sql` ran (optional)
- [ ] `app_settings.admin_email` updated
- [ ] admin user created with the same email
- [ ] public sign-ups disabled
- [ ] `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `ADMIN_EMAIL` filled in `index.html`
- [ ] site deployed over HTTPS
- [ ] `#admin` login works; a test order appears in Orders
