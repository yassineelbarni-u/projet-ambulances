EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM perf_requetes q JOIN perf_positions_100k p ON ST_DWithin(p.geom, q.geom, 1000);
