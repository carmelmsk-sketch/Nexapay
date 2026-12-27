-- Vérifications propres à la migration d'évolution (données conservées, droits existants intacts).
\set ON_ERROR_STOP on
\set QUIET on
do $$ begin
  assert (select count(*) from public.profils where user_id = '00000000-0000-0000-0000-0000000000e5'
          and pays_code = 'BJ' and devise_principale = 'XOF' and nom = 'Ancien Utilisateur' and pays = 'Bénin') = 1, 'profil existant repris';
  assert (select age_confirme_le from public.profils where user_id = '00000000-0000-0000-0000-0000000000e5') is null, 'profil ancien : âge à reconfirmer';
  assert (select count(*) from public.transferts) = 1, 'transferts conservés';
  assert has_table_privilege('authenticated', 'public.transferts', 'select'), 'droits existants intacts';
  assert not has_table_privilege('anon', 'public.profils', 'select'), 'anonyme sans accès aux profils';
  assert not has_table_privilege('anon', 'public.audit_log', 'select');
  assert not has_function_privilege('anon', 'public.journaliser(text,text,jsonb)', 'execute');
  assert not has_function_privilege('authenticated', 'public.journaliser(text,text,jsonb)', 'execute');
  -- l'ancien administrateur garde ses droits via la table historique
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f6', false) \g /dev/null
do $$ begin
  assert public.a_role_interne('administrateur'), 'ancien administrateur reconnu';
  assert (select count(*) from public.profils) >= 1, 'l''ancien administrateur lit les profils';
end $$;
-- L'ancien utilisateur peut encore mettre à jour son profil, pas changer l'âge ni l'identifiant
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false) \g /dev/null
do $$ begin
  update public.profils set activite = 'Testeur confirmé';
  assert (select activite from public.profils) = 'Testeur confirmé';
  begin update public.profils set age_confirme_le = now(); raise exception 'devait échouer';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
\echo 'TESTS ÉVOLUTION : tous réussis'
