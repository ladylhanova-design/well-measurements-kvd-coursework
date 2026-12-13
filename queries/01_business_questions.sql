SET TIME ZONE 'UTC';

-- 1. Когда исследовали скважину W-017 и сколько рядов получили?
-- Приём: коррелированный подзапрос берёт номер текущего исследования t.test_id.
SELECT t.test_code, t.shut_in_at,
       (SELECT count(*)
        FROM well_measurements.pressure_series s
        WHERE s.test_id = t.test_id) AS series_count
FROM well_measurements.well_test t
JOIN well_measurements.well w USING (well_id)
JOIN well_measurements.field f USING (field_id)
WHERE f.field_code = 'DEMO-03' AND w.well_code = 'W-017'
ORDER BY t.shut_in_at;

-- 2. Как менялось давление после остановки?
-- Приём: оконная функция LAG берёт давление предыдущего принятого замера.
SELECT p.measured_at, p.pressure_mpa,
       p.pressure_mpa - lag(p.pressure_mpa) OVER (ORDER BY p.measured_at) AS change_mpa
FROM well_measurements.well_test t
JOIN well_measurements.pressure_series r USING (test_id)
JOIN well_measurements.pressure_reading p USING (series_id)
WHERE t.test_code = 'TEST-017' AND r.series_code = 'MAIN-01'
  AND p.measured_at >= t.shut_in_at AND p.quality_status = 'accepted'
ORDER BY p.measured_at;

-- 3. Какой дебит был перед остановкой в TEST-018?
-- Приём: CTE сначала выбирает исследование. Основной запрос находит его интервалы.
WITH selected_test AS (
    SELECT test_id, shut_in_at
    FROM well_measurements.well_test
    WHERE test_code = 'TEST-018'
)
SELECT r.interval_started_at, r.interval_ended_at, r.liquid_rate_m3_day
FROM well_measurements.rate_interval r
JOIN selected_test t USING (test_id)
WHERE r.interval_ended_at <= t.shut_in_at
ORDER BY r.interval_started_at;

-- 4. Какова доля проблемных замеров на каждом месторождении?
-- Приём: вызов табличной функции. Внутри неё GROUP BY и COUNT.
SELECT *
FROM well_measurements.problem_percent_by_field()
ORDER BY problem_percentage DESC NULLS LAST, field_code;

-- 5. Какие оценки пластового давления получили при повторном анализе?
-- Приём: JOIN связывает результаты с рядом. ORDER BY показывает порядок расчётов.
SELECT i.interpreted_at, i.window_started_at, i.window_ended_at, i.reservoir_pressure_mpa
FROM well_measurements.well_test t
JOIN well_measurements.pressure_series r USING (test_id)
JOIN well_measurements.interpretation i USING (series_id)
WHERE t.test_code = 'TEST-017' AND r.series_code = 'MAIN-01'
ORDER BY i.interpreted_at, i.interpretation_id;
