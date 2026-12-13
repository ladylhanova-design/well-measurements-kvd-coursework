BEGIN;

-- Разрешаем только одну загрузку фактов за раз.
LOCK TABLE measurement_mart.fact_record IN SHARE ROW EXCLUSIVE MODE;

CREATE TEMP TABLE staged_fact ON COMMIT DROP AS
WITH series_totals AS (
    -- Считаем замеры каждого ряда от остановки до конца наблюдения.
    SELECT s.series_id, s.series_code, s.gauge_id,
           t.test_code, t.well_id, t.shut_in_at,
           count(*) AS point_count,
           count(*) FILTER (WHERE p.quality_status = 'accepted') AS accepted_count,
           count(*) FILTER (WHERE p.quality_status = 'suspect') AS suspect_count,
           count(*) FILTER (WHERE p.quality_status = 'rejected') AS rejected_count,
           min(p.measured_at) FILTER (WHERE p.quality_status = 'accepted') AS first_time,
           max(p.measured_at) FILTER (WHERE p.quality_status = 'accepted') AS last_time
    FROM well_measurements.pressure_series AS s
    JOIN well_measurements.well_test AS t USING (test_id)
    JOIN well_measurements.pressure_reading AS p USING (series_id)
    WHERE p.measured_at BETWEEN t.shut_in_at AND t.observation_ended_at
    GROUP BY s.series_id, t.test_id
)
SELECT s.series_id AS source_series_id,
       w.well_key, (s.shut_in_at AT TIME ZONE 'UTC')::date AS event_date,
       s.gauge_id, s.shut_in_at, s.test_code, s.series_code,
       s.point_count, s.accepted_count, s.suspect_count, s.rejected_count,
       first_point.pressure_mpa AS first_accepted_mpa,
       last_point.pressure_mpa AS last_accepted_mpa
FROM series_totals AS s
-- SCD-2. Берём версию скважины, которая действовала на момент остановки.
LEFT JOIN measurement_mart.dim_well AS w
    ON w.source_well_id = s.well_id
   AND s.shut_in_at >= w.valid_from
   AND (w.valid_to IS NULL OR s.shut_in_at < w.valid_to)
-- По ряду и найденному времени берём давление первой и последней точки.
LEFT JOIN well_measurements.pressure_reading AS first_point
    ON first_point.series_id = s.series_id AND first_point.measured_at = s.first_time
LEFT JOIN well_measurements.pressure_reading AS last_point
    ON last_point.series_id = s.series_id AND last_point.measured_at = s.last_time;

-- Добавляем новые итоги, обновляем существующие. Ключи проверяет сама таблица.
INSERT INTO measurement_mart.fact_record (
    source_series_id, well_key, event_date, gauge_id, shut_in_at, test_code, series_code,
    point_count, accepted_count, suspect_count, rejected_count, first_accepted_mpa, last_accepted_mpa
)
SELECT source_series_id, well_key, event_date, gauge_id, shut_in_at, test_code, series_code,
       point_count, accepted_count, suspect_count, rejected_count, first_accepted_mpa, last_accepted_mpa
FROM staged_fact
ON CONFLICT (source_series_id) DO UPDATE SET
    well_key = excluded.well_key, event_date = excluded.event_date, gauge_id = excluded.gauge_id,
    shut_in_at = excluded.shut_in_at, test_code = excluded.test_code, series_code = excluded.series_code,
    point_count = excluded.point_count, accepted_count = excluded.accepted_count,
    suspect_count = excluded.suspect_count, rejected_count = excluded.rejected_count,
    first_accepted_mpa = excluded.first_accepted_mpa, last_accepted_mpa = excluded.last_accepted_mpa;

-- Удаляем устаревшие итоги только из витрины.
DELETE FROM measurement_mart.fact_record AS f
WHERE NOT EXISTS (SELECT 1 FROM staged_fact AS s WHERE s.source_series_id = f.source_series_id);

COMMIT;
