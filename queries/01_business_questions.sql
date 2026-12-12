SET TIME ZONE 'UTC';

-- 1. Когда проводились исследования выбранной скважины, сколько рядов и замеров у них есть?
WITH per_record AS (
    SELECT r.record_id, r.test_id, count(p.reading_id) AS reading_count
    FROM well_measurements.pressure_record AS r
    LEFT JOIN well_measurements.pressure_reading AS p USING (record_id)
    GROUP BY r.record_id, r.test_id
)
SELECT f.field_code, w.well_code, t.test_code, t.shut_in_at, t.observation_ended_at,
       count(r.record_id) AS records, coalesce(sum(r.reading_count), 0) AS readings
FROM well_measurements.field AS f
JOIN well_measurements.well AS w USING (field_id)
JOIN well_measurements.well_test AS t USING (well_id)
LEFT JOIN per_record AS r USING (test_id)
WHERE f.field_code = 'DEMO-03' AND w.well_code = 'W-017'
GROUP BY f.field_code, w.well_code, t.test_code, t.shut_in_at, t.observation_ended_at
ORDER BY t.shut_in_at;

-- 2. Как изменилось давление после остановки по выбранному ряду?
WITH accepted_points AS (
    SELECT p.measured_at, p.pressure_mpa,
           extract(epoch FROM p.measured_at - t.shut_in_at) AS elapsed_s
    FROM well_measurements.well_test AS t
    JOIN well_measurements.pressure_record AS r USING (test_id)
    JOIN well_measurements.pressure_reading AS p USING (record_id)
    WHERE t.test_code = 'TEST-017' AND r.record_code = 'MAIN-01'
      AND p.quality_status = 'accepted' AND p.measured_at >= t.shut_in_at
)
SELECT measured_at, elapsed_s, pressure_mpa,
       pressure_mpa - lag(pressure_mpa) OVER readings AS delta_pressure_mpa,
       elapsed_s - lag(elapsed_s) OVER readings AS seconds_between_points
FROM accepted_points
WINDOW readings AS (ORDER BY measured_at)
ORDER BY measured_at;

-- 3. Известен ли дебит на всём шестичасовом окне перед остановкой?
WITH target AS (
    SELECT test_id, shut_in_at, shut_in_at - INTERVAL '6 hours' AS history_start
    FROM well_measurements.well_test WHERE test_code = 'TEST-018'
), intervals AS (
    SELECT greatest(r.interval_started_at, t.history_start) AS start_at,
           least(r.interval_ended_at, t.shut_in_at) AS end_at, r.liquid_rate_m3_day
    FROM target AS t
    JOIN well_measurements.rate_interval AS r USING (test_id)
    WHERE r.interval_started_at < t.shut_in_at AND r.interval_ended_at > t.history_start
), endpoints AS (
    SELECT start_at, end_at FROM intervals
    UNION ALL SELECT history_start, history_start FROM target
    UNION ALL SELECT shut_in_at, shut_in_at FROM target
), adjacent AS (
    SELECT end_at, lead(start_at) OVER (ORDER BY start_at, end_at) AS next_start
    FROM endpoints
)
SELECT start_at, end_at, 'известен' AS coverage, liquid_rate_m3_day FROM intervals
UNION ALL
SELECT end_at, next_start, 'пробел', NULL FROM adjacent WHERE next_start > end_at
ORDER BY start_at;

-- 4. У каких рядов доля проблемных точек выше, чем у того же прибора в других исследованиях?
WITH quality AS (
    SELECT t.test_id, t.test_code, r.record_code, r.gauge_id,
           count(*) AS point_count,
           count(*) FILTER (WHERE p.quality_status <> 'accepted') AS problematic_count
    FROM well_measurements.well_test AS t
    JOIN well_measurements.pressure_record AS r USING (test_id)
    JOIN well_measurements.pressure_reading AS p USING (record_id)
    WHERE p.measured_at >= t.shut_in_at
    GROUP BY t.test_id, t.test_code, r.record_code, r.gauge_id
), comparison AS (
    SELECT q.*, q.problematic_count::numeric / nullif(q.point_count, 0) AS own_fraction,
           (
               SELECT sum(other.problematic_count) / nullif(sum(other.point_count), 0)
               FROM quality AS other
               WHERE other.gauge_id = q.gauge_id AND other.test_id <> q.test_id
           ) AS other_fraction
    FROM quality AS q
)
SELECT c.test_code, c.record_code, g.serial_number, c.point_count, c.problematic_count,
       round(100 * c.own_fraction, 3) AS own_percent,
       round(100 * c.other_fraction, 3) AS other_tests_percent
FROM comparison AS c
JOIN well_measurements.gauge AS g USING (gauge_id)
WHERE c.own_fraction > c.other_fraction
ORDER BY c.own_fraction - c.other_fraction DESC, c.test_code, c.record_code;

-- 5. Как изменились сохранённые оценки при повторной интерпретации одного ряда?
SELECT t.test_code, r.record_code, i.version_no, i.method_name,
       i.window_started_at, i.window_ended_at, i.reservoir_pressure_mpa,
       i.reservoir_pressure_mpa - lag(i.reservoir_pressure_mpa) OVER versions AS delta_estimate_mpa,
       i.permeability_md, i.skin_factor
FROM well_measurements.well_test AS t
JOIN well_measurements.pressure_record AS r USING (test_id)
JOIN well_measurements.interpretation AS i USING (record_id)
WHERE t.test_code = 'TEST-017' AND r.record_code = 'MAIN-01'
WINDOW versions AS (PARTITION BY r.record_id ORDER BY i.version_no)
ORDER BY i.version_no;
