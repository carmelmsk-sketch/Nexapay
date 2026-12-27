-- NEXAPAY Mission 03, phase 1 : moteur de simulation (frais, conversion, recommandation, états des transferts).
-- DÉMONSTRATION : tous les taux, frais, délais et fiabilités sont FICTIFS. Aucun cours réel, aucun opérateur réel.
-- Applicable au schéma existant (après 0002). Une transaction : en cas d'erreur, rien n'est appliqué.

-- ───────────── Taux de démonstration versionnés (valeur d'une unité de devise exprimée en XOF) ─────────────
create table public.taux_demo (
  devise_code text not null references public.devises (code),
  version int not null check (version >= 1),
  valeur_xof numeric(18, 6) not null check (valeur_xof > 0),
  actif boolean not null default true,
  cree_le timestamptz not null default now(),
  primary key (devise_code, version)
);
comment on table public.taux_demo is 'TAUX FICTIFS de démonstration. Ne jamais présenter comme des cours réels.';
create unique index taux_demo_un_actif on public.taux_demo (devise_code) where actif;

insert into public.taux_demo (devise_code, valeur_xof, version) values
  ('AOA', 0.65, 1),
  ('BIF', 0.2, 1),
  ('BWP', 42, 1),
  ('CDF', 0.2, 1),
  ('CVE', 6, 1),
  ('DJF', 3.3, 1),
  ('DZD', 4.5, 1),
  ('EGP', 12, 1),
  ('ERN', 38, 1),
  ('ETB', 5, 1),
  ('GHS', 52, 1),
  ('GMD', 8.5, 1),
  ('GNF', 0.07, 1),
  ('KES', 4.4, 1),
  ('KMF', 1.3, 1),
  ('LRD', 3, 1),
  ('LSL', 31, 1),
  ('LYD', 120, 1),
  ('MAD', 60, 1),
  ('MGA', 0.13, 1),
  ('MRU', 15, 1),
  ('MUR', 12.5, 1),
  ('MWK', 0.33, 1),
  ('MZN', 9.5, 1),
  ('NAD', 31, 1),
  ('NGN', 0.37, 1),
  ('RWF', 0.4, 1),
  ('SCR', 41, 1),
  ('SDG', 1, 1),
  ('SLE', 25, 1),
  ('SOS', 1, 1),
  ('SSP', 0.1, 1),
  ('STN', 24, 1),
  ('SZL', 31, 1),
  ('TND', 190, 1),
  ('TZS', 0.22, 1),
  ('UGX', 0.15, 1),
  ('XAF', 1, 1),
  ('XOF', 1, 1),
  ('ZAR', 31, 1),
  ('ZMW', 22, 1),
  ('ZWG', 22, 1)
on conflict do nothing;

-- ───────────── Frais configurables par scénario (réseau > pays > global) ─────────────
create table public.frais_regles (
  id bigint generated always as identity primary key,
  pays_code text references public.pays (code),
  reseau_id bigint references public.reseaux (id),
  taux numeric(6, 4) not null check (taux >= 0 and taux <= 0.2),
  description text not null,
  check (reseau_id is null or pays_code is not null),
  unique nulls not distinct (pays_code, reseau_id)
);
comment on table public.frais_regles is
  'Frais de démonstration. Ordre de priorité : réseau, puis pays, puis paramètre global taux_frais_base (5 %). Hypothèses non validées commercialement ni juridiquement.';

-- ───────────── Données de simulation par réseau (fictives, explicables) ─────────────
create table public.reseaux_simulation (
  reseau_id bigint primary key references public.reseaux (id),
  disponible boolean not null default true,
  delai_minutes int not null check (delai_minutes between 0 and 10080),
  fiabilite smallint not null check (fiabilite between 0 and 100)
);
comment on table public.reseaux_simulation is 'DONNÉES FICTIVES de simulation : ne reflètent aucune disponibilité réelle.';

insert into public.reseaux_simulation (reseau_id, disponible, delai_minutes, fiabilite)
select r.id, true,
       5 + (r.id * 7) % 55,
       (80 + (r.id * 11) % 19)::smallint
from public.reseaux r
on conflict do nothing;

-- ───────────── Calcul de conversion et de frais (reproductible, sans effet de bord) ─────────────
create or replace function public.simuler_conversion(
  p_montant numeric, p_devise_source text, p_pays_dest text, p_reseau_id bigint default null)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_dest_devise text;
  v_dec_dest smallint;
  v_dec_src smallint;
  v_taux_frais numeric;
  v_frais numeric;
  v_net numeric;
  v_src public.taux_demo;
  v_dst public.taux_demo;
  v_taux numeric;
  v_recu numeric;
begin
  if p_montant is null or p_montant <= 0 then raise exception 'montant invalide'; end if;
  select devise_code into v_dest_devise from public.pays where code = p_pays_dest;
  if v_dest_devise is null then raise exception 'pays de destination inconnu'; end if;
  select decimales into v_dec_dest from public.devises where code = v_dest_devise;
  select decimales into v_dec_src from public.devises where code = p_devise_source;
  if v_dec_src is null then raise exception 'devise source inconnue'; end if;
  select * into v_src from public.taux_demo where devise_code = p_devise_source and actif;
  select * into v_dst from public.taux_demo where devise_code = v_dest_devise and actif;
  if v_src.devise_code is null or v_dst.devise_code is null then raise exception 'taux de démonstration manquant'; end if;

  select coalesce(
    (select taux from public.frais_regles where reseau_id = p_reseau_id and pays_code = p_pays_dest),
    (select taux from public.frais_regles where pays_code = p_pays_dest and reseau_id is null),
    (select (valeur #>> '{}')::numeric from public.parametres where cle = 'taux_frais_base'),
    0.05) into v_taux_frais;

  v_frais := round(p_montant * v_taux_frais, v_dec_src);
  v_net := p_montant - v_frais;
  v_taux := v_src.valeur_xof / v_dst.valeur_xof;
  v_recu := round(v_net * v_taux, v_dec_dest);
  return jsonb_build_object(
    'mention', 'SIMULATION : taux et frais fictifs, aucun argent réel',
    'montant_source', p_montant, 'devise_source', p_devise_source,
    'taux_frais', v_taux_frais, 'frais', v_frais, 'net_envoye', v_net,
    'taux', round(v_taux, 8), 'version_taux_source', v_src.version, 'version_taux_cible', v_dst.version,
    'devise_cible', v_dest_devise, 'montant_recu', v_recu);
end $$;

-- ───────────── Recommandation de réseau (explicable) ─────────────
create or replace function public.recommander_reseaux(p_montant numeric, p_devise_source text, p_pays_dest text)
returns table (reseau_id bigint, operateur text, montant_recu numeric, frais numeric,
               delai_minutes int, fiabilite smallint, score numeric, rang int, explication text)
language plpgsql stable set search_path = '' as $$
#variable_conflict use_column
begin
  return query
  with calc as (
    select r.id, r.operateur, s.delai_minutes, s.fiabilite,
           public.simuler_conversion(p_montant, p_devise_source, p_pays_dest, r.id) as c
    from public.reseaux r join public.reseaux_simulation s on s.reseau_id = r.id
    where r.pays_code = p_pays_dest and s.disponible
  ), notes as (
    select id, operateur, delai_minutes, fiabilite,
           (c ->> 'montant_recu')::numeric as recu, (c ->> 'frais')::numeric as frais_src
    from calc
  ), scores as (
    select n.*, 
      -- score fictif explicable : 50 % montant net relatif, 30 % fiabilité, 20 % rapidité
      round(50 * n.recu / nullif(max(n.recu) over (), 0)
          + 30 * n.fiabilite / 100.0
          + 20 * (1 - least(n.delai_minutes, 240) / 240.0), 2) as sc
    from notes n
  )
  select s.id, s.operateur, s.recu, s.frais_src, s.delai_minutes, s.fiabilite, s.sc,
         (rank() over (order by s.sc desc, s.id))::int,
         format('Simulation : reçu %s, frais %s, délai indicatif %s min, fiabilité de test %s %%. Score = 50 %% net reçu + 30 %% fiabilité + 20 %% rapidité (données fictives).',
                s.recu, s.frais_src, s.delai_minutes, s.fiabilite)
  from scores s order by s.sc desc, s.id;
end $$;

-- ───────────── États des transferts (machine à états + historique) ─────────────
alter table public.transferts
  add column etat text not null default 'confirme_simulation'
    check (etat in ('cree','en_attente','confirme_simulation','retarde_simulation','echoue_simulation','annule')),
  add column maj_le timestamptz not null default now();
comment on column public.transferts.etat is 'États de SIMULATION. Les lignes antérieures à la Mission 03 sont reprises en « confirme_simulation ».';

create table public.transferts_evenements (
  id bigint generated always as identity primary key,
  transfert_id bigint not null references public.transferts (id) on delete cascade,
  etat text not null,
  note text check (note is null or char_length(note) <= 200),
  cree_le timestamptz not null default now()
);

insert into public.transferts_evenements (transfert_id, etat, note)
  select id, etat, 'Reprise des transferts antérieurs' from public.transferts;

create or replace function public.tg_transferts_creation() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.transferts_evenements (transfert_id, etat, note) values (new.id, new.etat, 'Création (simulation)');
  return new;
end $$;
create trigger transferts_creation after insert on public.transferts
  for each row execute function public.tg_transferts_creation();

create or replace function public.changer_etat_transfert(p_id bigint, p_etat text, p_note text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_actuel text;
  v_proprio uuid;
  v_ok boolean;
begin
  select etat, user_id into v_actuel, v_proprio from public.transferts where id = p_id for update;
  if v_actuel is null then raise exception 'transfert introuvable'; end if;
  if v_proprio is distinct from (select auth.uid()) and not public.a_role_interne('administrateur') then
    raise exception 'transfert introuvable';
  end if;
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  v_ok := (v_actuel, p_etat) in (
    ('cree','en_attente'), ('cree','annule'),
    ('en_attente','confirme_simulation'), ('en_attente','retarde_simulation'),
    ('en_attente','echoue_simulation'), ('en_attente','annule'),
    ('retarde_simulation','confirme_simulation'), ('retarde_simulation','echoue_simulation'),
    ('retarde_simulation','annule'));
  if not v_ok then raise exception 'transition interdite : % vers %', v_actuel, p_etat; end if;
  update public.transferts set etat = p_etat, maj_le = now() where id = p_id;
  insert into public.transferts_evenements (transfert_id, etat, note) values (p_id, p_etat, p_note);
  perform public.journaliser('transfert.etat', p_id::text, jsonb_build_object('de', v_actuel, 'vers', p_etat));
  return p_etat;
end $$;

-- ───────────── Droits (objets nouveaux uniquement) ─────────────
revoke all on public.taux_demo, public.frais_regles, public.reseaux_simulation, public.transferts_evenements from anon, authenticated;
revoke all on function public.simuler_conversion(numeric, text, text, bigint),
  public.recommander_reseaux(numeric, text, text), public.tg_transferts_creation(),
  public.changer_etat_transfert(bigint, text, text) from public, anon, authenticated;
grant select on public.taux_demo, public.frais_regles, public.reseaux_simulation to authenticated;
grant select on public.transferts_evenements to authenticated;
grant execute on function public.simuler_conversion(numeric, text, text, bigint),
  public.recommander_reseaux(numeric, text, text), public.changer_etat_transfert(bigint, text, text) to authenticated;

alter table public.taux_demo enable row level security;
alter table public.frais_regles enable row level security;
alter table public.reseaux_simulation enable row level security;
alter table public.transferts_evenements enable row level security;

create policy lecture on public.taux_demo for select to authenticated using (true);
create policy lecture on public.frais_regles for select to authenticated using (true);
create policy lecture on public.reseaux_simulation for select to authenticated using (true);
create policy lecture on public.transferts_evenements for select to authenticated
  using (exists (select 1 from public.transferts t where t.id = transfert_id
                 and (t.user_id = (select auth.uid()) or public.a_role_interne('administrateur'))));

-- Scénarios de frais fictifs (exemples ; le taux global reste 5 %)
insert into public.frais_regles (pays_code, reseau_id, taux, description)
values ('KE', null, 0.06, 'Démonstration : frais du pays Kenya (fictif)')
on conflict do nothing;
insert into public.frais_regles (pays_code, reseau_id, taux, description)
select 'CI', r.id, 0.04, 'Démonstration : frais du réseau Wave en Côte d’Ivoire (fictif)'
from public.reseaux r where r.pays_code = 'CI' and r.operateur = 'Wave'
on conflict do nothing;
