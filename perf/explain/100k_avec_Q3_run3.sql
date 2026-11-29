EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM perf_positions_100k p WHERE ST_DWithin(p.geom, ST_SetSRID(ST_MakePoint(628083.4, 3715333.1), 32629), 1000);
