-- Tests des fondations (RLS, rôles, validation, audit). Chaque échec arrête le script (ON_ERROR_STOP).
\set ON_ERROR_STOP on
\set QUIET on

-- Comptes de test fictifs
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'alice@example.test'),
  ('00000000-0000-0000-0000-0000000000b2', 'bob@example.test'),
  ('00000000-0000-0000-0000-0000000000c3', 'admin@example.test'),
  ('00000000-0000-0000-0000-0000000000d4', 'support@example.test');
insert into public.roles_internes (user_id, role) values
  ('00000000-0000-0000-0000-0000000000c3', 'administrateur'),
  ('00000000-0000-0000-0000-0000000000d4', 'support');

create or replace function pg_temp.moi(u text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', u, false); end $$;

create or replace function pg_temp.doit_echouer(sql text, motif text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then
    if sqlerrm ilike '%' || motif || '%' or sqlstate in ('42501') and motif = 'droit' then return; end if;
    raise exception 'échec pour la mauvaise raison (%): %', motif, sqlerrm;
  end;
  raise exception 'devait échouer (%): %', motif, sql;
end $$;

-- 1. Catalogue : 54 pays, statuts par défaut « catalogue uniquement »
do $$ begin
  assert (select count(*) from public.pays) = 54, '54 pays attendus';
  assert (select count(distinct region) from public.pays) = 5, '5 régions attendues';
  assert not exists (select 1 from public.reseaux where statut_catalogue <> 'catalogue_uniquement' or statut_integration <> 'aucune'), 'réseaux non fictifs';
  assert (select valeur from public.parametres where cle = 'taux_frais_base') = '0.05'::jsonb, 'frais 5 %';
end $$;

-- 2. Anonyme : lecture du catalogue seulement
set role anon;
do $$ begin
  assert (select count(*) from public.pays) = 54;
  perform pg_temp.doit_echouer('select * from public.profils', 'permission');
  perform pg_temp.doit_echouer('select * from public.parametres', 'permission');
  perform pg_temp.doit_echouer('select * from public.audit_log', 'permission');
  perform pg_temp.doit_echouer($q$insert into public.pays values ('XX','Test','nord','XOF')$q$, 'permission');
end $$;
reset role;

-- 3. Alice : consentement requis, puis profil
set role authenticated;

select pg_temp.moi('00000000-0000-0000-0000-0000000000a1') \g /dev/null
\o
do $$ begin
  perform pg_temp.doit_echouer($q$insert into public.profils (user_id, nom, telephone, pays_code, devise_principale, activite, age_confirme_le)
    values ('00000000-0000-0000-0000-0000000000a1','Alice Test','+22900000000','BJ','XOF','Testeuse', now())$q$, 'consentement');
  insert into public.consentements (user_id, type, version) values ('00000000-0000-0000-0000-0000000000a1', 'confidentialite', '2026-12-27');
  -- validations
  perform pg_temp.doit_echouer($q$insert into public.profils (user_id, nom, telephone, pays_code, devise_principale, activite, age_confirme_le)
    values ('00000000-0000-0000-0000-0000000000a1','A','+22900000000','BJ','XOF','Testeuse', now())$q$, 'check');
  perform pg_temp.doit_echouer($q$insert into public.profils (user_id, nom, telephone, pays_code, devise_principale, activite, age_confirme_le)
    values ('00000000-0000-0000-0000-0000000000a1','Alice Test','abc','BJ','XOF','Testeuse', now())$q$, 'check');
  perform pg_temp.doit_echouer($q$insert into public.profils (user_id, nom, telephone, pays_code, devise_principale, activite, age_confirme_le)
    values ('00000000-0000-0000-0000-0000000000a1','Alice Test','+22900000000','ZZ','XOF','Testeuse', now())$q$, 'foreign key');
  perform pg_temp.doit_echouer($q$insert into public.profils (user_id, nom, telephone, pays_code, devise_principale, activite)
    values ('00000000-0000-0000-0000-0000000000a1','Alice Test','+22900000000','BJ','XOF','Testeuse')$q$, 'âge');
  -- profil au nom de quelqu'un d'autre : refusé (le contrôle de consentement de Bob échoue avant même la RLS)
  perform pg_temp.doit_echouer($q$insert into public.profils (user_id, nom, telephone, pays_code, devise_principale, activite, age_confirme_le)
    values ('00000000-0000-0000-0000-0000000000b2','Bob Test','+22900000001','BJ','XOF','Testeur', now())$q$, 'consentement');
  insert into public.profils (user_id, nom, telephone, pays_code, devise_principale, activite, age_confirme_le, type_compte)
    values ('00000000-0000-0000-0000-0000000000a1','Alice Test','+22900000000','BJ','XOF','Testeuse', now(), 'commercant');
  assert (select type_compte from public.profils) = 'commercant';
  update public.profils set activite = 'Commerçante' where user_id = '00000000-0000-0000-0000-0000000000a1';
  perform pg_temp.doit_echouer($q$update public.profils set user_id = '00000000-0000-0000-0000-0000000000b2'$q$, 'permission');
  perform pg_temp.doit_echouer($q$update public.profils set age_confirme_le = now()$q$, 'permission');
  perform pg_temp.doit_echouer($q$update public.profils set type_compte = 'bidon'$q$, 'type_compte');
  -- escalade de privilèges impossible
  perform pg_temp.doit_echouer($q$insert into public.roles_internes (user_id, role) values ('00000000-0000-0000-0000-0000000000a1','administrateur')$q$, 'row-level security');
  update public.parametres set valeur = '0.5' where cle = 'taux_frais_base';  -- filtré par la RLS : 0 ligne modifiée
  assert (select valeur from public.parametres where cle = 'taux_frais_base') = '0.05'::jsonb, 'Alice ne modifie pas les paramètres';
  perform pg_temp.doit_echouer($q$insert into public.audit_log (action) values ('faux.journal')$q$, 'permission');
  perform pg_temp.doit_echouer($q$select public.journaliser('x.y.z', 'c', '{}')$q$, 'permission');
  assert (select count(*) from public.audit_log) = 0, 'Alice ne lit pas le journal';
  assert (select count(*) from public.roles_internes) = 0, 'Alice ne voit aucun rôle';
  perform public.demander_suppression();
  assert (select suppression_demandee_le from public.profils) is not null;
end $$;

-- 4. Bob : voit uniquement ses données (aucun profil pour lui) et ne peut pas lire celui d'Alice

select pg_temp.moi('00000000-0000-0000-0000-0000000000b2') \g /dev/null
do $$ begin
  assert (select count(*) from public.profils) = 0, 'Bob ne voit pas le profil d''Alice';
  assert (select count(*) from public.consentements) = 0;
  update public.profils set nom = 'Piraté';
  assert not exists (select 1 from public.profils), 'aucune ligne modifiable pour Bob';
end $$;
reset role;
do $$ begin
  assert (select nom from public.profils where user_id = '00000000-0000-0000-0000-0000000000a1') = 'Alice Test', 'profil d''Alice intact';
end $$;

-- 5. Support : lit les profils, rien de plus
set role authenticated;

select pg_temp.moi('00000000-0000-0000-0000-0000000000d4') \g /dev/null
do $$ begin
  assert (select count(*) from public.profils) >= 1, 'le support lit les profils';
end $$;
do $$ begin
  update public.profils set nom = 'Support';
  assert not exists (select 1 from public.profils where nom = 'Support'), 'le support ne modifie pas les profils';
  assert (select count(*) from public.audit_log) = 0, 'le support ne lit pas le journal';
end $$;

-- 6. Administrateur : journal, rôles, paramètres, catalogue

select pg_temp.moi('00000000-0000-0000-0000-0000000000c3') \g /dev/null
do $$ begin
  assert (select count(*) from public.audit_log) >= 5, 'journal lisible par l''administrateur';
  assert exists (select 1 from public.audit_log where action = 'role.accorde');
  assert exists (select 1 from public.audit_log where action = 'profil.modifie' and details -> 'champs' ? 'activite');
  update public.parametres set valeur = '0.04' where cle = 'taux_frais_base';
  assert exists (select 1 from public.audit_log where action = 'parametre.modifie');
  update public.parametres set valeur = '0.05' where cle = 'taux_frais_base';
  insert into public.roles_internes (user_id, role) values ('00000000-0000-0000-0000-0000000000b2', 'moderateur');
  delete from public.roles_internes where user_id = '00000000-0000-0000-0000-0000000000b2';
  assert exists (select 1 from public.audit_log where action = 'role.retire');
  update public.reseaux set a_verifier = false where id = (select min(id) from public.reseaux);
  -- journal immuable, même pour l'administrateur
  perform pg_temp.doit_echouer($q$update public.audit_log set action = 'truque'$q$, 'permission');
  perform pg_temp.doit_echouer($q$delete from public.audit_log$q$, 'permission');
end $$;
reset role;

-- 7. Immuabilité du journal pour le propriétaire de la base et aucun secret journalisé
do $$ begin
  perform pg_temp.doit_echouer($q$update public.audit_log set action = 'truque'$q$, 'immuable');
  perform pg_temp.doit_echouer($q$delete from public.audit_log$q$, 'immuable');
  assert public.assainir_details('{"mot_de_passe":"x","token":"y","pin":"1","code_otp":"2","role":"support","champs":["a"]}'::jsonb)
         = '{"role":"support","champs":["a"]}'::jsonb, 'secrets retirés du journal';
  assert not exists (select 1 from public.audit_log where details::text ~* '(pass|mdp|token|secret)');
end $$;

\echo 'TESTS BASE DE DONNÉES : tous réussis'
