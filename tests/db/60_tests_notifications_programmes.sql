-- Phase 5 : notifications et transferts programmés (simulation).
\set ON_ERROR_STOP on
\set QUIET on
create or replace function pg_temp.doit_echouer(sql text, motif text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then
    if sqlerrm ilike '%' || motif || '%' then return; end if;
    raise exception 'mauvaise raison (%): %', motif, sqlerrm;
  end;
  raise exception 'devait échouer (%): %', motif, sql;
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ declare id1 bigint; id2 bigint; r jsonb; n0 integer; begin
  perform public.deposer_devise_demo(900000, 'XOF');
  select count(*) into n0 from public.notifications;
  perform public.transferer(10000, 'Togo', 'Moov Money', 'Fictif', gen_random_uuid());
  assert (select count(*) from public.notifications) = n0 + 1, 'notification de transfert';
  assert public.marquer_notifications_lues() >= 1, 'marquage lu';
  assert not exists (select 1 from public.notifications where not lu), 'tout lu';

  id1 := public.programmer_transfert(10000, 'Togo', 'Moov Money', 'Fictif', current_date + 3);
  perform pg_temp.doit_echouer($q$select public.programmer_transfert(10000, 'Togo', 'Moov Money', 'Fictif', current_date)$q$, 'échéance invalide');
  perform pg_temp.doit_echouer($q$select public.programmer_transfert(10000, 'Togo', 'Moov Money', 'Fictif', current_date + 200)$q$, 'échéance invalide');
  perform pg_temp.doit_echouer($q$select public.programmer_transfert(100, 'Togo', 'Moov Money', 'Fictif', current_date + 3)$q$, 'montant invalide');
  perform pg_temp.doit_echouer($q$select public.programmer_transfert(10000, 'Togo', 'Inconnu', 'Fictif', current_date + 3)$q$, 'destination inconnue');
  r := public.executer_programmes_dus();
  assert (r ->> 'executes')::int = 0, 'rien de dû';
  perform public.annuler_programme(id1);
  perform pg_temp.doit_echouer(format('select public.annuler_programme(%s)', id1), 'introuvable');
  assert (select statut from public.transferts_programmes where id = id1) = 'annule';
end $$;

-- Échéance due : simulée en reculant la date (propriétaire), puis exécution par l'utilisateur
reset role;
insert into public.transferts_programmes (user_id, montant, pays, reseau, beneficiaire, echeance)
  values ('00000000-0000-0000-0000-0000000000e5', 10000, 'Togo', 'Moov Money', 'Du', current_date - 1),
         ('00000000-0000-0000-0000-0000000000e5', 900000000 / 1000, 'Togo', 'Moov Money', 'TropGros', current_date - 1);
update public.transferts_programmes set montant = 1000000 where beneficiaire = 'TropGros';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ declare r jsonb; avant integer; begin
  select count(*) into avant from public.transferts;
  r := public.executer_programmes_dus();
  assert (r ->> 'executes')::int + (r ->> 'echecs')::int = 2, 'deux échéances traitées';
  assert (select count(*) from public.transferts) >= avant + 1, 'un transfert créé';
  assert (select statut from public.transferts_programmes where beneficiaire = 'Du') = 'execute', 'exécuté';
  assert (select count(*) from public.transferts_programmes where statut = 'programme') = 0, 'plus rien en attente';
  assert (public.executer_programmes_dus() ->> 'executes')::int = 0, 'pas de double exécution';
end $$;

-- Isolation : Alice ne voit rien d'Utilisateur e5 et ne peut pas écrire en direct
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \g /dev/null
do $$ begin
  assert (select count(*) from public.notifications) = 0 or not exists (select 1 from public.notifications where user_id <> '00000000-0000-0000-0000-0000000000a1'), 'notifications isolées';
  assert not exists (select 1 from public.transferts_programmes where user_id <> '00000000-0000-0000-0000-0000000000a1'), 'programmes isolés';
  perform pg_temp.doit_echouer($q$insert into public.notifications (user_id, titre, corps) values ('00000000-0000-0000-0000-0000000000a1','x','y')$q$, 'permission');
  perform pg_temp.doit_echouer($q$update public.transferts_programmes set montant = 1$q$, 'permission');
  perform pg_temp.doit_echouer($q$select public.notifier('00000000-0000-0000-0000-0000000000a1','x','y')$q$, 'permission');
end $$;
reset role;
set role anon;
do $$ begin
  perform pg_temp.doit_echouer($q$select * from public.notifications$q$, 'permission');
  perform pg_temp.doit_echouer($q$select public.executer_programmes_dus()$q$, 'permission');
end $$;
reset role;
\echo 'TESTS NOTIFICATIONS ET PROGRAMMES : tous réussis'
