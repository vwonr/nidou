-- ============================================================================
--  nidou store - Supabase schema, row-level security, storage and order RPC
--  Run this whole file once in: Supabase Dashboard -> SQL Editor -> New query.
--  Then run the "update app_settings" line from SETUP.md with YOUR email.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Settings (owner email). RLS is on and nobody gets direct access.
-- ---------------------------------------------------------------------------
create table if not exists public.app_settings (
  id smallint primary key default 1 check (id = 1),
  admin_email text not null,
  updated_at timestamptz not null default now(),
  constraint app_settings_email_format check (admin_email = lower(btrim(admin_email)) and position('@' in admin_email) > 1)
);

insert into public.app_settings (id, admin_email)
values (1, 'louaixzoubra3@gmail.com')
on conflict (id) do nothing;

-- ---------------------------------------------------------------------------
-- 2. Catalog tables
-- ---------------------------------------------------------------------------
create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'),
  name_en text not null check (char_length(btrim(name_en)) between 1 and 80),
  name_fr text,
  name_ar text,
  image_url text,
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  category_id uuid references public.categories(id) on delete set null,
  name_en text not null check (char_length(btrim(name_en)) between 1 and 120),
  name_fr text,
  name_ar text,
  description_en text,
  description_fr text,
  description_ar text,
  price numeric(10,2) not null check (price >= 0),
  discount_percent integer not null default 0 check (discount_percent between 0 and 90),
  image_url text,
  images text[] not null default '{}',
  sizes text[] not null default array['S','M','L','XL']::text[] check (cardinality(sizes) between 1 and 12),
  is_active boolean not null default true,
  is_featured boolean not null default false,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.products add column if not exists images text[] not null default '{}';

create index if not exists products_category_id_idx on public.products (category_id);
create index if not exists products_storefront_idx on public.products (is_active, sort_order, created_at desc);
create index if not exists categories_storefront_idx on public.categories (is_active, sort_order);

-- ---------------------------------------------------------------------------
-- 3. Orders. Totals are written only by the database function below.
-- ---------------------------------------------------------------------------
create sequence if not exists public.order_number_seq start with 1 increment by 1;

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_code text not null unique default (
    'NID-' || to_char(now(), 'YYMM') || '-' || lpad(nextval('public.order_number_seq')::text, 4, '0')
  ),
  first_name text not null check (char_length(btrim(first_name)) between 2 and 60),
  last_name text not null check (char_length(btrim(last_name)) between 2 and 60),
  phone text not null check (phone ~ '^0[567][0-9]{8}$'),
  wilaya_code smallint not null check (wilaya_code between 1 and 58),
  address text not null check (char_length(btrim(address)) between 10 and 300),
  total numeric(12,2) not null check (total >= 0),
  status text not null default 'pending' check (status in ('pending', 'done')),
  created_at timestamptz not null default now(),
  done_at timestamptz
);

create index if not exists orders_status_created_idx on public.orders (status, created_at desc);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  size text not null,
  quantity integer not null check (quantity between 1 and 20),
  unit_price numeric(10,2) not null check (unit_price >= 0),
  line_total numeric(12,2) not null check (line_total >= 0),
  created_at timestamptz not null default now()
);

create index if not exists order_items_order_id_idx on public.order_items (order_id);

-- ---------------------------------------------------------------------------
-- 4. Helper functions
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists categories_set_updated_at on public.categories;
create trigger categories_set_updated_at
before update on public.categories
for each row execute function public.set_updated_at();

drop trigger if exists products_set_updated_at on public.products;
create trigger products_set_updated_at
before update on public.products
for each row execute function public.set_updated_at();

-- True only when the signed-in user's email matches the owner email in app_settings.
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.app_settings s
    where s.id = 1
      and lower(s.admin_email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  );
$$;

-- Public order placement. Prices, discounts and the total come from the database.
-- The client sends only: customer details and [{ product_id, size, quantity }].
create or replace function public.create_order(p_customer jsonb, p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_first text;
  v_last text;
  v_phone text;
  v_wilaya integer;
  v_address text;
  v_item jsonb;
  v_line jsonb;
  v_product public.products%rowtype;
  v_size text;
  v_qty integer;
  v_unit numeric(10,2);
  v_line_total numeric(12,2);
  v_total numeric(12,2) := 0;
  v_lines jsonb := '[]'::jsonb;
  v_order public.orders%rowtype;
begin
  if p_customer is null or jsonb_typeof(p_customer) <> 'object' then
    raise exception 'Invalid customer details';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Your order is empty';
  end if;
  if jsonb_array_length(p_items) > 20 then
    raise exception 'Too many items in one order';
  end if;

  v_first := btrim(coalesce(p_customer ->> 'first_name', ''));
  v_last := btrim(coalesce(p_customer ->> 'last_name', ''));
  v_phone := regexp_replace(coalesce(p_customer ->> 'phone', ''), '[^0-9]', '', 'g');
  v_address := btrim(coalesce(p_customer ->> 'address', ''));

  begin
    v_wilaya := (p_customer ->> 'wilaya_code')::integer;
  exception when others then
    v_wilaya := null;
  end;

  if char_length(v_first) not between 2 and 60 then
    raise exception 'Invalid first name';
  end if;
  if char_length(v_last) not between 2 and 60 then
    raise exception 'Invalid last name';
  end if;
  if v_phone !~ '^0[567][0-9]{8}$' then
    raise exception 'Invalid phone number';
  end if;
  if v_wilaya is null or v_wilaya not between 1 and 58 then
    raise exception 'Invalid wilaya';
  end if;
  if char_length(v_address) not between 10 and 300 then
    raise exception 'Invalid address';
  end if;

  for v_item in select value from jsonb_array_elements(p_items) loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception 'Invalid order item';
    end if;

    v_size := btrim(coalesce(v_item ->> 'size', ''));
    begin
      v_qty := (v_item ->> 'quantity')::integer;
    exception when others then
      v_qty := null;
    end;

    if v_qty is null or v_qty not between 1 and 20 then
      raise exception 'Invalid quantity';
    end if;
    if v_size = '' then
      raise exception 'Size is required';
    end if;

    select p.*
      into v_product
      from public.products p
     where p.id = (v_item ->> 'product_id')::uuid
       and p.is_active = true;

    if not found then
      raise exception 'Product is not available';
    end if;
    if not (v_size = any(v_product.sizes)) then
      raise exception 'This size is not available';
    end if;

    -- Never trust a price from the browser.
    v_unit := round(v_product.price * (1 - (v_product.discount_percent::numeric / 100)), 2);
    v_line_total := round(v_unit * v_qty, 2);
    v_total := v_total + v_line_total;

    v_lines := v_lines || jsonb_build_object(
      'product_id', v_product.id,
      'product_name', coalesce(nullif(btrim(v_product.name_fr), ''), v_product.name_en),
      'size', v_size,
      'quantity', v_qty,
      'unit_price', v_unit,
      'line_total', v_line_total
    );
  end loop;

  insert into public.orders (first_name, last_name, phone, wilaya_code, address, total)
  values (v_first, v_last, v_phone, v_wilaya, v_address, v_total)
  returning * into v_order;

  insert into public.order_items (order_id, product_id, product_name, size, quantity, unit_price, line_total)
  select
    v_order.id,
    (l ->> 'product_id')::uuid,
    l ->> 'product_name',
    l ->> 'size',
    (l ->> 'quantity')::integer,
    (l ->> 'unit_price')::numeric,
    (l ->> 'line_total')::numeric
  from jsonb_array_elements(v_lines) as l;

  return jsonb_build_object(
    'id', v_order.id,
    'order_code', v_order.order_code,
    'total', v_order.total
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Row-level security
-- ---------------------------------------------------------------------------
alter table public.app_settings enable row level security;
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;

-- app_settings: no policies. Only the owner (SQL editor / service role) can read it.

-- Categories: everyone sees active categories; only the owner manages them.
drop policy if exists "Public can read active categories" on public.categories;
create policy "Public can read active categories"
  on public.categories for select
  to anon, authenticated
  using (is_active = true);

drop policy if exists "Owner manages categories" on public.categories;
create policy "Owner manages categories"
  on public.categories for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- Products: everyone sees active products; only the owner manages all products.
drop policy if exists "Public can read active products" on public.products;
create policy "Public can read active products"
  on public.products for select
  to anon, authenticated
  using (is_active = true);

drop policy if exists "Owner manages products" on public.products;
create policy "Owner manages products"
  on public.products for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- Orders: only the owner reads or updates them. Nobody inserts directly:
-- inserts happen only through public.create_order().
drop policy if exists "Owner reads orders" on public.orders;
create policy "Owner reads orders"
  on public.orders for select
  to authenticated
  using (public.is_admin());

drop policy if exists "Owner updates orders" on public.orders;
create policy "Owner updates orders"
  on public.orders for update
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists "Owner reads order items" on public.order_items;
create policy "Owner reads order items"
  on public.order_items for select
  to authenticated
  using (public.is_admin());

-- ---------------------------------------------------------------------------
-- 6. Table and function privileges (second lock next to RLS)
-- ---------------------------------------------------------------------------
revoke all on table public.app_settings from anon, authenticated;
revoke all on table public.orders from anon, authenticated;
revoke all on table public.order_items from anon, authenticated;
revoke all on table public.products from anon, authenticated;
revoke all on table public.categories from anon, authenticated;
revoke all on sequence public.order_number_seq from anon, authenticated;

grant select on table public.categories to anon, authenticated;
grant select, insert, update, delete on table public.categories to authenticated;
grant select on table public.products to anon, authenticated;
grant select, insert, update, delete on table public.products to authenticated;

grant select on table public.orders to authenticated;
grant update (status, done_at) on table public.orders to authenticated;
grant select on table public.order_items to authenticated;

revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;
revoke all on function public.create_order(jsonb, jsonb) from public;
grant execute on function public.create_order(jsonb, jsonb) to anon, authenticated;
revoke all on function public.set_updated_at() from public;

-- ---------------------------------------------------------------------------
-- 7. Storage bucket + policies for product and category photos
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-images', 'product-images', true, 8388608, array['image/jpeg', 'image/png', 'image/webp', 'image/gif'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Public can view product images" on storage.objects;
create policy "Public can view product images"
  on storage.objects for select
  to anon, authenticated
  using (bucket_id = 'product-images');

drop policy if exists "Owner uploads product images" on storage.objects;
create policy "Owner uploads product images"
  on storage.objects for insert
  to authenticated
  with check (bucket_id = 'product-images' and public.is_admin());

drop policy if exists "Owner updates product images" on storage.objects;
create policy "Owner updates product images"
  on storage.objects for update
  to authenticated
  using (bucket_id = 'product-images' and public.is_admin())
  with check (bucket_id = 'product-images' and public.is_admin());

drop policy if exists "Owner deletes product images" on storage.objects;
create policy "Owner deletes product images"
  on storage.objects for delete
  to authenticated
  using (bucket_id = 'product-images' and public.is_admin());
