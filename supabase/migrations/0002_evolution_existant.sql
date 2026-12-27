-- NEXAPAY : évolution du schéma EXISTANT vers les fondations de la Mission 02.
-- Conserve les données actuelles (profils, transferts, etc.). Aucune table existante n'est supprimée.
-- Transaction unique : en cas d'erreur, rien n'est appliqué.
-- Ne contient volontairement AUCUN « revoke all on all tables/functions » : les droits des objets
-- existants (transferts, mouvements, fonctions transferer, mouvement_demo, tableau_admin...) restent intacts.

create extension if not exists pgcrypto;

-- ───────────── Types ─────────────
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
  ) or (
    -- Héritage : la table historique « admins » vaut rôle administrateur (à fusionner plus tard dans roles_internes)
    'administrateur'::public.role_interne = any (roles)
    and exists (select 1 from public.admins a where a.user_id = (select auth.uid()))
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


-- ───────────── Données de catalogue (nécessaires à la reprise des profils ; idempotent) ─────────────
-- NEXAPAY : données de catalogue FICTIVES / INFORMATIVES (Mission 02).
-- Les 54 pays, devises et régions sont à vérifier (colonne a_verifier = true). Aucune disponibilité réelle d'opérateur n'est affirmée.
-- Les réseaux ci-dessous sont repris du prototype de démonstration : statut « catalogue_uniquement », aucune intégration, aucun corridor.

insert into public.devises (code, nom, decimales) values
  ('AOA', 'Kwanza angolais', 2),
  ('BIF', 'Franc burundais', 0),
  ('BWP', 'Pula botswanais', 2),
  ('CDF', 'Franc congolais', 2),
  ('CVE', 'Escudo cap-verdien', 2),
  ('DJF', 'Franc djiboutien', 0),
  ('DZD', 'Dinar algérien', 2),
  ('EGP', 'Livre égyptienne', 2),
  ('ERN', 'Nakfa érythréen', 2),
  ('ETB', 'Birr éthiopien', 2),
  ('GHS', 'Cedi ghanéen', 2),
  ('GMD', 'Dalasi gambien', 2),
  ('GNF', 'Franc guinéen', 0),
  ('KES', 'Shilling kényan', 2),
  ('KMF', 'Franc comorien', 0),
  ('LRD', 'Dollar libérien', 2),
  ('LSL', 'Loti lesothan', 2),
  ('LYD', 'Dinar libyen', 3),
  ('MAD', 'Dirham marocain', 2),
  ('MGA', 'Ariary malgache', 2),
  ('MRU', 'Ouguiya mauritanien', 2),
  ('MUR', 'Roupie mauricienne', 2),
  ('MWK', 'Kwacha malawien', 2),
  ('MZN', 'Metical mozambicain', 2),
  ('NAD', 'Dollar namibien', 2),
  ('NGN', 'Naira nigérian', 2),
  ('RWF', 'Franc rwandais', 0),
  ('SCR', 'Roupie seychelloise', 2),
  ('SDG', 'Livre soudanaise', 2),
  ('SLE', 'Leone sierra-léonais', 2),
  ('SOS', 'Shilling somalien', 2),
  ('SSP', 'Livre sud-soudanaise', 2),
  ('STN', 'Dobra santoméen', 2),
  ('SZL', 'Lilangeni swazi', 2),
  ('TND', 'Dinar tunisien', 3),
  ('TZS', 'Shilling tanzanien', 2),
  ('UGX', 'Shilling ougandais', 0),
  ('XAF', 'Franc CFA (BEAC)', 0),
  ('XOF', 'Franc CFA (BCEAO)', 0),
  ('ZAR', 'Rand sud-africain', 2),
  ('ZMW', 'Kwacha zambien', 2),
  ('ZWG', 'Zimbabwe Gold', 2)
on conflict (code) do nothing;

insert into public.pays (code, nom, region, devise_code) values
  ('DZ', 'Algérie', 'nord', 'DZD'),
  ('EG', 'Égypte', 'nord', 'EGP'),
  ('LY', 'Libye', 'nord', 'LYD'),
  ('MA', 'Maroc', 'nord', 'MAD'),
  ('MR', 'Mauritanie', 'nord', 'MRU'),
  ('TN', 'Tunisie', 'nord', 'TND'),
  ('BJ', 'Bénin', 'ouest', 'XOF'),
  ('BF', 'Burkina Faso', 'ouest', 'XOF'),
  ('CV', 'Cap-Vert', 'ouest', 'CVE'),
  ('CI', 'Côte d’Ivoire', 'ouest', 'XOF'),
  ('GM', 'Gambie', 'ouest', 'GMD'),
  ('GH', 'Ghana', 'ouest', 'GHS'),
  ('GN', 'Guinée', 'ouest', 'GNF'),
  ('GW', 'Guinée-Bissau', 'ouest', 'XOF'),
  ('LR', 'Libéria', 'ouest', 'LRD'),
  ('ML', 'Mali', 'ouest', 'XOF'),
  ('NE', 'Niger', 'ouest', 'XOF'),
  ('NG', 'Nigéria', 'ouest', 'NGN'),
  ('SN', 'Sénégal', 'ouest', 'XOF'),
  ('SL', 'Sierra Leone', 'ouest', 'SLE'),
  ('TG', 'Togo', 'ouest', 'XOF'),
  ('BI', 'Burundi', 'centre', 'BIF'),
  ('CM', 'Cameroun', 'centre', 'XAF'),
  ('CF', 'République centrafricaine', 'centre', 'XAF'),
  ('TD', 'Tchad', 'centre', 'XAF'),
  ('CG', 'Congo', 'centre', 'XAF'),
  ('CD', 'République démocratique du Congo', 'centre', 'CDF'),
  ('GQ', 'Guinée équatoriale', 'centre', 'XAF'),
  ('GA', 'Gabon', 'centre', 'XAF'),
  ('ST', 'Sao Tomé-et-Principe', 'centre', 'STN'),
  ('KM', 'Comores', 'est', 'KMF'),
  ('DJ', 'Djibouti', 'est', 'DJF'),
  ('ER', 'Érythrée', 'est', 'ERN'),
  ('ET', 'Éthiopie', 'est', 'ETB'),
  ('KE', 'Kenya', 'est', 'KES'),
  ('MG', 'Madagascar', 'est', 'MGA'),
  ('MU', 'Maurice', 'est', 'MUR'),
  ('RW', 'Rwanda', 'est', 'RWF'),
  ('SC', 'Seychelles', 'est', 'SCR'),
  ('SO', 'Somalie', 'est', 'SOS'),
  ('SS', 'Soudan du Sud', 'est', 'SSP'),
  ('SD', 'Soudan', 'est', 'SDG'),
  ('TZ', 'Tanzanie', 'est', 'TZS'),
  ('UG', 'Ouganda', 'est', 'UGX'),
  ('AO', 'Angola', 'sud', 'AOA'),
  ('BW', 'Botswana', 'sud', 'BWP'),
  ('SZ', 'Eswatini', 'sud', 'SZL'),
  ('LS', 'Lesotho', 'sud', 'LSL'),
  ('MW', 'Malawi', 'sud', 'MWK'),
  ('MZ', 'Mozambique', 'sud', 'MZN'),
  ('NA', 'Namibie', 'sud', 'NAD'),
  ('ZA', 'Afrique du Sud', 'sud', 'ZAR'),
  ('ZM', 'Zambie', 'sud', 'ZMW'),
  ('ZW', 'Zimbabwe', 'sud', 'ZWG')
on conflict (code) do nothing;

insert into public.langues (code, nom, statut) values
  ('fr', 'Français', 'active'),
  ('en', 'English', 'prevu'),
  ('pt', 'Português', 'prevu'),
  ('ar', 'العربية', 'prevu'),
  ('sw', 'Kiswahili', 'prevu'),
  ('ha', 'Hausa', 'prevu'),
  ('am', 'አማርኛ', 'prevu')
on conflict (code) do nothing;

insert into public.reseaux (pays_code, operateur, devise_code) values
  ('BJ', 'MTN MoMo', 'XOF'),
  ('BJ', 'Moov Money', 'XOF'),
  ('BJ', 'Celtiis Cash', 'XOF'),
  ('CI', 'Orange Money', 'XOF'),
  ('CI', 'MTN MoMo', 'XOF'),
  ('CI', 'Moov Money', 'XOF'),
  ('CI', 'Wave', 'XOF'),
  ('SN', 'Wave', 'XOF'),
  ('SN', 'Orange Money', 'XOF'),
  ('SN', 'Mixx by Yas', 'XOF'),
  ('TG', 'Mixx by Yas', 'XOF'),
  ('TG', 'Moov Money', 'XOF'),
  ('BF', 'Orange Money', 'XOF'),
  ('BF', 'Moov Money', 'XOF'),
  ('ML', 'Orange Money', 'XOF'),
  ('ML', 'Moov Money', 'XOF'),
  ('ML', 'Wave', 'XOF'),
  ('CM', 'MTN MoMo', 'XAF'),
  ('CM', 'Orange Money', 'XAF'),
  ('KE', 'M-Pesa', 'KES'),
  ('KE', 'Airtel Money', 'KES'),
  ('GH', 'MTN MoMo', 'GHS'),
  ('GH', 'Telecel Cash', 'GHS')
on conflict (pays_code, operateur) do nothing;

insert into public.parametres (cle, valeur, description) values
  ('taux_frais_base', '0.05', 'Taux de frais de base conceptuel (5 %). Hypothèse non validée commercialement ni juridiquement ; variable selon pays/réseau dans le modèle futur.'),
  ('age_minimum', '16', 'Âge minimum pour créer un compte. Hypothèse alignée sur MIDOCA, à confirmer par le fondateur et un conseil juridique.')
on conflict (cle) do nothing;

-- ───────────── Évolution de la table profils (données conservées) ─────────────
alter table public.profils
  add column if not exists pays_code text references public.pays (code),
  add column if not exists langue_code text not null default 'fr' references public.langues (code),
  add column if not exists devise_principale text references public.devises (code),
  add column if not exists preferences jsonb not null default '{}'::jsonb,
  add column if not exists age_confirme_le timestamptz,
  add column if not exists suppression_demandee_le timestamptz,
  add column if not exists cree_le timestamptz not null default now(),
  add column if not exists modifie_le timestamptz not null default now();

-- Reprise : l'ancien champ texte « pays » (nom) devient un code du catalogue
update public.profils p set pays_code = c.code, devise_principale = c.devise_code
  from public.pays c where c.nom = p.pays and p.pays_code is null;

do $$ begin
  if exists (select 1 from public.profils where pays_code is null or devise_principale is null) then
    raise exception 'reprise impossible : un pays de profil n''existe pas dans le catalogue';
  end if;
end $$;

alter table public.profils
  alter column pays_code set not null,
  alter column devise_principale set not null,
  alter column type_compte set default 'particulier',
  alter column pays drop not null;  -- ancien champ conservé (obsolète), plus alimenté par le site
comment on column public.profils.pays is 'OBSOLÈTE : remplacé par pays_code. Conservé pour reprise de données.';
comment on column public.profils.age_confirme_le is
  'Null pour les profils créés avant la Mission 02 (âge et consentement à reconfirmer).';
alter table public.profils add constraint profils_preferences_valides
  check (jsonb_typeof(preferences) = 'object' and pg_column_size(preferences) < 4096);

-- ───────────── Droits (objets nouveaux uniquement) ─────────────
revoke all on public.devises, public.langues, public.pays, public.reseaux, public.parametres,
  public.roles_internes, public.consentements, public.audit_log from anon, authenticated;
revoke all on function public.a_role_interne(public.role_interne[]), public.assainir_details(jsonb),
  public.journaliser(text, text, jsonb), public.tg_audit_immuable(), public.tg_profils_controles(),
  public.tg_roles_audit(), public.tg_parametres_audit(), public.demander_suppression()
  from public, anon, authenticated;

grant select on public.pays, public.devises, public.langues, public.reseaux to anon, authenticated;
grant insert, update, delete on public.pays, public.devises, public.langues, public.reseaux to authenticated;
grant select on public.parametres to authenticated;
grant update (valeur, statut) on public.parametres to authenticated;
grant select, insert, delete on public.roles_internes to authenticated;
grant select, insert on public.consentements to authenticated;
grant select on public.audit_log to authenticated;
grant execute on function public.demander_suppression() to authenticated;
grant execute on function public.a_role_interne(public.role_interne[]) to authenticated;

-- profils : colonnes modifiables limitées (user_id et age_confirme_le non modifiables par l'utilisateur)
revoke update on public.profils from authenticated;
grant update (nom, telephone, pays_code, langue_code, devise_principale, type_compte, activite, entreprise, preferences)
  on public.profils to authenticated;

-- ───────────── RLS ─────────────
alter table public.devises enable row level security;
alter table public.langues enable row level security;
alter table public.pays enable row level security;
alter table public.reseaux enable row level security;
alter table public.parametres enable row level security;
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

-- Profils : la politique existante « gerer » (accès à son propre profil) et la politique « exiger_mfa » sont conservées.
create policy profils_lecture_interne on public.profils for select to authenticated
  using (public.a_role_interne('support', 'administrateur'));

-- Cohérence avec l'existant : les nouvelles tables sensibles exigent aussi le MFA si le compte en a un
create policy exiger_mfa on public.consentements as restrictive for all to authenticated
  using (public.mfa_ok()) with check (public.mfa_ok());
create policy exiger_mfa on public.roles_internes as restrictive for all to authenticated
  using (public.mfa_ok()) with check (public.mfa_ok());
create policy exiger_mfa on public.parametres as restrictive for all to authenticated
  using (public.mfa_ok()) with check (public.mfa_ok());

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
