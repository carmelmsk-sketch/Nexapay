# Nexapay : dossier de préparation à l'autorisation (UEMOA / Bénin)

Statut : document de travail, ni avis juridique ni dépôt officiel. Tout chiffre (capital minimum, frais, délais) est À CONFIRMER auprès de la BCEAO, du ministère des Finances et d'un avocat spécialisé. Nexapay reste une démonstration sans argent réel tant qu'aucune autorisation ou partenariat agréé n'est en place.

## 1. Choisir la voie (décision fondateur)
| Voie | Principe | Avantage | Limite |
|---|---|---|---|
| A. Partenaire agréé (recommandée pour démarrer) | Un établissement agréé (agrégateur de paiement, émetteur de monnaie électronique ou banque) détient les fonds et exécute les paiements mobile money. Nexapay = interface et service client | Rapide, pas de capital réglementaire à porter seul | Dépendance au partenaire, marges partagées, contrat et vérifications du partenaire |
| B. Agrément d'établissement de paiement | Nexapay obtient son propre agrément auprès de la BCEAO | Maîtrise du produit et des marges | Dossier lourd, capital minimum, gouvernance, délais de plusieurs mois |
| C. Agrément d'émetteur de monnaie électronique | Nexapay émet de la monnaie électronique (soldes, comptes) | Wallet complet | Le plus exigeant (fonds de garantie, supervision) |

Recommandation : voie A pour un lancement, voie B ou C comme objectif à moyen terme.

## 2. Ce qui devient réglementé dans Nexapay
- Soldes réels des utilisateurs et envois entre comptes par identifiant : monnaie électronique (voie A : portée par le partenaire).
- Dépôts et retraits par numéro mobile money : service de paiement (voie A : exécuté par le partenaire).
- Conversion de devises : change, à faire encadrer.
- Envois internationaux : règles de transfert d'argent et de change des États concernés.

## 3. Pièces à préparer (liste de travail)
1. Société constituée (statuts, immatriculation, bénéficiaires effectifs, casier des dirigeants).
2. Plan d'affaires 3 ans : marché, produit, projections, besoins en capital.
3. Description du service et des flux de fonds (schéma : qui détient l'argent à chaque étape).
4. Dispositif de lutte contre le blanchiment et le financement du terrorisme (procédures KYC, seuils, surveillance, déclaration de soupçon, responsable conformité).
5. Politique de sécurité des systèmes (hébergement, chiffrement, sauvegardes, gestion des incidents, plan de continuité).
6. Protection des données personnelles : politique de confidentialité relue par un juriste, déclarations à l'autorité nationale de protection des données.
7. Conditions générales, grille tarifaire, traitement des réclamations et remboursements.
8. Preuves de solidité financière et de gouvernance.
9. Pour la voie A : lettre d'intention, contrat de partenariat, conditions du partenaire (KYC, plafonds, frais, régularisation).

## 4. Ce que Nexapay a déjà (utile pour le dossier)
- Prototype fonctionnel et tests automatisés (base de données et interface) ; journal d'audit ; double authentification ; contrôle des accès par ligne ; plafonds et limites ; notifications ; réclamations ; gestion des commerçants (voir `docs/DECISIONS.md` et `docs/DEMARRAGE.md`).
- Séparation claire démonstration / réel dans l'interface.

## 5. Ce qui manque avant un test réel (écarts)
- Entité juridique et contrat avec un partenaire agréé.
- Procédure KYC réelle (identité vérifiée par le partenaire ou un prestataire agréé).
- Politique LCB-FT écrite et responsable conformité nommé.
- Politique de confidentialité validée, âge minimum décidé (16 ans = hypothèse).
- Hébergement de production, sauvegardes testées, supervision et plan d'incident.
- Adaptateur de paiement du partenaire (sandbox d'abord), inactif par défaut.

## 6. Feuille de route proposée
| Étape | Contenu |
|---|---|
| 1 | Décider la voie (A recommandée), créer ou confirmer la société |
| 2 | Contacter 2 ou 3 partenaires agréés (agrégateurs de paiement mobile), demander conditions, KYC, plafonds, frais, accès sandbox |
| 3 | Avocat fintech : cadrage du modèle, conditions générales, confidentialité |
| 4 | Intégration sandbox du partenaire (aucun argent réel), tests |
| 5 | Pilote fermé, petits plafonds, utilisateurs consentants, après accord écrit du partenaire |
| 6 | Si objectif propre agrément : préparer le dossier BCEAO |

## 7. Questions à poser au partenaire / avocat
- Qui détient les fonds des utilisateurs ? Dans quel compte de cantonnement ?
- Qui porte le KYC, la LCB-FT et les déclarations de soupçon ?
- Quels plafonds par utilisateur, par opération, par jour ?
- Les envois entre comptes Nexapay par identifiant sont-ils autorisés dans ce modèle ?
- Quelles couvertures de pays et d'opérateurs ? Quelles marges et frais ?
- Quelles obligations de reporting et de réclamations ?

## 8. Sources officielles à consulter
- Site de la BCEAO, rubrique Fintech et digitalisation des services financiers dans l'UEMOA (guide du promoteur pour l'agrément d'émetteur de monnaie électronique).
- Instruction n° 001-01-2024 sur les services de paiement dans l'UMOA (établissements de paiement).
- Instruction n° 008-05-2015 sur les émetteurs de monnaie électronique, et textes récents modifiant les plafonds et exigences prudentielles (vérifier la version en vigueur).
- Liste des établissements de paiement agréés publiée par la BCEAO (pour choisir un partenaire).
