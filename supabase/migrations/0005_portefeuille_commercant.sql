-- NEXAPAY Mission 03, phase 3 : portefeuille multi-devises (simulation) et espace commerçant.
-- DÉMONSTRATION : soldes, taux, frais, reçus et remboursements sont FICTIFS. Aucun argent réel.
-- Applicable au schéma existant après 0004. Une transaction : en cas d'erreur, rien n'est appliqué.
--
-- Choix de modélisation : le registre `mouvements` reste exprimé en XOF (unité de référence interne).
-- Une entrée en devise étrangère est convertie au taux de démonstration en vigueur ; l'origine
-- (montant, devise, taux, frais) est conservée. Le solde est affiché dans la devise principale du profil
-- au taux de démonstration. Limite connue : pas encore de soldes distincts par devise.

-- ───────────── Registre : métadonnées d'explication ─────────────
alter table public.mouvements
  add column type text not null default 'demo'
    check (type in ('demo','depot','retrait','transfert','encaissement','remboursement','conversion')),
  add column devise_origine text references public.devises (code),
  add column montant_origine numeric(18, 3),
  add column taux numeric(18, 8),
  add column version_taux int,
  add column frais integer not null default 0 check (frais >= 0),
  add column libelle text check (libelle is null or char_length(libelle) <= 120),
  add column cle uuid;
create unique index mouvements_cle_unique on public.mouvements (user_id, cle) where cle is not null;

-- ───────────── Entrée en devise étrangère (simulation) ─────────────
create or replace function public.deposer_devise_demo(p_montant numeric, p_devise text, p_cle uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  moi uuid := auth.uid();
  v_dec smallint;
  v_t public.taux_demo;
  v_xof numeric;
  v_frais integer := 0;
  v_taux_frais numeric := 0;
  v_net integer;
  v_solde bigint;
begin
  if moi is null then raise exception 'non connecte'; end if;
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  if not exists (select 1 from public.profils p where p.user_id = moi) then raise exception 'profil incomplet'; end if;
  if p_montant is null or p_montant <= 0 then raise exception 'montant invalide'; end if;
  select decimales into v_dec from public.devises where code = p_devise;
  if v_dec is null then raise exception 'devise inconnue'; end if;
  select * into v_t from public.taux_demo where devise_code = p_devise and actif;
  if v_t.devise_code is null then raise exception 'taux de démonstration manquant'; end if;
  if scale(p_montant) > v_dec then raise exception 'montant invalide'; end if;

  perform pg_advisory_xact_lock(hashtextextended(moi::text, 1));
  if p_cle is not null and exists (select 1 from public.mouvements m where m.user_id = moi and m.cle = p_cle) then
    return jsonb_build_object('deja_execute', true);
  end if;

  v_xof := round(p_montant * v_t.valeur_xof);
  if p_devise <> 'XOF' then
    select coalesce((valeur #>> '{}')::numeric, 0.05) into v_taux_frais from public.parametres where cle = 'taux_frais_base';
    v_taux_frais := coalesce(v_taux_frais, 0.05);
    v_frais := round(v_xof * v_taux_frais)::integer;
  end if;
  v_net := (v_xof - v_frais)::integer;
  if v_xof < 500 or v_xof > 1000000 then raise exception 'montant hors limites de démonstration'; end if;
  select coalesce(sum(m.montant), 0) into v_solde from public.mouvements m where m.user_id = moi;
  if v_solde + v_net > 5000000 then raise exception 'plafond de solde de démonstration'; end if;

  insert into public.mouvements (user_id, montant, type, devise_origine, montant_origine, taux, version_taux, frais, libelle, cle)
  values (moi, v_net, 'depot', p_devise, p_montant, v_t.valeur_xof, v_t.version, v_frais,
          'Entrée simulée en ' || p_devise, p_cle);
  perform public.journaliser('portefeuille.depot_demo', moi::text, jsonb_build_object('devise', p_devise));
  return jsonb_build_object('mention', 'SIMULATION : taux et frais fictifs, aucun argent réel',
    'montant_origine', p_montant, 'devise_origine', p_devise, 'taux_xof', v_t.valeur_xof, 'version_taux', v_t.version,
    'equivalent_xof', v_xof, 'taux_frais', v_taux_frais, 'frais_xof', v_frais, 'credite_xof', v_net);
end $$;

-- ───────────── Solde affiché dans la devise principale ─────────────
create or replace function public.solde_affiche()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  moi uuid := auth.uid();
  v_dev text;
  v_dec smallint;
  v_t public.taux_demo;
  v_xof bigint;
begin
  if moi is null then raise exception 'non connecte'; end if;
  select p.devise_principale into v_dev from public.profils p where p.user_id = moi;
  if v_dev is null then raise exception 'profil incomplet'; end if;
  select decimales into v_dec from public.devises where code = v_dev;
  select * into v_t from public.taux_demo where devise_code = v_dev and actif;
  select coalesce(sum(m.montant), 0) into v_xof from public.mouvements m where m.user_id = moi;
  return jsonb_build_object('mention', 'SIMULATION : solde fictif, taux de démonstration',
    'solde_xof', v_xof, 'devise_principale', v_dev, 'version_taux', v_t.version,
    'solde', round(v_xof / v_t.valeur_xof, v_dec));
end $$;

-- ───────────── Espace commerçant ─────────────
alter table public.profils
  add column identifiant_nexapay text unique
    default ('NX-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 8)))
    check (identifiant_nexapay ~ '^NX-[A-Z0-9]{8}$');
update public.profils set identifiant_nexapay = 'NX-' || upper(substr(md5(random()::text || user_id::text), 1, 8))
  where identifiant_nexapay is null;
alter table public.profils alter column identifiant_nexapay set not null;
comment on column public.profils.identifiant_nexapay is 'Identifiant fictif de démonstration (QR et lien de paiement simulés).';

create table public.produits (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  nom text not null check (char_length(btrim(nom)) between 2 and 60),
  prix integer not null check (prix between 100 and 1000000),
  actif boolean not null default true,
  cree_le timestamptz not null default now()
);
create index produits_user on public.produits (user_id);

alter table public.encaissements
  add column reference text not null default ('ENC-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 10))),
  add column produit_id bigint references public.produits (id) on delete set null,
  add column motif_remboursement text check (motif_remboursement is null or char_length(motif_remboursement) between 5 and 200),
  add column maj_le timestamptz not null default now();
create unique index encaissements_reference on public.encaissements (reference);

do $$ declare c text; begin
  for c in select conname from pg_constraint
           where conrelid = 'public.encaissements'::regclass and contype = 'c' and pg_get_constraintdef(oid) ilike '%statut%'
  loop execute format('alter table public.encaissements drop constraint %I', c); end loop;
end $$;
alter table public.encaissements
  add constraint encaissements_statut_check check (statut in ('en_attente', 'paye', 'annule', 'rembourse'));

create or replace function public.tg_encaissements_controles() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if not exists (select 1 from public.profils p where p.user_id = new.user_id and p.type_compte <> 'particulier') then
      raise exception 'compte commerçant requis';
    end if;
    return new;
  end if;
  if new.user_id <> old.user_id or new.montant <> old.montant or new.client <> old.client or new.reference <> old.reference then
    raise exception 'encaissement non modifiable';
  end if;
  if new.statut <> old.statut then
    if (old.statut, new.statut) not in (('en_attente','paye'), ('en_attente','annule'), ('paye','rembourse')) then
      raise exception 'transition interdite : % vers %', old.statut, new.statut;
    end if;
    if new.statut = 'rembourse' and new.motif_remboursement is null then raise exception 'motif de remboursement requis'; end if;
    new.maj_le := now();
    perform public.journaliser('encaissement.statut', new.reference, jsonb_build_object('de', old.statut, 'vers', new.statut));
  end if;
  return new;
end $$;
create trigger encaissements_controles before insert or update on public.encaissements
  for each row execute function public.tg_encaissements_controles();

create or replace function public.rembourser_encaissement(p_id bigint, p_motif text)
returns text language plpgsql security definer set search_path = '' as $$
begin
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  update public.encaissements set statut = 'rembourse', motif_remboursement = p_motif
    where id = p_id and user_id = (select auth.uid());
  if not found then raise exception 'encaissement introuvable'; end if;
  return 'rembourse';
end $$;

create or replace function public.stats_commercant()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'mention', 'SIMULATION : statistiques sur données fictives',
    'identifiant', (select identifiant_nexapay from public.profils where user_id = (select auth.uid())),
    'total', count(*),
    'en_attente', count(*) filter (where statut = 'en_attente'),
    'payes', count(*) filter (where statut = 'paye'),
    'rembourses', count(*) filter (where statut = 'rembourse'),
    'annules', count(*) filter (where statut = 'annule'),
    'volume_paye', coalesce(sum(montant) filter (where statut = 'paye'), 0),
    'volume_rembourse', coalesce(sum(montant) filter (where statut = 'rembourse'), 0))
  from public.encaissements where user_id = (select auth.uid());
$$;

create or replace function public.recu_encaissement(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'mention', 'REÇU DE SIMULATION : aucun paiement réel',
    'reference', e.reference, 'commercant', p.identifiant_nexapay, 'client', e.client,
    'montant', e.montant, 'devise', 'XOF', 'statut', e.statut, 'motif_remboursement', e.motif_remboursement,
    'cree_le', e.cree_le, 'maj_le', e.maj_le)
  from public.encaissements e join public.profils p on p.user_id = e.user_id
  where e.id = p_id and e.user_id = (select auth.uid());
$$;

-- ───────────── Droits (objets nouveaux uniquement) ─────────────
revoke all on public.produits from anon, authenticated;
revoke all on function public.deposer_devise_demo(numeric, text, uuid), public.solde_affiche(),
  public.tg_encaissements_controles(), public.rembourser_encaissement(bigint, text),
  public.stats_commercant(), public.recu_encaissement(bigint) from public, anon, authenticated;
grant select, insert, update, delete on public.produits to authenticated;
grant execute on function public.deposer_devise_demo(numeric, text, uuid), public.solde_affiche(),
  public.rembourser_encaissement(bigint, text), public.stats_commercant(), public.recu_encaissement(bigint) to authenticated;

alter table public.produits enable row level security;
create policy gerer on public.produits for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid())
    and exists (select 1 from public.profils p where p.user_id = (select auth.uid()) and p.type_compte <> 'particulier'));
create policy exiger_mfa on public.produits as restrictive for all to authenticated
  using (public.mfa_ok()) with check (public.mfa_ok());
