-- Phase 7 (SIMULATION) : cagnottes de groupe et sous-comptes (enveloppes d'épargne). Crédits de démonstration.
create table public.cagnottes (
  id bigint generated always as identity primary key,
  createur uuid not null default auth.uid() references auth.users (id) on delete cascade,
  code text not null unique default ('CG-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 6))),
  titre text not null check (char_length(btrim(titre)) between 3 and 80),
  objectif integer check (objectif is null or objectif between 1000 and 5000000),
  statut text not null default 'ouverte' check (statut in ('ouverte','versee','annulee')),
  cree_le timestamptz not null default now()
);
create table public.cagnottes_contributions (
  id bigint generated always as identity primary key,
  cagnotte_id bigint not null references public.cagnottes (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  montant integer not null check (montant between 100 and 500000),
  cle uuid not null,
  cree_le timestamptz not null default now(),
  unique (user_id, cle)
);
create index cagnottes_contrib_cag on public.cagnottes_contributions (cagnotte_id);
create table public.sous_comptes (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  nom text not null check (char_length(btrim(nom)) between 2 and 40),
  objectif integer check (objectif is null or objectif between 1000 and 5000000),
  cree_le timestamptz not null default now()
);
create table public.sous_comptes_mouvements (
  id bigint generated always as identity primary key,
  sous_compte_id bigint not null references public.sous_comptes (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  montant integer not null check (montant <> 0),
  cree_le timestamptz not null default now()
);
create index sc_mouv_sc on public.sous_comptes_mouvements (sous_compte_id);

create or replace function public.creer_cagnotte(p_titre text, p_objectif integer default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare moi uuid := auth.uid(); v public.cagnottes;
begin
  if moi is null then raise exception 'non connecte'; end if;
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  if not exists (select 1 from public.profils where user_id = moi) then raise exception 'profil incomplet'; end if;
  if (select count(*) from public.cagnottes where createur = moi and statut = 'ouverte') >= 5 then raise exception 'limite de 5 cagnottes ouvertes'; end if;
  insert into public.cagnottes (createur, titre, objectif) values (moi, btrim(p_titre), p_objectif) returning * into v;
  return jsonb_build_object('mention', 'SIMULATION : aucun argent réel', 'id', v.id, 'code', v.code);
end $$;

create or replace function public.voir_cagnotte(p_code text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('mention', 'SIMULATION : aucun argent réel', 'code', c.code, 'titre', c.titre,
    'objectif', c.objectif, 'statut', c.statut,
    'total', coalesce((select sum(k.montant) from public.cagnottes_contributions k where k.cagnotte_id = c.id), 0))
  from public.cagnottes c where c.code = upper(btrim(p_code)) and auth.uid() is not null;
$$;

create or replace function public.contribuer_cagnotte(p_code text, p_montant integer, p_cle uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare moi uuid := auth.uid(); c public.cagnottes; v_solde bigint;
begin
  if moi is null then raise exception 'non connecte'; end if;
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  if p_cle is null or p_montant is null or p_montant not between 100 and 500000 then raise exception 'montant invalide'; end if;
  if not exists (select 1 from public.profils where user_id = moi) then raise exception 'profil incomplet'; end if;
  select * into c from public.cagnottes where code = upper(btrim(p_code)) for update;
  if c.id is null then raise exception 'cagnotte introuvable'; end if;
  if exists (select 1 from public.cagnottes_contributions where user_id = moi and cle = p_cle) then
    return jsonb_build_object('deja_execute', true);
  end if;
  if c.statut <> 'ouverte' then raise exception 'cagnotte fermée'; end if;
  perform pg_advisory_xact_lock(hashtextextended(moi::text, 0));
  select coalesce(sum(m.montant), 0) into v_solde from public.mouvements m where m.user_id = moi;
  if v_solde < p_montant then raise exception 'solde insuffisant'; end if;
  insert into public.cagnottes_contributions (cagnotte_id, user_id, montant, cle) values (c.id, moi, p_montant, p_cle);
  insert into public.mouvements (user_id, montant, type, libelle) values (moi, -p_montant, 'transfert', 'Contribution cagnotte ' || c.code);
  perform public.notifier(c.createur, 'Contribution reçue (simulation)', p_montant || ' XOF dans ' || c.code || '.');
  return jsonb_build_object('mention', 'SIMULATION : aucun argent réel', 'code', c.code, 'montant', p_montant);
end $$;

create or replace function public.verser_cagnotte(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare moi uuid := auth.uid(); c public.cagnottes; v_total bigint;
begin
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  select * into c from public.cagnottes where id = p_id and createur = moi for update;
  if c.id is null then raise exception 'cagnotte introuvable'; end if;
  if c.statut <> 'ouverte' then raise exception 'cagnotte fermée'; end if;
  select coalesce(sum(montant), 0) into v_total from public.cagnottes_contributions where cagnotte_id = c.id;
  if v_total <= 0 then raise exception 'cagnotte vide'; end if;
  insert into public.mouvements (user_id, montant, type, libelle) values (moi, v_total, 'transfert', 'Versement cagnotte ' || c.code);
  update public.cagnottes set statut = 'versee' where id = c.id;
  perform public.journaliser('cagnotte.versee', c.id::text, jsonb_build_object('total', v_total));
  return jsonb_build_object('mention', 'SIMULATION : aucun argent réel', 'verse', v_total);
end $$;

create or replace function public.annuler_cagnotte(p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare moi uuid := auth.uid(); c public.cagnottes; r record; n integer := 0;
begin
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  select * into c from public.cagnottes where id = p_id and createur = moi for update;
  if c.id is null then raise exception 'cagnotte introuvable'; end if;
  if c.statut <> 'ouverte' then raise exception 'cagnotte fermée'; end if;
  for r in select user_id, sum(montant)::integer as m from public.cagnottes_contributions where cagnotte_id = c.id group by user_id loop
    insert into public.mouvements (user_id, montant, type, libelle) values (r.user_id, r.m, 'remboursement', 'Remboursement cagnotte ' || c.code);
    perform public.notifier(r.user_id, 'Cagnotte annulée (simulation)', c.code || ' : ' || r.m || ' XOF remboursés.');
    n := n + 1;
  end loop;
  update public.cagnottes set statut = 'annulee' where id = c.id;
  return jsonb_build_object('mention', 'SIMULATION : aucun argent réel', 'remboursements', n);
end $$;

create or replace function public.creer_sous_compte(p_nom text, p_objectif integer default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare moi uuid := auth.uid(); v_id bigint;
begin
  if moi is null then raise exception 'non connecte'; end if;
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  if not exists (select 1 from public.profils where user_id = moi) then raise exception 'profil incomplet'; end if;
  if (select count(*) from public.sous_comptes where user_id = moi) >= 10 then raise exception 'limite de 10 sous-comptes'; end if;
  insert into public.sous_comptes (user_id, nom, objectif) values (moi, btrim(p_nom), p_objectif) returning id into v_id;
  return v_id;
end $$;

create or replace function public.deplacer_sous_compte(p_id bigint, p_montant integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare moi uuid := auth.uid(); s public.sous_comptes; v_solde bigint; v_sc bigint;
begin
  if moi is null then raise exception 'non connecte'; end if;
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  if p_montant is null or p_montant = 0 or abs(p_montant) > 1000000 then raise exception 'montant invalide'; end if;
  select * into s from public.sous_comptes where id = p_id and user_id = moi for update;
  if s.id is null then raise exception 'sous-compte introuvable'; end if;
  perform pg_advisory_xact_lock(hashtextextended(moi::text, 0));
  select coalesce(sum(m.montant), 0) into v_sc from public.sous_comptes_mouvements m where m.sous_compte_id = s.id;
  select coalesce(sum(m.montant), 0) into v_solde from public.mouvements m where m.user_id = moi;
  if p_montant > 0 and v_solde < p_montant then raise exception 'solde insuffisant'; end if;
  if p_montant < 0 and v_sc < -p_montant then raise exception 'solde du sous-compte insuffisant'; end if;
  insert into public.sous_comptes_mouvements (sous_compte_id, user_id, montant) values (s.id, moi, p_montant);
  insert into public.mouvements (user_id, montant, type, libelle)
    values (moi, -p_montant, 'transfert', case when p_montant > 0 then 'Vers sous-compte ' else 'Depuis sous-compte ' end || s.nom);
  return jsonb_build_object('mention', 'SIMULATION : aucun argent réel', 'solde_sous_compte', v_sc + p_montant);
end $$;

create or replace function public.soldes_sous_comptes()
returns table (id bigint, nom text, objectif integer, solde bigint) language sql stable security definer set search_path = '' as $$
  select s.id, s.nom, s.objectif, coalesce((select sum(m.montant) from public.sous_comptes_mouvements m where m.sous_compte_id = s.id), 0)::bigint
  from public.sous_comptes s where s.user_id = (select auth.uid()) order by s.id;
$$;

revoke all on public.cagnottes, public.cagnottes_contributions, public.sous_comptes, public.sous_comptes_mouvements from anon, authenticated;
grant select on public.cagnottes, public.cagnottes_contributions, public.sous_comptes, public.sous_comptes_mouvements to authenticated;
revoke all on function public.creer_cagnotte(text, integer), public.voir_cagnotte(text), public.contribuer_cagnotte(text, integer, uuid),
  public.verser_cagnotte(bigint), public.annuler_cagnotte(bigint), public.creer_sous_compte(text, integer),
  public.deplacer_sous_compte(bigint, integer), public.soldes_sous_comptes() from public, anon, authenticated;
grant execute on function public.creer_cagnotte(text, integer), public.voir_cagnotte(text), public.contribuer_cagnotte(text, integer, uuid),
  public.verser_cagnotte(bigint), public.annuler_cagnotte(bigint), public.creer_sous_compte(text, integer),
  public.deplacer_sous_compte(bigint, integer), public.soldes_sous_comptes() to authenticated;

alter table public.cagnottes enable row level security;
alter table public.cagnottes_contributions enable row level security;
alter table public.sous_comptes enable row level security;
alter table public.sous_comptes_mouvements enable row level security;
create policy lire on public.cagnottes for select to authenticated using (createur = (select auth.uid()));
create policy lire on public.cagnottes_contributions for select to authenticated using (user_id = (select auth.uid()));
create policy lire on public.sous_comptes for select to authenticated using (user_id = (select auth.uid()));
create policy lire on public.sous_comptes_mouvements for select to authenticated using (user_id = (select auth.uid()));
create policy exiger_mfa on public.cagnottes as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
create policy exiger_mfa on public.cagnottes_contributions as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
create policy exiger_mfa on public.sous_comptes as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
create policy exiger_mfa on public.sous_comptes_mouvements as restrictive for all to authenticated using (public.mfa_ok()) with check (public.mfa_ok());
