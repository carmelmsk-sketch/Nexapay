-- NEXAPAY Mission 03, phase 2 : la fonction transferer utilise les frais configurés (réseau > pays > 5 % global)
-- au lieu de 2 % codés en dur. Même signature, mêmes droits (CREATE OR REPLACE les conserve).
-- Le montant des frais est celui de public.simuler_conversion : l'écran et le serveur affichent et débitent la même valeur.
-- DÉMONSTRATION : frais fictifs, hypothèse non validée.
create or replace function public.transferer(montant integer, pays text, reseau text, beneficiaire text, cle uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  moi uuid := auth.uid();
  f integer;
  solde bigint;
  jour bigint;
  v_code text;
  v_reseau bigint;
begin
  if moi is null then raise exception 'non connecte'; end if;
  if not exists (select 1 from public.profils p where p.user_id = moi) then raise exception 'profil incomplet'; end if;
  if montant is null or cle is null or montant not between 500 and 1000000 then raise exception 'montant invalide'; end if;
  perform pg_advisory_xact_lock(hashtextextended(moi::text, 0));
  if exists (select 1 from public.transferts t where t.user_id = moi and t.cle = transferer.cle) then return; end if;

  select c.code into v_code from public.pays c where c.nom = transferer.pays;
  if v_code is null then raise exception 'pays inconnu'; end if;
  select r.id into v_reseau from public.reseaux r where r.pays_code = v_code and r.operateur = transferer.reseau;
  f := (public.simuler_conversion(montant, 'XOF', v_code, v_reseau) ->> 'frais')::numeric::integer;

  select coalesce(sum(m.montant), 0) into solde from public.mouvements m where m.user_id = moi;
  if solde < montant + f then raise exception 'solde insuffisant'; end if;
  select coalesce(sum(t.montant), 0) into jour from public.transferts t where t.user_id = moi and t.cree_le > now() - interval '24 hours';
  if jour + montant > 2000000 then raise exception 'plafond journalier'; end if;
  insert into public.transferts(user_id, montant, pays, reseau, beneficiaire, frais, cle)
    values (moi, montant, transferer.pays, transferer.reseau, transferer.beneficiaire, f, transferer.cle);
  insert into public.mouvements(user_id, montant) values (moi, -(montant + f));
end $$;
