-- Phase 7 : cagnottes et sous-comptes (simulation).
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
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \g /dev/null
do $$ declare r jsonb; begin
  perform public.deposer_devise_demo(50000, 'XOF');
  r := public.creer_cagnotte('Anniversaire fictif', 20000);
  create temp table if not exists cg (code text, id bigint);
  insert into cg values (r ->> 'code', (r ->> 'id')::bigint);
end $$;
grant select on cg to authenticated;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ declare k uuid := gen_random_uuid(); code text; avant bigint; begin
  select cg.code into code from cg;
  select coalesce(sum(montant),0) into avant from public.mouvements;
  perform public.contribuer_cagnotte(lower(code), 3000, k);
  assert (public.contribuer_cagnotte(code, 3000, k) ->> 'deja_execute')::boolean, 'idempotence';
  assert (select coalesce(sum(montant),0) from public.mouvements) = avant - 3000, 'débit unique';
  assert (public.voir_cagnotte(code) ->> 'total')::int = 3000, 'total visible';
  perform pg_temp.doit_echouer(format('select public.contribuer_cagnotte(%L, 50, gen_random_uuid())', code), 'montant invalide');
  perform pg_temp.doit_echouer($q$select public.contribuer_cagnotte('CG-INCONNU', 1000, gen_random_uuid())$q$, 'introuvable');
  perform pg_temp.doit_echouer(format('select public.verser_cagnotte(%s)', (select id from cg)), 'introuvable');  -- pas le créateur
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \g /dev/null
do $$ declare avant bigint; id1 bigint; sc bigint; r jsonb; begin
  select coalesce(sum(montant),0) into avant from public.mouvements;
  r := public.verser_cagnotte((select id from cg));
  assert (r ->> 'verse')::int = 3000, 'versement';
  assert (select coalesce(sum(montant),0) from public.mouvements) = avant + 3000, 'créateur crédité';
  perform pg_temp.doit_echouer(format('select public.verser_cagnotte(%s)', (select id from cg)), 'fermée');
  -- annulation : nouvelle cagnotte + remboursement
  r := public.creer_cagnotte('Voyage fictif');
  id1 := (r ->> 'id')::bigint;
  perform public.contribuer_cagnotte(r ->> 'code', 1000, gen_random_uuid());
  r := public.annuler_cagnotte(id1);
  assert (r ->> 'remboursements')::int = 1, 'remboursement';
  -- sous-comptes
  sc := public.creer_sous_compte('Épargne fictive', 10000);
  perform public.deplacer_sous_compte(sc, 4000);
  assert (select solde from public.soldes_sous_comptes() where id = sc) = 4000, 'solde sous-compte';
  perform pg_temp.doit_echouer(format('select public.deplacer_sous_compte(%s, -5000)', sc), 'sous-compte insuffisant');
  perform public.deplacer_sous_compte(sc, -1500);
  assert (select solde from public.soldes_sous_comptes() where id = sc) = 2500, 'retrait sous-compte';
  perform pg_temp.doit_echouer(format('select public.deplacer_sous_compte(%s, 999999)', sc), 'solde insuffisant');
end $$;

-- Isolation
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ begin
  assert (select count(*) from public.sous_comptes) = 0, 'sous-comptes isolés';
  assert (select count(*) from public.soldes_sous_comptes()) = 0, 'soldes isolés';
  perform pg_temp.doit_echouer($q$insert into public.cagnottes (titre) values ('hack')$q$, 'permission');
  perform pg_temp.doit_echouer($q$select public.deplacer_sous_compte(1, 100)$q$, 'introuvable');
end $$;
reset role;
set role anon;
do $$ begin
  perform pg_temp.doit_echouer($q$select public.voir_cagnotte('CG-AAAAAA')$q$, 'permission');
  perform pg_temp.doit_echouer($q$select * from public.sous_comptes$q$, 'permission');
end $$;
reset role;
\echo 'TESTS CAGNOTTES ET SOUS-COMPTES : tous réussis'
