-- Phase 5 (SIMULATION) : notifications dans l'application et transferts programmés.
-- Aucun envoi réel (pas d'e-mail, pas de SMS). L'exécution des échéances est déclenchée par l'utilisateur.

create table public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  titre text not null check (char_length(titre) between 1 and 80),
  corps text not null check (char_length(corps) <= 300),
  lu boolean not null default false,
  cree_le timestamptz not null default now()
);
create index notifications_user on public.notifications (user_id, cree_le desc);

create table public.transferts_programmes (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  montant integer not null check (montant between 500 and 1000000),
  pays text not null,
  reseau text not null,
  beneficiaire text not null check (char_length(btrim(beneficiaire)) between 2 and 60),
  echeance date not null,
  statut text not null default 'programme' check (statut in ('programme','execute','annule','echec')),
  motif_echec text,
  cree_le timestamptz not null default now()
);
create index transferts_programmes_user on public.transferts_programmes (user_id, echeance);

create or replace function public.notifier(p_user uuid, p_titre text, p_corps text)
returns void language sql security definer set search_path = '' as $$
  insert into public.notifications (user_id, titre, corps) values (p_user, p_titre, left(p_corps, 300));
$$;

create or replace function public.tg_notif_transfert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.notifier(new.user_id, 'Transfert simulé enregistré',
    'NX-' || new.id || ' : ' || new.montant || ' XOF vers ' || new.beneficiaire || ' (simulation, aucun argent réel).');
  return new;
end $$;
create trigger notif_transfert after insert on public.transferts
  for each row execute function public.tg_notif_transfert();

create or replace function public.tg_notif_encaissement() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.statut is distinct from old.statut then
    perform public.notifier(new.user_id, 'Encaissement ' || new.reference,
      'Statut : ' || new.statut || ' (simulation).');
  end if;
  return new;
end $$;
create trigger notif_encaissement after update on public.encaissements
  for each row execute function public.tg_notif_encaissement();

create or replace function public.marquer_notifications_lues()
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if auth.uid() is null then raise exception 'non connecte'; end if;
  update public.notifications set lu = true where user_id = auth.uid() and not lu;
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.programmer_transfert(p_montant integer, p_pays text, p_reseau text, p_beneficiaire text, p_echeance date)
returns bigint language plpgsql security definer set search_path = '' as $$
declare moi uuid := auth.uid(); v_id bigint;
begin
  if moi is null then raise exception 'non connecte'; end if;
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  if not exists (select 1 from public.profils p where p.user_id = moi) then raise exception 'profil incomplet'; end if;
  if p_montant is null or p_montant not between 500 and 1000000 then raise exception 'montant invalide'; end if;
  if p_echeance is null or p_echeance < current_date + 1 or p_echeance > current_date + 90 then raise exception 'échéance invalide'; end if;
  if not exists (select 1 from public.pays c join public.reseaux r on r.pays_code = c.code
                 where c.nom = p_pays and r.operateur = p_reseau) then raise exception 'destination inconnue'; end if;
  if (select count(*) from public.transferts_programmes where user_id = moi and statut = 'programme') >= 10 then
    raise exception 'limite de 10 transferts programmés';
  end if;
  insert into public.transferts_programmes (user_id, montant, pays, reseau, beneficiaire, echeance)
    values (moi, p_montant, p_pays, p_reseau, btrim(p_beneficiaire), p_echeance) returning id into v_id;
  perform public.journaliser('programme.cree', v_id::text, '{}');
  return v_id;
end $$;

create or replace function public.annuler_programme(p_id bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  update public.transferts_programmes set statut = 'annule'
    where id = p_id and user_id = auth.uid() and statut = 'programme';
  if not found then raise exception 'programme introuvable'; end if;
end $$;

create or replace function public.executer_programmes_dus()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  moi uuid := auth.uid(); r record; ok integer := 0; ko integer := 0;
begin
  if moi is null then raise exception 'non connecte'; end if;
  if not public.mfa_ok() then raise exception 'code requis'; end if;
  for r in select * from public.transferts_programmes
           where user_id = moi and statut = 'programme' and echeance <= current_date
           order by echeance, id for update
  loop
    begin
      perform public.transferer(r.montant, r.pays, r.reseau, r.beneficiaire, gen_random_uuid());
      update public.transferts_programmes set statut = 'execute' where id = r.id;
      ok := ok + 1;
    exception when others then
      update public.transferts_programmes set statut = 'echec', motif_echec = left(sqlerrm, 120) where id = r.id;
      perform public.notifier(moi, 'Transfert programmé en échec', 'Programme ' || r.id || ' : ' || left(sqlerrm, 120));
      ko := ko + 1;
    end;
  end loop;
  return jsonb_build_object('mention', 'SIMULATION : aucun argent réel', 'executes', ok, 'echecs', ko);
end $$;

-- Droits : uniquement sur les nouveaux objets
revoke all on public.notifications, public.transferts_programmes from anon, authenticated;
grant select on public.notifications, public.transferts_programmes to authenticated;
revoke all on function public.notifier(uuid, text, text), public.tg_notif_transfert(), public.tg_notif_encaissement(),
  public.marquer_notifications_lues(), public.programmer_transfert(integer, text, text, text, date),
  public.annuler_programme(bigint), public.executer_programmes_dus() from public, anon, authenticated;
grant execute on function public.marquer_notifications_lues(), public.programmer_transfert(integer, text, text, text, date),
  public.annuler_programme(bigint), public.executer_programmes_dus() to authenticated;

alter table public.notifications enable row level security;
alter table public.transferts_programmes enable row level security;
create policy lire on public.notifications for select to authenticated using (user_id = (select auth.uid()));
create policy lire on public.transferts_programmes for select to authenticated using (user_id = (select auth.uid()));
create policy exiger_mfa on public.notifications as restrictive for all to authenticated
  using (public.mfa_ok()) with check (public.mfa_ok());
create policy exiger_mfa on public.transferts_programmes as restrictive for all to authenticated
  using (public.mfa_ok()) with check (public.mfa_ok());
