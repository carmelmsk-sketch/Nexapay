# Décisions du fondateur et choix techniques (27/12/2026)

| Sujet | Décision |
|---|---|
| Technologie | Supabase (PostgreSQL, Auth, RLS) |
| Couleurs | #102D35 (vert profond), #E5A93D (or), #F4F0E7 (ivoire), #168B78 (émeraude) |
| Frais de base | 5 %, paramètre configurable `taux_frais_base`, **hypothèse non validée commercialement ni juridiquement** |
| Données | Vrais e-mails, noms et téléphones acceptés. Conditions mises en place : consentement explicite, âge minimum confirmé, minimisation, politique de confidentialité à valider par un juriste, aucune pièce d'identité ni donnée bancaire, **pas d'ouverture au public avant validation juridique** |
| Âge minimum | 16 ans (hypothèse alignée sur MIDOCA, à confirmer). Protections des mineurs : à définir |

## Choix techniques
- Les accès sont contrôlés côté base (RLS) ; les colonnes modifiables d'un profil sont limitées par droits de colonnes (`user_id` et `age_confirme_le` non modifiables par l'utilisateur).
- Un utilisateur ne peut pas s'attribuer de rôle interne : seuls les administrateurs gèrent `roles_internes`. Le premier administrateur est créé manuellement (voir `DEMARRAGE.md`).
- Le journal d'audit est immuable (déclencheur + aucun droit d'écriture direct) et retire automatiquement toute clé ressemblant à un secret.
- Le catalogue distingue `statut_catalogue`, `statut_integration` et `statut_corridor` ; le seul corridor admis est `non_operationnel`.
- La suppression d'un compte passe par une demande (`demander_suppression`) traitée par un administrateur ; la purge effective reste un processus manuel à définir.
- Le site garde un fichier unique pour l'instant ; le découpage en modules est prévu avec la Mission 03.

## Données à vérifier
Pays, régions, devises et décimales du catalogue (`a_verifier = true`). Les 23 réseaux sont repris du prototype et ne prouvent aucune disponibilité réelle. Le Sahara occidental n'est pas compté (54 pays).
