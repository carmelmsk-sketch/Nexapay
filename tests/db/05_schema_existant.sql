-- Reproduction (simplifiée) du schéma DÉJÀ présent sur le projet Supabase « nexapay » avant la Mission 02,
-- relevée en lecture seule le 27/12/2026. Sert à tester la migration 0002 sur des données conservées.
create table auth.mfa_factors (user_id uuid, status text);
create or replace function auth.jwt() returns jsonb language sql stable as
  $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
grant usage on schema auth to anon, authenticated;
grant execute on function auth.jwt() to anon, authenticated;
grant select on auth.mfa_factors to authenticated;

create or replace function public.mfa_ok() returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(auth.jwt()->>'aal','') = 'aal2'
    or not exists (select 1 from auth.mfa_factors f where f.user_id = auth.uid() and f.status = 'verified')
$$;
grant execute on function public.mfa_ok() to authenticated;

create table public.admins (user_id uuid primary key references auth.users (id));
alter table public.admins enable row level security;

create table public.profils (
  user_id uuid primary key default auth.uid() references auth.users (id),
  nom text not null check (char_length(nom) between 2 and 80),
  telephone text not null check (telephone ~ '^\+?[0-9 ]{8,20}$'),
  pays text not null check (char_length(pays) between 2 and 40),
  activite text not null check (char_length(activite) between 2 and 80),
  entreprise text check (char_length(entreprise) <= 80),
  type_compte text not null check (type_compte in ('particulier','commercant','entreprise','organisation'))
);
alter table public.profils enable row level security;
create policy gerer on public.profils for all to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy exiger_mfa on public.profils as restrictive for all to authenticated
  using (public.mfa_ok()) with check (public.mfa_ok());
grant select, insert, update on public.profils to authenticated;

create table public.transferts (
  id bigint generated always as identity primary key,
  user_id uuid default auth.uid() references auth.users (id),
  montant integer not null check (montant between 500 and 1000000),
  pays text not null, reseau text not null, beneficiaire text not null,
  cree_le timestamptz not null default now(), frais integer not null default 0, cle uuid
);
alter table public.transferts enable row level security;
create policy lire on public.transferts for select to authenticated using ((select auth.uid()) = user_id);
grant select on public.transferts to authenticated;

-- Données existantes à conserver (fictives)
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000e5', 'ancien@example.test'),
  ('00000000-0000-0000-0000-0000000000f6', 'ancien-admin@example.test');
insert into public.profils (user_id, nom, telephone, pays, activite, type_compte)
  values ('00000000-0000-0000-0000-0000000000e5', 'Ancien Utilisateur', '+22900000009', 'Bénin', 'Testeur', 'particulier');
insert into public.admins (user_id) values ('00000000-0000-0000-0000-0000000000f6');
insert into public.transferts (user_id, montant, pays, reseau, beneficiaire)
  values ('00000000-0000-0000-0000-0000000000e5', 10000, 'Togo', 'Moov Money', 'Fictif');
