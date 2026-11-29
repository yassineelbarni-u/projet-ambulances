# Preuve visuelle : plans EXPLAIN bruts côte à côte

Q1 (KNN 3 plus proches) sur `perf_positions_1m`, médiane de la 2ᵉ exécution.
Plans extraits tels quels de `explain/1m_sans_Q1_run2.txt` et
`explain/1m_avec_Q1_run2.txt` (seuls les chevrons `<` et `>` sont échappés
pour l'affichage HTML ; aucun plan n'a été modifié).

<table>
<tr>
<th>Sans index — Parallel Seq Scan (218,313 ms)</th>
<th>Avec GiST — Index Scan (0,244 ms)</th>
</tr>
<tr>
<td><pre>
 Limit  (cost=282332.91..282333.26 rows=3 width=16) (actual time=194.822..200.694 rows=3 loops=1)
   Buffers: shared hit=11438
   -&gt;  Gather Merge  (cost=282332.91..379562.00 rows=833334 width=16) (actual time=191.854..197.724 rows=3 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         Buffers: shared hit=11438
         -&gt;  Sort  (cost=281332.88..282374.55 rows=416667 width=16) (actual time=170.852..170.853 rows=2 loops=3)
               Sort Key: ((geom &lt;-&gt; '0101000020757F0000CDCCCCCCE62A2341CDCCCC8C82584C41'::geometry))
               Sort Method: top-N heapsort  Memory: 25kB
               Buffers: shared hit=11438
               Worker 0:  Sort Method: top-N heapsort  Memory: 25kB
               Worker 1:  Sort Method: top-N heapsort  Memory: 25kB
               -&gt;  Parallel Seq Scan on perf_positions_1m p  (cost=0.00..275947.54 rows=416667 width=16) (actual time=2.124..129.431 rows=333333 loops=3)
                     Buffers: shared hit=11364
 Planning:
   Buffers: shared hit=110
 Planning Time: 9.532 ms
 JIT:
   Functions: 7
   Options: Inlining false, Optimization false, Expressions true, Deforming true
   Timing: Generation 0.659 ms (Deform 0.294 ms), Inlining 0.000 ms, Optimization 0.588 ms, Emission 8.652 ms, Total 9.899 ms
 Execution Time: 218.313 ms
</pre></td>
<td><pre>
 Limit  (cost=0.29..2.41 rows=3 width=16) (actual time=0.190..0.203 rows=3 loops=1)
   Buffers: shared hit=31
   -&gt;  Index Scan using idx_perf_positions_1m_geom on perf_positions_1m p  (cost=0.29..708180.29 rows=1000000 width=16) (actual time=0.190..0.202 rows=3 loops=1)
         Order By: (geom &lt;-&gt; '0101000020757F0000CDCCCCCCE62A2341CDCCCC8C82584C41'::geometry)
         Buffers: shared hit=31
 Planning:
   Buffers: shared hit=131
 Planning Time: 8.335 ms
 Execution Time: 0.244 ms
</pre></td>
</tr>
</table>

## Ce que le jury doit lire

- **Sans index** : `Parallel Seq Scan`, `Workers Launched: 2` (12 vCPU disponibles,
  `max_parallel_workers_per_gather=2`) ; PostgreSQL lit les 1 000 000 de lignes,
  trie les distances, puis ne garde que 3 lignes → 218 ms.
- **Avec GiST** : `Index Scan`, `Order By: (geom <-> point)`, seulement 31 buffers
  touchés au lieu de 11 438 → 0,244 ms.
- Le gain vient de l'**ordre fourni directement par l'index**, pas d'un tri.

Pour la jointure Q5, voir aussi `explain/1m_sans_Q5_run2.txt` (`Parallel Seq Scan`)
et `explain/1m_avec_Q5_run2.txt` (`Index Scan`) : 12 723 ms contre 61,707 ms.
