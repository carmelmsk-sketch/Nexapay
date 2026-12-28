// Contrôles statiques du site (sans réseau ni dépendance) : node --test tests/front.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const html = readFileSync(new URL("../index.html", import.meta.url), "utf8");
const manifest = JSON.parse(readFileSync(new URL("../manifest.json", import.meta.url), "utf8"));
const migration = readFileSync(new URL("../supabase/migrations/0001_fondations.sql", import.meta.url), "utf8");
const seed = readFileSync(new URL("../supabase/seed.sql", import.meta.url), "utf8");

test("couleurs du cahier des charges", () => {
  for (const c of ["#102D35", "#E5A93D", "#F4F0E7", "#168B78"]) assert.ok(html.includes(c), c);
  for (const ancien of ["#0c3b2e", "#d9a520", "#f7f5ee", "#0f7a55"]) assert.ok(!html.toLowerCase().includes(ancien), ancien);
  assert.equal(manifest.theme_color, "#102D35");
  assert.equal(manifest.background_color, "#F4F0E7");
});

test("mention de démonstration visible et frais de base à 5 %", () => {
  assert.ok(html.includes("MODE DÉMONSTRATION — AUCUN ARGENT RÉEL"));
  assert.match(html, /let TAUX_FRAIS=0\.05/);
  assert.match(seed, /'taux_frais_base', '0\.05'/);
});

test("consentement et âge exigés à l'inscription", () => {
  assert.match(html, /id="age"[^>]*required/);
  assert.match(html, /id="conf"[^>]*required/);
  assert.ok(html.includes("confidentialite.html"));
});

test("aucun secret privé dans le site", () => {
  assert.ok(!/service_role|sb_secret|BEGIN PRIVATE KEY/.test(html + migration + seed));
});

test("catalogue : 54 pays, réseaux jamais présentés comme réels", () => {
  const bloc = seed.split("insert into public.pays")[1].split("insert into public.langues")[0];
  const n = (bloc.match(/^  \('[A-Z]{2}', '/gm) || []).length;
  assert.equal(n, 54);
  assert.match(migration, /statut_corridor as enum \('non_operationnel'\)/);
  assert.ok(!/'operationnel'/.test(migration + seed));
});

test("toutes les tables ont la RLS activée", () => {
  const tables = [...migration.matchAll(/create table public\.(\w+)/g)].map((m) => m[1]);
  assert.ok(tables.length >= 9);
  for (const t of tables) assert.match(migration, new RegExp(`alter table public\\.${t} enable row level security`), t);
});

test("migration d'évolution : ne touche pas aux droits existants et conserve les données", () => {
  const m = readFileSync(new URL("../supabase/migrations/0002_evolution_existant.sql", import.meta.url), "utf8");
  assert.ok(!/revoke all on all/i.test(m), "aucun revoke global");
  assert.ok(!/drop table|drop column|truncate|delete from public\.(profils|transferts|mouvements)/i.test(m), "aucune suppression de données");
  assert.match(m, /reprise impossible/);
});

test("l'écran de transfert utilise le calcul serveur (pas de frais codés en dur côté page)", () => {
  assert.match(html, /rpc\("simuler_conversion"/);
  assert.match(html, /rpc\("recommander_reseaux"/);
  assert.ok(!/Math\.ceil\(m\*TAUX_FRAIS\)/.test(html), "ancien calcul local supprimé");
  assert.ok(html.includes("(simulation)"), "états affichés comme simulation");
  const m4 = readFileSync(new URL("../supabase/migrations/0004_transferer_frais_configures.sql", import.meta.url), "utf8");
  assert.ok(!/0\.02/.test(m4.replace(/--.*$/gm, "")), "plus de 2 % codé en dur");
});

test("phase 3 : écrans portefeuille multi-devises et commerçant branchés sur le serveur", () => {
  for (const f of ["solde_affiche", "deposer_devise_demo", "stats_commercant", "rembourser_encaissement", "recu_encaissement"])
    assert.ok(html.includes(`rpc("${f}"`), f);
  assert.ok(html.includes("Remboursé (simulé)"));
});

test("phase 5 : notifications et transferts programmés branchés sur le serveur, sans envoi réel", () => {
  for (const f of ["marquer_notifications_lues", "programmer_transfert", "annuler_programme", "executer_programmes_dus"])
    assert.ok(html.includes(`rpc("${f}"`), f);
  assert.ok(html.includes('from("notifications")') && html.includes('from("catalogue")') === false);
  assert.ok(html.includes("Aucun envoi automatique"));
});

test("phase 6 : envoi par identifiant branché sur le serveur, mention de simulation visible", () => {
  assert.ok(html.includes('rpc("envoyer_par_identifiant"'));
  assert.ok(html.includes("aucun argent réel"));
  assert.ok(html.includes('id="monid"'));
});

test("phase 7 : cagnottes et sous-comptes branchés sur le serveur", () => {
  for (const f of ["creer_cagnotte", "contribuer_cagnotte", "voir_cagnotte", "creer_sous_compte", "deplacer_sous_compte", "soldes_sous_comptes"])
    assert.ok(html.includes(`rpc("${f}"`), f);
  assert.ok(html.includes("Aucun argent réel") || html.includes("aucun argent réel"));
});
