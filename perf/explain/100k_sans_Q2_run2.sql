EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id FROM perf_positions_100k p WHERE p.statut = 'libre' ORDER BY p.geom <-> ST_SetSRID(ST_MakePoint(628083.4, 3715333.1), 32629) LIMIT 3;
