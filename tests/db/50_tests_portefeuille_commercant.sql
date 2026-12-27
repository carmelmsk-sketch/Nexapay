-- Phase 3 : portefeuille multi-devises (simulation) et espace commerçant.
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

-- Préparation (propriétaire) : l'ancien utilisateur devient commerçant, le profil d'Alice existe déjà (tests 10)
update public.profils set type_compte = 'commercant' where user_id = '00000000-0000-0000-0000-0000000000e5';
do $$ begin
  assert (select count(*) from public.profils where identifiant_nexapay ~ '^NX-[A-Z0-9]{8}$') = (select count(*) from public.profils), 'identifiants repris';
  assert (select count(distinct identifiant_nexapay) from public.profils) = (select count(*) from public.profils), 'identifiants uniques';
end $$;

-- 1. Portefeuille : entrée en devise étrangère
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ declare r jsonb; k uuid := gen_random_uuid(); avant bigint; begin
  select coalesce(sum(montant),0) into avant from public.mouvements;
  r := public.deposer_devise_demo(100, 'GHS', k);   -- 100 GHS x 52 = 5200 XOF ; frais 5 % = 260
  assert (r ->> 'equivalent_xof')::numeric = 5200 and (r ->> 'frais_xof')::numeric = 260 and (r ->> 'credite_xof')::numeric = 4940, 'conversion et frais';
  assert (select sum(montant) from public.mouvements) = avant + 4940, 'solde crédité du net';
  assert exists (select 1 from public.mouvements where cle = k and devise_origine = 'GHS' and montant_origine = 100 and taux = 52 and version_taux = 1 and frais = 260), 'origine conservée';
  assert (public.deposer_devise_demo(100, 'GHS', k) ->> 'deja_execute')::boolean, 'idempotence';
  assert (select sum(montant) from public.mouvements) = avant + 4940, 'pas de double crédit';
  r := public.deposer_devise_demo(2000, 'XOF');
  assert (r ->> 'frais_xof')::numeric = 0, 'pas de frais en XOF';
  perform pg_temp.doit_echouer($q$select public.deposer_devise_demo(0, 'GHS')$q$, 'montant invalide');
  perform pg_temp.doit_echouer($q$select public.deposer_devise_demo(10.123, 'GHS')$q$, 'montant invalide');
  perform pg_temp.doit_echouer($q$select public.deposer_devise_demo(10, 'ABC')$q$, 'devise inconnue');
  perform pg_temp.doit_echouer($q$select public.deposer_devise_demo(1, 'GHS')$q$, 'limites');
  perform pg_temp.doit_echouer($q$select public.deposer_devise_demo(100000, 'GHS')$q$, 'limites');
  r := public.solde_affiche();
  assert (r ->> 'devise_principale') = 'XOF' and (r ->> 'solde')::numeric = (r ->> 'solde_xof')::numeric, 'solde affiché en devise principale';
end $$;

-- 2. Isolation du portefeuille
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \g /dev/null
do $$ begin
  assert (select count(*) from public.mouvements) = 0, 'mouvements d''autrui invisibles';
  assert (public.solde_affiche() ->> 'solde_xof')::bigint = 0;
end $$;

-- 3. Espace commerçant : produits, encaissements, remboursement
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ declare e1 bigint; e2 bigint; r jsonb; begin
  insert into public.produits (nom, prix) values ('Pagne fictif', 5000);
  perform pg_temp.doit_echouer($q$insert into public.produits (nom, prix) values ('Trop bon marché', 50)$q$, 'check');
  insert into public.encaissements (client, montant) values ('Client Fictif', 5000) returning id into e1;
  insert into public.encaissements (client, montant) values ('Autre Client', 2500) returning id into e2;
  perform pg_temp.doit_echouer(format('update public.encaissements set statut = ''rembourse'', motif_remboursement = ''erreur de saisie'' where id = %s', e1), 'transition interdite');
  update public.encaissements set statut = 'paye' where id = e1;
  perform pg_temp.doit_echouer(format('update public.encaissements set montant = 1 where id = %s', e1), 'non modifiable');
  perform pg_temp.doit_echouer(format('select public.rembourser_encaissement(%s, ''x'')', e1), 'check');
  assert public.rembourser_encaissement(e1, 'Article retourné') = 'rembourse';
  perform pg_temp.doit_echouer(format('update public.encaissements set statut = ''paye'' where id = %s', e1), 'transition interdite');
  update public.encaissements set statut = 'annule' where id = e2;
  r := public.stats_commercant();
  assert (r ->> 'total')::int = 2 and (r ->> 'rembourses')::int = 1 and (r ->> 'annules')::int = 1 and (r ->> 'volume_rembourse')::int = 5000, 'statistiques';
  assert (public.recu_encaissement(e1) ->> 'mention') like 'REÇU DE SIMULATION%' and (public.recu_encaissement(e1) ->> 'statut') = 'rembourse';
end $$;

reset role;
update public.profils set type_compte = 'particulier' where user_id = '00000000-0000-0000-0000-0000000000a1';
set role authenticated;
-- 4. Un compte « particulier » ne peut pas créer d'encaissement ni de produit ; isolation entre commerçants
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \g /dev/null
do $$ begin
  perform pg_temp.doit_echouer($q$insert into public.encaissements (client, montant) values ('Pirate', 1000)$q$, 'commerçant requis');
  perform pg_temp.doit_echouer($q$insert into public.produits (nom, prix) values ('Interdit', 1000)$q$, 'row-level security');
  assert (select count(*) from public.encaissements) = 0 and (select count(*) from public.produits) = 0, 'données du commerçant invisibles';
  assert (public.stats_commercant() ->> 'total')::int = 0;
  assert public.recu_encaissement((select min(id) from (select id from public.encaissements union all select 1) x)) is null, 'pas de reçu d''autrui';
end $$;

-- 5. Anonyme : aucun accès
reset role;
set role anon;
do $$ begin
  perform pg_temp.doit_echouer($q$select public.solde_affiche()$q$, 'permission');
  perform pg_temp.doit_echouer($q$select * from public.produits$q$, 'permission');
end $$;
reset role;
do $$ begin
  assert exists (select 1 from public.audit_log where action = 'encaissement.statut'), 'transitions journalisées';
  assert not exists (select 1 from public.audit_log where details::text ~* '(pass|token|secret)');
end $$;
\echo 'TESTS PORTEFEUILLE ET COMMERÇANT : tous réussis'
