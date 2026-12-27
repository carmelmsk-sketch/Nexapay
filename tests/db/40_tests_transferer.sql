-- Vérifie que transferer débite les frais configurés (et plus 2 % codés en dur).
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

-- solde fictif de départ pour l'ancien utilisateur
insert into public.mouvements (user_id, montant) values ('00000000-0000-0000-0000-0000000000e5', 100000);
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ declare k uuid := gen_random_uuid(); begin
  perform public.transferer(10000, 'Togo', 'Moov Money', 'Fictif', k);
  assert (select frais from public.transferts where cle = k) = 500, 'frais 5 % (et non 2 %)';
  perform public.transferer(10000, 'Togo', 'Moov Money', 'Fictif', k);  -- même clé : sans effet
  assert (select count(*) from public.transferts where cle = k) = 1, 'idempotence conservée';
  assert (select sum(montant) from public.mouvements) = 100000 - 10500, 'débit = montant + frais';
  perform public.transferer(10000, 'Kenya', 'M-Pesa', 'Fictif', gen_random_uuid());
  assert (select max(frais) from public.transferts where pays = 'Kenya') = 600, 'frais du pays Kenya (6 %)';
  perform public.transferer(10000, 'Côte d’Ivoire', 'Wave', 'Fictif', gen_random_uuid());
  assert (select max(frais) from public.transferts where reseau = 'Wave') = 400, 'frais du réseau Wave (4 %)';
  perform pg_temp.doit_echouer($q$select public.transferer(900000, 'Togo', 'Moov Money', 'X', gen_random_uuid())$q$, 'solde insuffisant');
  perform pg_temp.doit_echouer($q$select public.transferer(100, 'Togo', 'Moov Money', 'X', gen_random_uuid())$q$, 'montant invalide');
  perform pg_temp.doit_echouer($q$select public.transferer(1000, 'Pays inventé', 'X', 'X', gen_random_uuid())$q$, 'pays inconnu');
end $$;
reset role;
\echo 'TESTS TRANSFERER : tous réussis'
