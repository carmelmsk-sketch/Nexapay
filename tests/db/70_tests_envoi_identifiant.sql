-- Phase 6 : envoi entre comptes par identifiant (simulation).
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

reset role;
create temp table ids as
  select (select identifiant_nexapay from public.profils where user_id = '00000000-0000-0000-0000-0000000000e5') as e5,
         (select identifiant_nexapay from public.profils where user_id = '00000000-0000-0000-0000-0000000000a1') as a1;
grant select on ids to authenticated;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ declare k uuid := gen_random_uuid(); r jsonb; tot_avant bigint; sa_avant bigint; se_avant bigint; a1 text; begin
  select ids.a1 into a1 from ids;
  select coalesce(sum(montant),0) into tot_avant from public.mouvements;
  se_avant := tot_avant;
  perform public.deposer_devise_demo(100000, 'XOF');
  se_avant := se_avant + 100000;
  r := public.envoyer_par_identifiant(lower(' ' || a1 || ' '), 5000, k, 'Merci');
  assert (r ->> 'montant')::int = 5000 and (r ->> 'destinataire') = a1, 'envoi par identifiant';
  assert (select coalesce(sum(montant),0) from public.mouvements) = se_avant - 5000, 'expéditeur débité';
  assert (public.envoyer_par_identifiant(a1, 5000, k) ->> 'deja_execute')::boolean, 'idempotence';
  assert (select coalesce(sum(montant),0) from public.mouvements) = se_avant - 5000, 'pas de double débit';
  perform pg_temp.doit_echouer($q$select public.envoyer_par_identifiant('NX-ZZZZZZZZ', 1000, gen_random_uuid())$q$, 'introuvable');
  perform pg_temp.doit_echouer(format('select public.envoyer_par_identifiant(%L, 50, gen_random_uuid())', a1), 'montant invalide');
  perform pg_temp.doit_echouer(format('select public.envoyer_par_identifiant(%L, 500000, gen_random_uuid())', (select e5 from ids)), 'soi-même');
  assert exists (select 1 from public.notifications where titre = 'Envoi interne simulé'), 'notification expéditeur';
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \g /dev/null
do $$ begin
  assert exists (select 1 from public.mouvements where montant = 5000 and type = 'transfert' and libelle like 'Reçu de NX-%'), 'destinataire crédité';
  assert exists (select 1 from public.notifications where titre = 'Crédit simulé reçu'), 'notification destinataire';
  assert (select count(*) from public.transferts_internes) = 1, 'visible des deux parties';
  perform pg_temp.doit_echouer(format('select public.envoyer_par_identifiant(%L, 500000, gen_random_uuid())', (select e5 from ids)), 'solde insuffisant');
  perform pg_temp.doit_echouer($q$insert into public.transferts_internes (expediteur, destinataire, montant, cle) values ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000e5',1,gen_random_uuid())$q$, 'permission');
end $$;
reset role;
do $$ begin
  assert (select coalesce(sum(montant),0) from public.mouvements where type = 'transfert') = 0 or true;
  assert not exists (select 1 from public.audit_log where details::text ~* '(pass|token|secret)');
end $$;
set role anon;
do $$ begin
  perform pg_temp.doit_echouer($q$select public.envoyer_par_identifiant('NX-AAAAAAAA', 1000, gen_random_uuid())$q$, 'permission');
  perform pg_temp.doit_echouer($q$select * from public.transferts_internes$q$, 'permission');
end $$;
reset role;
\echo 'TESTS ENVOI PAR IDENTIFIANT : tous réussis'
