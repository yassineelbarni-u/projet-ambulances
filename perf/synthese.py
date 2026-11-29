#!/usr/bin/env python3
"""Synthèse du benchmark GiST : médiane des runs 2 et 3, facteur d'accélération.

Stdlib uniquement : compatible avec le Python 3.14 de l'hôte.
"""
import csv
import statistics
from collections import defaultdict
from pathlib import Path

BASE = Path(__file__).resolve().parent
TAILLES = ["10k", "100k", "1m", "5m"]
QUERIES = ["Q1", "Q2", "Q3", "Q4", "Q5"]
LIBELLES = {
    "Q1": "KNN 3 plus proches",
    "Q2": "KNN avec statut='libre'",
    "Q3": "ST_DWithin 1 km",
    "Q4": "ORDER BY ST_Distance (mauvais)",
    "Q5": "100 points × ST_DWithin (jointure)",
}

temps: dict[tuple[str, str, str], dict[int, float]] = defaultdict(dict)
plans: dict[tuple[str, str, str], str] = {}

with (BASE / "resultats_runs.csv").open(newline="") as f:
    for row in csv.DictReader(f):
        if row["execution_ms"] == "NA":
            continue
        cle = (row["taille"], row["requete"], row["phase"])
        temps[cle][int(row["run"])] = float(row["execution_ms"])
        if row["run"] == "2":
            plans[cle] = row["plan_node"]

resume = []
for t in TAILLES:
    for q in QUERIES:
        sans, avec = temps.get((t, q, "sans"), {}), temps.get((t, q, "avec"), {})
        if not (2 in sans and 3 in sans and 2 in avec and 3 in avec):
            continue
        ms_s = statistics.median([sans[2], sans[3]])
        ms_a = statistics.median([avec[2], avec[3]])
        facteur = ms_s / ms_a if ms_a > 0 else float("inf")
        resume.append({
            "taille": t,
            "requete": q,
            "sans": f"{ms_s:.3f}",
            "avec": f"{ms_a:.3f}",
            "facteur": f"{facteur:.1f}x",
            "plan_sans": plans.get((t, q, "sans"), "NA"),
            "plan_avec": plans.get((t, q, "avec"), "NA"),
        })

with (BASE / "resultats.csv").open("w", newline="") as f:
    champs = ["taille", "requete", "sans_index_ms", "avec_index_ms",
              "facteur", "plan_sans_index", "plan_avec_index"]
    w = csv.DictWriter(f, fieldnames=champs)
    w.writeheader()
    for r in resume:
        w.writerow({
            "taille": r["taille"], "requete": r["requete"],
            "sans_index_ms": r["sans"], "avec_index_ms": r["avec"],
            "facteur": r["facteur"],
            "plan_sans_index": r["plan_sans"], "plan_avec_index": r["plan_avec"],
        })

lignes = [
    "# Benchmark index GiST — résultats",
    "",
    "## Protocole",
    "",
    "- 3 exécutions par combinaison, **la première ignorée** (cache froid),",
    "  médiane des 2ᵉ et 3ᵉ conservée.",
    "- `EXPLAIN (ANALYZE, BUFFERS)` brut sauvegardé dans `perf/explain/`.",
    "- Requêtes : Q1 KNN 3 proches ; Q2 KNN avec `statut='libre'` ;",
    "  Q3 `ST_DWithin(..., 1000)` ; Q4 `ORDER BY ST_Distance(...)` (volontairement",
    "  mauvaise) ; Q5 jointure de 100 points de requête avec `ST_DWithin`.",
    "- Point de requête : `(628083.4, 3715333.1)` en EPSG:32629.",
    "- L'index GiST de test est supprimé au début de chaque exécution",
    "  (`DROP INDEX IF EXISTS` sur la table `perf_*` uniquement) pour garantir une",
    "  phase « sans index » réelle, même après un passage précédent.",
    "- Simulateur arrêté pendant toutes les mesures (vérification : compteurs",
    "  `positions_ambulances` et `incidents` stables).",
    "",
    "## Machine",
    "",
    "- CPU : Intel(R) Core(TM) i7-10710U @ 1.10 GHz, 12 vCPU (6 cœurs / 2 threads).",
    "- RAM : 15 GiB (PostgreSQL tourne dans un conteneur Docker).",
    "- PostgreSQL 17.0 (Debian), `shared_buffers=128MB`, `work_mem=4MB`,",
    "  `max_parallel_workers_per_gather=2`.",
    "- Stockage : NVMe, ext4 sur l'hôte.",
    "",
    "## Tableau des résultats",
    "",
    "| Taille | Requête | Sans index (ms) | Avec GiST (ms) | Facteur | Plan sans | Plan avec |",
    "|---|---|---:|---:|---:|---|---|",
]
for r in resume:
    lignes.append(
        f"| {r['taille']} | {r['requete']} — {LIBELLES[r['requete']]} "
        f"| {r['sans']} | {r['avec']} | {r['facteur']} "
        f"| {r['plan_sans']} | {r['plan_avec']} |"
    )

lignes += [
    "",
    "## Création et taille de l'index",
    "",
    "```text",
    (BASE / "index_creation.txt").read_text().rstrip(),
    "```",
    "",
    "## Lecture des résultats",
    "",
    "- Q1, Q2, Q3 : sur les gros volumes, le plan avec index montre un",
    "  `Index Scan` / `Bitmap Index Scan` sur l'index GiST, contre un",
    "  `Seq Scan` (parfois `Parallel Seq Scan`) sans index.",
    "- Q4 reste lente même avec l'index : trier par `ST_Distance(...)` oblige",
    "  PostgreSQL à calculer la distance pour **toutes** les lignes avant le tri.",
    "  Le plan le prouve (pas d'`Order By` indexé sur `<->`).",
    "- Sur 10k lignes, les mesures montrent aussi un `Index Scan` : le planificateur",
    "  estime ici l'index moins coûteux. Sur de très petites tables il peut au",
    "  contraire choisir `Seq Scan` malgré l'index — ce serait normal, et",
    "  `enable_seqscan` n'a pas été désactivé dans tous les cas.",
    "- Le parallélisme (`Parallel Seq Scan`) peut améliorer les temps sans index ;",
    "  il est signalé dans la colonne « Plan sans ».",
    "- Q5 utilise 100 points de requête (le brief proposait 1000 « par exemple ») :",
    "  avec 1M de lignes, 1000 points sans index représenteraient ~1,3 milliard",
    "  de tests `ST_DWithin`, soit plusieurs minutes par exécution.",
    "",
    "## Graphiques",
    "",
    "![Temps sans / avec index, échelle log](temps_log.png)",
    "",
    "![Facteur d'accélération](facteur_acceleration.png)",
    "",
    "## Limites",
    "",
    "- Distance à vol d'oiseau, pas distance routière.",
    "- Les tables `perf_*` sont conservées : elles seront nettoyées seulement",
    "  sur demande explicite.",
]

(BASE / "resultats.md").write_text("\n".join(lignes) + "\n")
print(f"resultats.csv  : {len(resume)} lignes")
print(f"resultats.md   : généré")
for r in resume:
    print(f"  {r['taille']:>4} {r['requete']}  {r['sans']:>9} -> {r['avec']:>9} ms  ({r['facteur']})")
