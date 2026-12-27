-- NEXAPAY : fondations (Mission 02). DÉMONSTRATION : aucune opération financière réelle.
-- À appliquer sur un projet Supabase de TEST (jamais sur un projet existant sans export préalable).
-- Cette migration ne crée aucune table d'argent : portefeuilles et transferts viennent à la Mission 03.

create extension if not exists pgcrypto;

-- ───────────── Types ─────────────
create type public.type_compte as enum ('particulier', 'commercant', 'entreprise', 'organisation');
create type public.role_interne as enum ('support', 'moderateur', 'administrateur');
create type public.type_consentement as enum ('confidentialite', 'conditions_demo');
create type public.statut_catalogue as enum ('catalogue_uniquement', 'simulation');
create type public.statut_integration as enum ('aucune', 'sandbox');
create type public.statut_corridor as enum ('non_operationnel');
-- Le seul statut de corridor autorisé aujourd'hui est « non_operationnel » : aucun corridor réel n'existe.

-- ───────────── Catalogue (informatif uniquement) ─────────────
create table public.devises (
  code text primary key check (code ~ '^[A-Z]{3}$'),
  nom text not null,
  decimales smallint not null check (decimales between 0 and 3),
  a_verifier boolean not null default true
);

create table public.langues (
  code text primary key check (code ~ '^[a-z]{2,3}$'),
  nom text not null,
  statut text not null default 'prevu' check (statut in ('active', 'prevu'))
);

create table public.pays (
  code text primary key check (code ~ '^[A-Z]{2}$'),
  nom text not null,
  region text not null check (region in ('nord', 'ouest', 'centre', 'est', 'sud')),
  devise_code text not null references public.devises (code),
  a_verifier boolean not null default true
);

create table public.reseaux (
  id bigint generated always as identity primary key,
  pays_code text not null references public.pays (code),
  operateur text not null check (char_length(operateur) between 2 and 60),
  devise_code text not null references public.devises (code),
  statut_catalogue public.statut_catalogue not null default 'catalogue_uniquement',
  statut_integration public.statut_integration not null default 'aucune',
  statut_corridor public.statut_corridor not null default 'non_operationnel',
  a_verifier boolean not null default true,
  unique (pays_code, operateur)
);
comment on table public.reseaux is
  'Données de catalogue ou de simulation. Jamais une connexion réelle ni une disponibilité réelle.';

-- ───────────── Paramètres configurables ─────────────
create table public.parametres (
  cle text primary key check (cle ~ '^[a-z_]{3,50}$'),
  valeur jsonb not null,
  statut text not null default 'hypothese_non_validee',
  description text not null,
  modifie_le timestamptz not null default now()
);
comment on table public.parametres is
  'Valeurs configurables. Elles sont des hypothèses non validées commercialement ni juridiquement.';

-- ───────────── Comptes, rôles, consentements ─────────────
create table public.profils (
  user_id uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  nom text not null check (char_length(btrim(nom)) between 2 and 80),
  telephone text not null check (telephone ~ '^\+?[0-9 ]{8,20}$'),
  pays_code text not null references public.pays (code),
  langue_code text not null default 'fr' references public.langues (code),
  devise_principale text not null references public.devises (code),
  type_compte public.type_compte not null default 'particulier',
  activite text not null check (char_length(btrim(activite)) between 2 and 80),
  entreprise text check (entreprise is null or char_length(entreprise) <= 80),
  preferences jsonb not null default '{}'::jsonb check (jsonb_typeof(preferences) = 'object' and pg_column_size(preferences) < 4096),
  age_confirme_le timestamptz not null,
  suppression_demandee_le timestamptz,
  cree_le timestamptz not null default now(),
  modifie_le timestamptz not null default now()
);

create table public.roles_internes (
  user_id uuid not null references auth.users (id) on delete cascade,
  role public.role_interne not null,
  accorde_le timestamptz not null default now(),
  primary key (user_id, role)
);

create table public.consentements (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  type public.type_consentement not null,
  version text not null check (char_length(version) between 1 and 20),
  accorde_le timestamptz not null default now(),
  unique (user_id, type, version)
);

-- ───────────── Journal d'audit (immuable, sans secret) ─────────────
create table public.audit_log (
  id bigint generated always as identity primary key,
  cree_le timestamptz not null default now(),
  acteur uuid,
  action text not null check (char_length(action) between 3 and 60),
  cible text,
  details jsonb not null default '{}'::jsonb
);

-- ───────────── Fonctions ─────────────
create or replace function public.a_role_interne(variadic roles public.role_interne[])
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.roles_internes r
    where r.user_id = (select auth.uid()) and r.role = any (roles)
  );
$$;

-- Retire toute clé qui ressemble à un secret avant d'écrire dans le journal.
create or replace function public.assainir_details(d jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce(
    (select jsonb_object_agg(k, v) from jsonb_each(d) as t(k, v)
     where k !~* '(pass|mdp|pin|token|jeton|secret|cle|key|code|otp|mfa)'),
    '{}'::jsonb);
$$;

create or replace function public.journaliser(p_action text, p_cible text, p_details jsonb default '{}')
returns void language sql security definer set search_path = '' as $$
  insert into public.audit_log (acteur, action, cible, details)
  values ((select auth.uid()), p_action, p_cible, public.assainir_details(p_details));
$$;

create or replace function public.tg_audit_immuable() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise exception 'journal d''audit immuable';
end $$;
create trigger audit_log_immuable before update or delete on public.audit_log
  for each row execute function public.tg_audit_immuable();

create or replace function public.tg_profils_controles() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  age_min int;
  champs text[];
begin
  if tg_op = 'INSERT' then
    if not exists (select 1 from public.consentements c
                   where c.user_id = new.user_id and c.type = 'confidentialite') then
      raise exception 'consentement de confidentialité requis';
    end if;
    select (valeur #>> '{}')::int into age_min from public.parametres where cle = 'age_minimum';
    if age_min is null then age_min := 16; end if;
    if new.age_confirme_le is null then
      raise exception 'confirmation de l''âge minimum requise (% ans)', age_min;
    end if;
    perform public.journaliser('profil.cree', new.user_id::text, '{}');
  else
    if new.user_id <> old.user_id then raise exception 'user_id immuable'; end if;
    new.modifie_le := now();
    select coalesce(array_agg(key), '{}') into champs
      from jsonb_each(to_jsonb(new)) n
      where to_jsonb(old) -> key is distinct from n.value and key <> 'modifie_le';
    perform public.journaliser('profil.modifie', new.user_id::text, jsonb_build_object('champs', champs));
  end if;
  return new;
end $$;
create trigger profils_controles before insert or update on public.profils
  for each row execute function public.tg_profils_controles();

create or replace function public.tg_roles_audit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    perform public.journaliser('role.retire', old.user_id::text, jsonb_build_object('role', old.role));
    return old;
  end if;
  perform public.journaliser('role.accorde', new.user_id::text, jsonb_build_object('role', new.role));
  return new;
end $$;
create trigger roles_audit after insert or delete on public.roles_internes
  for each row execute function public.tg_roles_audit();

create or replace function public.tg_parametres_audit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.modifie_le := now();
  perform public.journaliser('parametre.modifie', new.cle, jsonb_build_object('nouvelle_valeur', new.valeur));
  return new;
end $$;
create trigger parametres_audit before update on public.parametres
  for each row execute function public.tg_parametres_audit();

create or replace function public.demander_suppression() returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.profils set suppression_demandee_le = now() where user_id = (select auth.uid());
  if not found then raise exception 'profil introuvable'; end if;
  perform public.journaliser('profil.suppression_demandee', (select auth.uid())::text, '{}');
end $$;

-- ───────────── Droits ─────────────
revoke all on all tables in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
grant usage on schema public to anon, authenticated;

grant select on public.pays, public.devises, public.langues, public.reseaux to anon, authenticated;
grant insert, update, delete on public.pays, public.devises, public.langues, public.reseaux to authenticated;
grant select on public.parametres to authenticated;
grant update (valeur, statut) on public.parametres to authenticated;
grant select, insert on public.profils to authenticated;
grant update (nom, telephone, pays_code, langue_code, devise_principale, type_compte, activite, entreprise, preferences)
  on public.profils to authenticated;
grant select, insert, update, delete on public.roles_internes to authenticated;
grant select, insert on public.consentements to authenticated;
grant select on public.audit_log to authenticated;
grant execute on function public.demander_suppression() to authenticated;
grant execute on function public.a_role_interne(public.role_interne[]) to authenticated;

-- ───────────── RLS ─────────────
alter table public.devises enable row level security;
alter table public.langues enable row level security;
alter table public.pays enable row level security;
alter table public.reseaux enable row level security;
alter table public.parametres enable row level security;
alter table public.profils enable row level security;
alter table public.roles_internes enable row level security;
alter table public.consentements enable row level security;
alter table public.audit_log enable row level security;

-- Catalogue : lecture publique, écriture administrateur
create policy catalogue_lecture on public.devises for select using (true);
create policy catalogue_ecriture on public.devises for all to authenticated
  using (public.a_role_interne('administrateur')) with check (public.a_role_interne('administrateur'));
create policy catalogue_lecture on public.langues for select using (true);
create policy catalogue_ecriture on public.langues for all to authenticated
  using (public.a_role_interne('administrateur')) with check (public.a_role_interne('administrateur'));
create policy catalogue_lecture on public.pays for select using (true);
create policy catalogue_ecriture on public.pays for all to authenticated
  using (public.a_role_interne('administrateur')) with check (public.a_role_interne('administrateur'));
create policy catalogue_lecture on public.reseaux for select using (true);
create policy catalogue_ecriture on public.reseaux for all to authenticated
  using (public.a_role_interne('administrateur')) with check (public.a_role_interne('administrateur'));

create policy parametres_lecture on public.parametres for select to authenticated using (true);
create policy parametres_ecriture on public.parametres for update to authenticated
  using (public.a_role_interne('administrateur')) with check (public.a_role_interne('administrateur'));

-- Profils : chacun voit et modifie le sien ; support et administrateur peuvent lire
create policy profils_lecture on public.profils for select to authenticated
  using (user_id = (select auth.uid()) or public.a_role_interne('support', 'administrateur'));
create policy profils_creation on public.profils for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy profils_modification on public.profils for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- Rôles internes : chacun voit les siens ; seuls les administrateurs les gèrent
create policy roles_lecture on public.roles_internes for select to authenticated
  using (user_id = (select auth.uid()) or public.a_role_interne('administrateur'));
create policy roles_gestion on public.roles_internes for all to authenticated
  using (public.a_role_interne('administrateur')) with check (public.a_role_interne('administrateur'));

create policy consentements_lecture on public.consentements for select to authenticated
  using (user_id = (select auth.uid()) or public.a_role_interne('administrateur'));
create policy consentements_creation on public.consentements for insert to authenticated
  with check (user_id = (select auth.uid()));

-- Journal : lecture réservée aux administrateurs ; aucune écriture directe
create policy audit_lecture on public.audit_log for select to authenticated
  using (public.a_role_interne('administrateur'));
