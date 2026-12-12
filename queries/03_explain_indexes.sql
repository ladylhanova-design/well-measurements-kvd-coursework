-- Сравнение на одной временной копии. Рабочие индексы и настройки остаются прежними.
BEGIN;
SET LOCAL TIME ZONE 'UTC';
SET LOCAL jit = off;
SET LOCAL max_parallel_workers_per_gather = 0;

CREATE TEMP TABLE bench_reading ON COMMIT DROP AS
SELECT record_id, measured_at, pressure_mpa, quality_status
FROM well_measurements.pressure_reading
ORDER BY measured_at, record_id;

-- Исходная схема уже имеет уникальный составной ключ ряда. Сохраняем его в базе сравнения.
CREATE UNIQUE INDEX bench_id_time_base_idx ON bench_reading (record_id, measured_at);
ANALYZE bench_reading;

SELECT count(*) AS readings, pg_relation_size('bench_reading') AS table_bytes,
       (SELECT correlation FROM pg_stats
        WHERE tablename = 'bench_reading' AND attname = 'measured_at'
          AND schemaname = (SELECT nspname FROM pg_namespace WHERE oid = pg_my_temp_schema())) AS time_correlation
FROM bench_reading;

SELECT 'btree_before' AS phase;
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT measured_at, pressure_mpa
FROM bench_reading
WHERE measured_at >= TIMESTAMPTZ '2025-03-12 08:04+00'
  AND measured_at < TIMESTAMPTZ '2025-03-12 08:06+00'
ORDER BY measured_at;

CREATE INDEX bench_measured_btree_idx ON bench_reading (measured_at);
SELECT 'btree_after' AS phase, pg_relation_size('bench_measured_btree_idx') AS index_bytes;
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT measured_at, pressure_mpa
FROM bench_reading
WHERE measured_at >= TIMESTAMPTZ '2025-03-12 08:04+00'
  AND measured_at < TIMESTAMPTZ '2025-03-12 08:06+00'
ORDER BY measured_at;
DROP INDEX bench_measured_btree_idx;

SELECT 'partial_before' AS phase;
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT record_id, measured_at, pressure_mpa
FROM bench_reading
WHERE quality_status <> 'accepted'
ORDER BY record_id, measured_at;

CREATE INDEX bench_problem_partial_idx ON bench_reading (record_id, measured_at)
    WHERE quality_status <> 'accepted';
SELECT 'partial_after' AS phase, pg_relation_size('bench_problem_partial_idx') AS index_bytes;
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT record_id, measured_at, pressure_mpa
FROM bench_reading
WHERE quality_status <> 'accepted'
ORDER BY record_id, measured_at;
DROP INDEX bench_problem_partial_idx;

SELECT 'brin_before' AS phase;
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT count(*)
FROM bench_reading
WHERE measured_at >= TIMESTAMPTZ '2025-03-10 00:00+00'
  AND measured_at < TIMESTAMPTZ '2025-03-17 00:00+00';

CREATE INDEX bench_measured_brin_idx ON bench_reading USING brin (measured_at)
    WITH (pages_per_range = 16);
SELECT 'brin_after' AS phase, pg_relation_size('bench_measured_brin_idx') AS index_bytes;
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT count(*)
FROM bench_reading
WHERE measured_at >= TIMESTAMPTZ '2025-03-10 00:00+00'
  AND measured_at < TIMESTAMPTZ '2025-03-17 00:00+00';

ROLLBACK;
