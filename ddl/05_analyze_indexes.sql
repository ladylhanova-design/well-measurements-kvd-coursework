-- Сначала выполнить 04_index_candidates.sql.
-- ANALYZE обновляет статистику, по которой PostgreSQL выбирает план.
ANALYZE well_measurements.pressure_reading;

-- EXPLAIN ANALYZE выполняет запрос и показывает план, число строк и время.
-- BUFFERS показывает, сколько блоков было прочитано и найдено в кэше.

-- 1. Замеры всех рядов за две минуты. Проверяем B-tree по времени.
EXPLAIN (ANALYZE, BUFFERS)
SELECT measured_at, pressure_mpa
FROM well_measurements.pressure_reading
WHERE measured_at >= '2025-03-12 08:04+00'
  AND measured_at < '2025-03-12 08:06+00'
ORDER BY measured_at;

-- 2. Сомнительные и отклонённые замеры. Проверяем частичный B-tree.
EXPLAIN (ANALYZE, BUFFERS)
SELECT series_id, measured_at, pressure_mpa
FROM well_measurements.pressure_reading
WHERE quality_status <> 'accepted'
ORDER BY series_id, measured_at;

-- 3. Число замеров за неделю. Смотрим, выберет ли PostgreSQL BRIN или B-tree.
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM well_measurements.pressure_reading
WHERE measured_at >= '2025-03-10 00:00+00'
  AND measured_at < '2025-03-17 00:00+00';
