# Benchmark index GiST — résultats

## Protocole

- 3 exécutions par combinaison, **la première ignorée** (cache froid),
  médiane des 2ᵉ et 3ᵉ conservée.
- `EXPLAIN (ANALYZE, BUFFERS)` brut sauvegardé dans `perf/explain/`.
- Requêtes : Q1 KNN 3 proches ; Q2 KNN avec `statut='libre'` ;
  Q3 `ST_DWithin(..., 1000)` ; Q4 `ORDER BY ST_Distance(...)` (volontairement
  mauvaise) ; Q5 jointure de 100 points de requête avec `ST_DWithin`.
- Point de requête : `(628083.4, 3715333.1)` en EPSG:32629.
- L'index GiST de test est supprimé au début de chaque exécution
  (`DROP INDEX IF EXISTS` sur la table `perf_*` uniquement) pour garantir une
  phase « sans index » réelle, même après un passage précédent.
- Simulateur arrêté pendant toutes les mesures (vérification : compteurs
  `positions_ambulances` et `incidents` stables).

## Machine

- CPU : Intel(R) Core(TM) i7-10710U @ 1.10 GHz, 12 vCPU (6 cœurs / 2 threads).
- RAM : 15 GiB (PostgreSQL tourne dans un conteneur Docker).
- PostgreSQL 17.0 (Debian), `shared_buffers=128MB`, `work_mem=4MB`,
  `max_parallel_workers_per_gather=2`.
- Stockage : NVMe, ext4 sur l'hôte.

## Tableau des résultats

| Taille | Requête | Sans index (ms) | Avec GiST (ms) | Facteur | Plan sans | Plan avec |
|---|---|---:|---:|---:|---|---|
| 10k | Q1 — KNN 3 plus proches | 3.883 | 0.189 | 20.6x | Seq Scan | Index Scan |
| 10k | Q2 — KNN avec statut='libre' | 2.588 | 0.178 | 14.5x | Seq Scan | Index Scan |
| 10k | Q3 — ST_DWithin 1 km | 20.178 | 0.139 | 145.7x | Seq Scan | Bitmap Index Scan |
| 10k | Q4 — ORDER BY ST_Distance (mauvais) | 21.294 | 20.418 | 1.0x | Seq Scan | Seq Scan |
| 10k | Q5 — 100 points × ST_DWithin (jointure) | 348.861 | 1.741 | 200.3x | Seq Scan | Index Scan|Seq Scan |
| 100k | Q1 — KNN 3 plus proches | 24.465 | 0.249 | 98.3x | Parallel Seq Scan | Index Scan |
| 100k | Q2 — KNN avec statut='libre' | 18.898 | 0.257 | 73.7x | Parallel Seq Scan | Index Scan |
| 100k | Q3 — ST_DWithin 1 km | 113.973 | 0.252 | 453.2x | Parallel Seq Scan | Bitmap Index Scan |
| 100k | Q4 — ORDER BY ST_Distance (mauvais) | 164.130 | 164.764 | 1.0x | Parallel Seq Scan | Parallel Seq Scan |
| 100k | Q5 — 100 points × ST_DWithin (jointure) | 1384.417 | 6.002 | 230.7x | Parallel Seq Scan|Seq Scan | Index Scan|Seq Scan |
| 1m | Q1 — KNN 3 plus proches | 213.946 | 0.253 | 847.3x | Parallel Seq Scan | Index Scan |
| 1m | Q2 — KNN avec statut='libre' | 153.595 | 0.320 | 480.0x | Parallel Seq Scan | Index Scan |
| 1m | Q3 — ST_DWithin 1 km | 225.027 | 1.628 | 138.2x | Parallel Seq Scan | Bitmap Index Scan |
| 1m | Q4 — ORDER BY ST_Distance (mauvais) | 311.778 | 304.405 | 1.0x | Parallel Seq Scan | Parallel Seq Scan |
| 1m | Q5 — 100 points × ST_DWithin (jointure) | 12723.406 | 61.707 | 206.2x | Parallel Seq Scan|Seq Scan | Index Scan|Seq Scan |

## Création et taille de l'index

```text
10k,perf_positions_10k,229 ms
 taille | table_size | index_size 
--------+------------+------------
 10k    | 912 kB     | 416 kB
(1 row)

100k,perf_positions_100k,455 ms
 taille | table_size | index_size 
--------+------------+------------
 100k   | 9096 kB    | 4056 kB
(1 row)

1m,perf_positions_1m,1958 ms
 taille | table_size | index_size 
--------+------------+------------
 1m     | 89 MB      | 40 MB
(1 row)
```

Précisions utiles à l'oral :

- l'index GiST seul fait **40 Mo pour 89 Mo de table**, soit **≈ 45 %** : c'est
  le prix du gain (le `pg_indexes_size` affiché à la création ne contient que
  le GiST, les autres index étant créés après le chargement) ;
- la création a pris **1 958 ms**, soit environ 2 secondes pour 1 million
  de lignes ;
- sur disque aujourd'hui : 40 Mo de GiST + 21 Mo de `pkey` sur 1 M, soit
  **150 MB au total pour `perf_positions_1m`**.

## Lecture des résultats

- Q1, Q2, Q3 : sur les gros volumes, le plan avec index montre un
  `Index Scan` / `Bitmap Index Scan` sur l'index GiST, contre un
  `Seq Scan` (parfois `Parallel Seq Scan`) sans index.
- Q4 reste lente même avec l'index : trier par `ST_Distance(...)` oblige
  PostgreSQL à calculer la distance pour **toutes** les lignes avant le tri.
  Le plan le prouve (pas d'`Order By` indexé sur `<->`).
- Sur 10k lignes, PostgreSQL peut choisir le parcours séquentiel même avec
  l'index : le coût estimé est plus bas. Ce n'est pas un échec, et
  `enable_seqscan` n'a pas été désactivé.
- Le parallélisme (`Parallel Seq Scan`) peut améliorer les temps sans index ;
  il est signalé dans la colonne « Plan sans ». La machine a **12 vCPU** et
  `max_parallel_workers_per_gather=2` : c'est pour cela que Q1–Q4 restent sous
  la seconde sans index. Sur une machine plus modeste (ou 10 millions de
  lignes), l'écart serait bien plus visible. Ne pas dire « plusieurs secondes »
  pour tout : c'est vrai pour Q5 (12,7 s à 1 M), pas pour le KNN simple.
- Le gain de Q3 est plus faible à 1 M (138×) qu'à 100 k (453×) : ce n'est pas
  une erreur. Dans le même espace, le rayon de 1 km contient **22 points à
  100 k** contre **266 points à 1 M** : l'index doit renvoyer ~12× plus de
  résultats, donc le temps avec index passe de 0,252 ms à 1,628 ms.
- Q5 utilise 100 points de requête (le brief proposait 1000 « par exemple ») :
  avec 1M de lignes, 1000 points sans index représenteraient ~1,3 milliard
  de tests `ST_DWithin`, soit plusieurs minutes par exécution.

## Graphiques

![Temps sans / avec index, échelle log](temps_log.png)

![Facteur d'accélération](facteur_acceleration.png)

Plan EXPLAIN brut côte à côte (Seq Scan / Index Scan), utile en slide :
[plan_cote_a_cote.md](plan_cote_a_cote.md).

## Limites

- Distance à vol d'oiseau, pas distance routière.
- Les tables `perf_*` sont conservées jusqu'à la présentation : elles seront
  nettoyées seulement sur demande explicite. **Taille réelle : ~99 Mo pour les
  tables seules** (912 ko + 9 096 ko + 89 Mo + `perf_requetes`), **~166 Mo avec
  leurs index**. Prévoir 166 Mo de place, pas 100 Mo.
