-- Phase 6 (SIMULATION) : envoi entre comptes Nexapay par identifiant NX-XXXXXXXX.
-- Crédits de démonstration uniquement : aucun argent réel, aucun opérateur.
create table public.transferts_internes (
  id bigint generated always as identity primary key,
  expediteur uuid not null references auth.users (id) on delete cascade,
  destinataire uuid not null references auth.users (id) on delete cascade,
  montant integer not null check (montant between 100 and 500000),
  note text check (note is null or char_length(note) <= 80),
  cle uuid not null,
  cree_le timestamptz not null default now(),
  check (expediteur <> destinataire),
  unique (expediteur, cle)
);
create index transferts_internes_exp on public.transferts_internes (expediteur, cree_le desc);
create index transferts_internes_dest on public.transferts_internes (destinataire, cree_le desc);

create or replace function public.envoyer_par_identifiant(p_identifiant text, p_montant integer, p_cle uuid, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  moi uuid := auth.uid();
  v_dest uuid;
  v_id_dest text := upper(btrim(p_identifiant));
  v_mon_id text;
  v_solde bigint;
  v_solde_dest bigint;
  v_jour bigint;
  v_nb integer;
  v_t bigint;
begin
  if moi is null then raise exception 'non connecte'; end if;
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  if p_cle is null then raise exception 'montant invalide'; end if;
  if p_montant is null or p_montant not between 100 and 500000 then raise exception 'montant invalide'; end if;
  select identifiant_nexapay into v_mon_id from public.profils where user_id = moi;
  if v_mon_id is null then raise exception 'profil incomplet'; end if;

  if exists (select 1 from public.transferts_internes t where t.expediteur = moi and t.cle = p_cle) then
    return jsonb_build_object('deja_execute', true);
  end if;

  select user_id into v_dest from public.profils where identifiant_nexapay = v_id_dest;
  if v_dest is null then raise exception 'identifiant introuvable'; end if;
  if v_dest = moi then raise exception 'envoi à soi-même impossible'; end if;

  -- verrous dans un ordre stable (évite les blocages croisés)
  perform pg_advisory_xact_lock(hashtextextended(least(moi::text, v_dest::text), 0));
  perform pg_advisory_xact_lock(hashtextextended(greatest(moi::text, v_dest::text), 0));

  if exists (select 1 from public.transferts_internes t where t.expediteur = moi and t.cle = p_cle) then
    return jsonb_build_object('deja_execute', true);
  end if;
  select count(*), coalesce(sum(montant), 0) into v_nb, v_jour
    from public.transferts_internes where expediteur = moi and cree_le > now() - interval '24 hours';
  if v_nb >= 20 or v_jour + p_montant > 2000000 then raise exception 'plafond journalier'; end if;
  select coalesce(sum(m.montant), 0) into v_solde from public.mouvements m where m.user_id = moi;
  if v_solde < p_montant then raise exception 'solde insuffisant'; end if;
  select coalesce(sum(m.montant), 0) into v_solde_dest from public.mouvements m where m.user_id = v_dest;
  if v_solde_dest + p_montant > 5000000 then raise exception 'envoi impossible vers ce compte'; end if;

  insert into public.transferts_internes (expediteur, destinataire, montant, note, cle)
    values (moi, v_dest, p_montant, nullif(left(btrim(coalesce(p_note, '')), 80), ''), p_cle) returning id into v_t;
  insert into public.mouvements (user_id, montant, type, libelle)
    values (moi, -p_montant, 'transfert', 'Envoi interne vers ' || v_id_dest);
  insert into public.mouvements (user_id, montant, type, libelle)
    values (v_dest, p_montant, 'transfert', 'Reçu de ' || v_mon_id);
  perform public.notifier(moi, 'Envoi interne simulé', p_montant || ' XOF vers ' || v_id_dest || ' (simulation, aucun argent réel).');
  perform public.notifier(v_dest, 'Crédit simulé reçu', p_montant || ' XOF de ' || v_mon_id || ' (simulation, aucun argent réel).');
  perform public.journaliser('transfert_interne', v_t::text, jsonb_build_object('montant', p_montant));
  return jsonb_build_object('mention', 'SIMULATION : aucun argent réel', 'reference', 'TI-' || v_t,
    'destinataire', v_id_dest, 'montant', p_montant);
end $$;

revoke all on public.transferts_internes from anon, authenticated;
grant select on public.transferts_internes to authenticated;
revoke all on function public.envoyer_par_identifiant(text, integer, uuid, text) from public, anon, authenticated;
grant execute on function public.envoyer_par_identifiant(text, integer, uuid, text) to authenticated;
alter table public.transferts_internes enable row level security;
create policy lire on public.transferts_internes for select to authenticated
  using (expediteur = (select auth.uid()) or destinataire = (select auth.uid()));
create policy exiger_mfa on public.transferts_internes as restrictive for all to authenticated
  using (public.mfa_ok()) with check (public.mfa_ok());
