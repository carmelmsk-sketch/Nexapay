# NEXAPAY — démarrage et tests (Mission 02)

**Démonstration : aucun argent réel, aucune connexion à un opérateur, une banque ou une carte.**

## Ce que contient cette étape
- `supabase/migrations/0001_fondations.sql` : comptes (profils, 4 types), rôles internes (support, modérateur, administrateur), consentements, journal d'audit immuable, paramètres configurables, catalogue (pays, devises, langues, réseaux), règles d'accès (RLS) sur toutes les tables.
- `supabase/seed.sql` : 54 pays, 42 devises, 7 langues (seul le français est actif), 23 réseaux de démonstration « catalogue uniquement », paramètres `taux_frais_base = 0.05` et `age_minimum = 16`.
- `index.html` : inscription avec consentement et âge, profil lié au catalogue, couleurs du cahier des charges, frais de base 5 % lus dans la base.
- `confidentialite.html` : modèle de politique de confidentialité, **à faire relire par un juriste**.

**Pas encore couvert (Mission 03)** : portefeuilles, transferts, conversions, commerçants, support. Les écrans correspondants du site appellent encore d'anciennes tables (`transferts`, `mouvements`, `encaissements`, `demandes`) et la fonction `transferer`, qui **ne sont pas dans ces migrations**. Sur un projet neuf, seuls l'inscription, la connexion, le profil et le catalogue fonctionnent.

## Projet Supabase EXISTANT (celui du site actuel) : migration 0002
`supabase/migrations/0002_evolution_existant.sql` fait évoluer le schéma déjà en place (tables `profils`, `transferts`, `mouvements`, `encaissements`, `demandes`, `admins`, fonctions MFA) **sans supprimer de données ni toucher aux droits existants** : reprise du pays des profils vers le catalogue, nouvelles colonnes, tables catalogue/rôles/consentements/audit, droits de colonnes sur `profils`. L'ancienne table `admins` reste reconnue comme administrateur. Elle a été testée sur une copie du schéma relevé en lecture seule (`tests/db/05_schema_existant.sql`), **pas sur le projet réel avant application**. N'utiliser `0001` que sur un projet vierge.

## Mission 03, phase 1 : moteur de simulation (`0003_moteur_simulation.sql`)
S'applique **après 0002**, sur le schéma existant. Ajoute : taux de démonstration versionnés (`taux_demo`, 42 devises, **fictifs**), frais configurables par réseau > pays > global 5 % (`frais_regles`), données fictives de réseaux (`reseaux_simulation`), fonctions `simuler_conversion` (frais, net envoyé, taux, montant reçu, versions de taux) et `recommander_reseaux` (classement explicable), états des transferts (`cree`, `en_attente`, `confirme_simulation`, `retarde_simulation`, `echoue_simulation`, `annule`) avec historique et transitions contrôlées (`changer_etat_transfert`). Les transferts antérieurs sont repris en `confirme_simulation`.
Règle de calcul : frais = montant × taux de frais (arrondi à la devise source) ; net envoyé = montant − frais ; montant reçu = net envoyé × (valeur XOF source / valeur XOF cible), arrondi à la devise cible.
### Phase 2 : écrans (`0004_transferer_frais_configures.sql`)
La fonction `transferer` appliquait **2 % codés en dur** : elle débite désormais les frais configurés (réseau > pays > 5 %), identiques à ceux affichés par `simuler_conversion`. L'écran « Envoyer » affiche montant, frais, total, montant converti, taux de démonstration versionné, montant reçu, mention « simulation » et une recommandation de réseau ; l'historique affiche l'état (simulation) et les frais. Aucun calcul de frais n'est plus fait dans la page.
### Phase 3 : portefeuille multi-devises et espace commerçant (`0005_portefeuille_commercant.sql`)
- **Portefeuille** : le registre `mouvements` reste en XOF (unité de référence). `deposer_devise_demo` convertit une entrée en devise étrangère au taux de démonstration, applique les frais configurés (0 en XOF), **conserve l'origine** (montant, devise, taux, version du taux, frais) et est idempotente (clé). `solde_affiche` montre le solde dans la devise principale du profil. Limites de démonstration : équivalent de 500 à 1 000 000 XOF par entrée, solde plafonné à 5 000 000 XOF.
- **Limite connue** : pas encore de soldes distincts par devise (conversion à l'affichage).
- **Commerçant** : identifiant fictif `NX-XXXXXXXX` par profil (base du QR et du lien de paiement simulés), catalogue de produits (`produits`, réservé aux comptes non « particulier »), encaissements avec référence et transitions contrôlées (`en_attente` → `paye` ou `annule`, `paye` → `rembourse` avec motif obligatoire), statistiques (`stats_commercant`), reçu de simulation (`recu_encaissement`).
**Pas encore fait (phases suivantes)** : QR et lien de paiement côté client, écran du catalogue de produits, commerçants, services, cartes, groupes, etc.

## Mise en place sur un NOUVEAU projet Supabase de test (migration 0001)
1. Un adulte autorisé crée le projet (jamais sur le projet existant sans export préalable du schéma).
2. Éditeur SQL : exécuter `supabase/migrations/0001_fondations.sql`, puis `supabase/seed.sql`.
3. Réglages d'authentification dans le tableau de bord : confirmation d'e-mail activée, politique de mot de passe forte, authentification à deux facteurs (TOTP) activée, limites de débit d'authentification vérifiées. Ces réglages ne sont pas versionnés ici.
4. Dans `index.html`, l'URL du projet et la clé **publishable** (publique par conception) sont écrites en dur. Pour un nouveau projet, les remplacer par celles du projet de test. Ne jamais mettre de clé `service_role` ou `secret` dans le dépôt.
5. Premier administrateur : après avoir créé un compte de test, exécuter dans l'éditeur SQL (adresse à remplacer, jamais écrite dans le dépôt) :
   `insert into public.roles_internes (user_id, role) select id, 'administrateur' from auth.users where email = '<adresse-du-fondateur>';`

## Variables
Aucune variable d'environnement n'est requise : le site est statique. Valeurs à configurer dans `index.html` : URL du projet Supabase et clé publishable.

## Tests
- `node --test tests/front.test.mjs` : couleurs, mention de démonstration, frais 5 %, consentements, catalogue (54 pays), RLS activée sur chaque table, absence de clé privée.
- `scripts/test-db-local.sh` : démarre un PostgreSQL jetable, simule les rôles Supabase (`tests/db/00_stub_supabase.sql`), applique migration + seed et exécute `tests/db/10_tests.sql` (RLS, rôles, validation, journal, cas négatifs).
- La CI (`.github/workflows/ci.yml`) rejoue ces contrôles sur PostgreSQL 16.

**Limite importante :** les tests de base tournent sur du PostgreSQL ordinaire avec une simulation de Supabase, pas sur Supabase lui-même. Le comportement réel de Supabase Auth, de PostgREST et de la clé publishable n'est pas testé.

## Phase 5 (simulation) : notifications et transferts programmés
Migration `0006_notifications_programmes.sql` : notifications dans l'application (pas d'e-mail ni SMS), transferts programmés (10 actifs max, échéance de 1 à 90 jours). Pas de tâche automatique : l'utilisateur exécute les échéances dues depuis l'onglet « Alertes ».

## Phase 6 (simulation) : envoi par identifiant
Migration `0007_envoi_par_identifiant.sql` : envoi entre comptes avec l'identifiant `NX-XXXXXXXX` seulement (crédits de démonstration, plafonds 500 000 par envoi, 20 envois et 2 000 000 par 24 h, idempotent, notifications des deux côtés).

## Phase 7 (simulation) : cagnottes et sous-comptes
Migration `0008_cagnottes_sous_comptes.sql` : cagnottes de groupe (code `CG-XXXXXX`, contributions, versement au créateur, annulation avec remboursement) et sous-comptes (enveloppes d'épargne, 10 max).
