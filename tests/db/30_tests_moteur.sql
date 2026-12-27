-- Tests du moteur de simulation (phase 1) : calculs reproductibles, priorités de frais, états, permissions.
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

-- 1. Conversion : XOF -> XOF au taux de frais global 5 %
do $$ declare r jsonb; begin
  r := public.simuler_conversion(10000, 'XOF', 'BJ', null);
  assert (r ->> 'frais')::numeric = 500, 'frais 5 % de 10000 = 500';
  assert (r ->> 'net_envoye')::numeric = 9500;
  assert (r ->> 'montant_recu')::numeric = 9500, 'même devise : taux 1';
  assert (r ->> 'devise_cible') = 'XOF';
  assert (r ->> 'mention') ilike 'SIMULATION%';
  -- reproductible : deux appels identiques donnent le même résultat
  assert public.simuler_conversion(10000, 'XOF', 'BJ', null) = r;
end $$;

-- 2. Conversion vers une autre devise (KES, frais du pays 6 %, taux XOF->KES = 1/4.4)
do $$ declare r jsonb; begin
  r := public.simuler_conversion(10000, 'XOF', 'KE', null);
  assert (r ->> 'taux_frais')::numeric = 0.06, 'frais pays Kenya';
  assert (r ->> 'frais')::numeric = 600;
  assert (r ->> 'montant_recu')::numeric = round(9400 * (1 / 4.4), 2), 'montant reçu en KES : %', r ->> 'montant_recu';
  assert (r ->> 'devise_cible') = 'KES' and (r ->> 'version_taux_cible')::int = 1;
end $$;

-- 3. Priorité réseau > pays > global
do $$ declare w bigint; m bigint; r jsonb; begin
  select id into w from public.reseaux where pays_code = 'CI' and operateur = 'Wave';
  select id into m from public.reseaux where pays_code = 'CI' and operateur = 'MTN MoMo';
  assert (public.simuler_conversion(10000, 'XOF', 'CI', w) ->> 'taux_frais')::numeric = 0.04, 'réseau Wave 4 %';
  assert (public.simuler_conversion(10000, 'XOF', 'CI', m) ->> 'taux_frais')::numeric = 0.05, 'retombe sur le global';
end $$;

-- 4. Cas limites
do $$ begin
  perform pg_temp.doit_echouer($q$select public.simuler_conversion(0, 'XOF', 'BJ')$q$, 'montant invalide');
  perform pg_temp.doit_echouer($q$select public.simuler_conversion(-5, 'XOF', 'BJ')$q$, 'montant invalide');
  perform pg_temp.doit_echouer($q$select public.simuler_conversion(100, 'XOF', 'ZZ')$q$, 'pays');
  perform pg_temp.doit_echouer($q$select public.simuler_conversion(100, 'ABC', 'BJ')$q$, 'devise source');
end $$;

-- 5. Recommandation : classement déterministe, explicable, limité au pays demandé
do $$ declare n int; premier bigint; begin
  select count(*) into n from public.recommander_reseaux(10000, 'XOF', 'CI');
  assert n = 4, 'quatre réseaux ivoiriens de démonstration';
  assert (select count(*) from public.recommander_reseaux(10000, 'XOF', 'DZ')) = 0, 'pas de réseau pour ce pays : catalogue seulement';
  select reseau_id into premier from public.recommander_reseaux(10000, 'XOF', 'CI') where rang = 1;
  assert premier = (select reseau_id from public.recommander_reseaux(10000, 'XOF', 'CI') order by score desc, reseau_id limit 1);
  assert (select bool_and(explication ilike 'Simulation%') from public.recommander_reseaux(10000, 'XOF', 'CI'));
  assert (select count(distinct rang) from public.recommander_reseaux(10000, 'XOF', 'CI')) = 4, 'rangs distincts';
end $$;

-- 6. États : reprise de l'existant et transitions autorisées / interdites
do $$ begin
  assert not exists (select 1 from public.transferts where etat <> 'confirme_simulation'), 'transferts anciens repris';
  assert exists (select 1 from public.transferts_evenements where note like 'Reprise%');
end $$;

insert into public.transferts (id, user_id, montant, pays, reseau, beneficiaire, etat)
  overriding system value values (9001, '00000000-0000-0000-0000-0000000000e5', 5000, 'Togo', 'Moov Money', 'Fictif', 'cree');

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ begin
  assert public.changer_etat_transfert(9001, 'en_attente') = 'en_attente';
  perform pg_temp.doit_echouer($q$select public.changer_etat_transfert(9001, 'cree')$q$, 'transition interdite');
  assert public.changer_etat_transfert(9001, 'retarde_simulation', 'délai fictif') = 'retarde_simulation';
  assert public.changer_etat_transfert(9001, 'confirme_simulation') = 'confirme_simulation';
  perform pg_temp.doit_echouer($q$select public.changer_etat_transfert(9001, 'annule')$q$, 'transition interdite');  -- état final
  assert (select count(*) from public.transferts_evenements where transfert_id = 9001) = 4, 'historique complet';
end $$;

-- 7. Isolation : un autre utilisateur ne voit ni ne modifie ce transfert
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \g /dev/null
do $$ begin
  perform pg_temp.doit_echouer($q$select public.changer_etat_transfert(9001, 'annule')$q$, 'introuvable');
  assert (select count(*) from public.transferts_evenements) = 0, 'historique d''autrui invisible';
  assert (select count(*) from public.taux_demo) = 42, 'taux lisibles';
  perform pg_temp.doit_echouer($q$update public.taux_demo set valeur_xof = 999$q$, 'permission');
  perform pg_temp.doit_echouer($q$insert into public.frais_regles (taux, description) values (0.01, 'x')$q$, 'permission');
end $$;

-- 8. Anonyme : aucun accès au moteur
reset role;
set role anon;
do $$ begin
  perform pg_temp.doit_echouer($q$select public.simuler_conversion(100, 'XOF', 'BJ')$q$, 'permission');
  perform pg_temp.doit_echouer($q$select * from public.taux_demo$q$, 'permission');
end $$;
reset role;

-- 9. Journal : transitions consignées sans secret
do $$ begin
  assert exists (select 1 from public.audit_log where action = 'transfert.etat');
  assert not exists (select 1 from public.audit_log where details::text ~* '(pass|token|secret)');
end $$;
\echo 'TESTS MOTEUR : tous réussis'
