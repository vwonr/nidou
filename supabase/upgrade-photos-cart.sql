-- Run this once in Supabase Dashboard -> SQL Editor -> New query
-- if you already ran schema.sql before.
-- It adds the multiple-photos column to products.
alter table public.products
  add column if not exists images text[] not null default '{}';
