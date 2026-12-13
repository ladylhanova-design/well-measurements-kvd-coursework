-- Учебные данные КВД. Месторождения, приборы и значения синтетические.
BEGIN;
SET LOCAL TIME ZONE 'UTC';

CREATE TEMP TABLE demo_well ON COMMIT DROP AS
SELECT n AS well_no, 'W-' || lpad(n::text, 3, '0') AS well_code,
       'DEMO-' || lpad(((n - 1) / 6 + 1)::text, 2, '0') AS field_code
FROM generate_series(1, 24) AS n;

INSERT INTO well_measurements.field (field_code, field_name)
VALUES ('DEMO-01', 'Кедровое'),
       ('DEMO-02', 'Приозёрное'),
       ('DEMO-03', 'Верхнереченское'),
       ('DEMO-04', 'Южно-Сосновое')
ON CONFLICT (field_code) DO NOTHING;

INSERT INTO well_measurements.well (field_id, well_code)
SELECT f.field_id, w.well_code
FROM demo_well AS w
JOIN well_measurements.field AS f USING (field_code)
ON CONFLICT (field_id, well_code) DO NOTHING;

INSERT INTO well_measurements.gauge (manufacturer, model, serial_number)
SELECT 'Учебприбор', 'Q-100', 'DEMO-G-' || lpad(n::text, 2, '0')
FROM generate_series(1, 12) AS n
ON CONFLICT (manufacturer, model, serial_number) DO NOTHING;

CREATE TEMP TABLE demo_test ON COMMIT DROP AS
WITH scheduled AS (
    SELECT w.well_id, d.well_no, cycle AS visit_no,
           (cycle - 1) * 24 + d.well_no AS test_no
    FROM demo_well AS d
    JOIN well_measurements.field AS f USING (field_code)
    JOIN well_measurements.well AS w
      ON w.field_id = f.field_id AND w.well_code = d.well_code
    CROSS JOIN generate_series(1, 12) AS cycle
)
SELECT *, 'TEST-' || lpad(test_no::text, 3, '0') AS test_code,
       TIMESTAMPTZ '2025-03-12 08:00:00+00' + (test_no - 17) * INTERVAL '2 days' AS shut_in_at,
       -- У каждой скважины свой характерный дебит, у каждого визита небольшое отклонение.
       24 + mod(well_no * 13, 61) + mod(visit_no * 17 + well_no, 21) / 10.0 - 1 AS rate_before,
       15 + mod(well_no, 10) * 0.45 - (visit_no - 1) * 0.05 AS reference_pressure
FROM scheduled;

INSERT INTO well_measurements.well_test
    (well_id, test_code, observation_started_at, shut_in_at, observation_ended_at)
SELECT well_id, test_code, shut_in_at - INTERVAL '15 min', shut_in_at,
       shut_in_at + INTERVAL '4 hours'
FROM demo_test
ON CONFLICT (test_code) DO NOTHING;

CREATE TEMP TABLE demo_test_source ON COMMIT DROP AS
SELECT d.*, t.test_id
FROM demo_test AS d
JOIN well_measurements.well_test AS t USING (well_id, test_code, shut_in_at);

INSERT INTO well_measurements.rate_interval
    (test_id, interval_started_at, interval_ended_at, liquid_rate_m3_day)
SELECT t.test_id, i.start_at, i.end_at, i.rate
FROM demo_test_source AS t
CROSS JOIN LATERAL (
    VALUES
      (t.shut_in_at - INTERVAL '6 hours', t.shut_in_at - INTERVAL '2 hours',
       t.rate_before + (mod(t.test_no * 11, 25) - 12) / 5.0),
      (t.shut_in_at - INTERVAL '2 hours' + CASE WHEN t.test_no % 9 = 0 THEN INTERVAL '10 min' ELSE INTERVAL '0 min' END,
       t.shut_in_at, t.rate_before)
) AS i(start_at, end_at, rate)
ON CONFLICT (test_id, interval_started_at) DO NOTHING;

CREATE TEMP TABLE demo_record ON COMMIT DROP AS
SELECT t.*, r.series_code, r.depth_m, r.bias_mpa, g.gauge_id
FROM demo_test_source AS t
CROSS JOIN LATERAL (
    VALUES ('MAIN-01', mod(t.test_no - 1, 12) + 1, 1850 + t.well_no * 11, 0.00),
           ('BACKUP-01', mod(t.test_no + 4, 12) + 1, 1850 + t.well_no * 11 + 3, 0.025)
) AS r(series_code, gauge_no, depth_m, bias_mpa)
JOIN well_measurements.gauge AS g ON g.manufacturer = 'Учебприбор' AND g.model = 'Q-100'
    AND g.serial_number = 'DEMO-G-' || lpad(r.gauge_no::text, 2, '0')
WHERE r.series_code = 'MAIN-01' OR t.test_no % 4 = 0 OR t.test_no = 17;

INSERT INTO well_measurements.pressure_series
    (test_id, gauge_id, series_code, gauge_depth_m)
SELECT test_id, gauge_id, series_code, depth_m
FROM demo_record
ON CONFLICT (test_id, series_code) DO NOTHING;

-- В начале восстановления давление меняется быстрее, поэтому точки записываем чаще.
-- Больший дебит даёт большее начальное снижение давления. Скорость восстановления
-- различается между скважинами. Небольшой разброс и редкие сбои имитируют запись прибора.
WITH sample_grid AS (
     SELECT s FROM (VALUES (-600),(-60)) AS before_stop(s)
     UNION ALL SELECT generate_series(0,120,2)
     UNION ALL SELECT generate_series(125,900,5)
     UNION ALL SELECT generate_series(930,3600,30)
     UNION ALL SELECT generate_series(3720,14400,120)
), samples AS (
    SELECT r.series_id, d.shut_in_at + s.s * INTERVAL '1 second' AS measured_at,
           d.reference_pressure + d.bias_mpa
           - (1.20 + d.rate_before * 0.060)
             / power(1.0 + greatest(s.s, 0) / (40.0 + mod(d.well_no, 9) * 14), 0.43)
           + CASE WHEN s.s < 0 THEN -s.s * 0.00004 ELSE 0 END
           + (mod(d.test_no * 19 + s.s + 600, 17) - 8) * 0.0006
           + CASE
               WHEN s.s = 20 AND d.test_no % 17 = 0 AND d.series_code = 'MAIN-01' THEN 0.85
               WHEN s.s = 76 AND d.test_no % 6 = 0 THEN -0.75
               ELSE 0
             END AS pressure_mpa,
           CASE
               WHEN s.s = 20 AND d.test_no % 17 = 0 AND d.series_code = 'MAIN-01' THEN 'suspect'
               WHEN s.s = 76 AND d.test_no % 6 = 0 THEN 'rejected'
               ELSE 'accepted'
           END AS quality_status
    FROM demo_record AS d
    JOIN well_measurements.pressure_series AS r USING (test_id, series_code)
    CROSS JOIN sample_grid AS s
    WHERE NOT (d.series_code = 'BACKUP-01' AND d.test_no % 5 = 0 AND s.s BETWEEN 300 AND 420)
)
INSERT INTO well_measurements.pressure_reading (series_id, measured_at, pressure_mpa, quality_status)
SELECT series_id, measured_at, round(pressure_mpa, 4), quality_status
FROM samples
ORDER BY measured_at, series_id
ON CONFLICT (series_id, measured_at) DO NOTHING;

-- Учебные оценки из условных отчётов. В части отчётов указано только давление.
-- Для повторной загрузки каждый учебный результат получает стабильный UUID.
INSERT INTO well_measurements.interpretation
    (interpretation_id, series_id, window_started_at, window_ended_at,
     interpreted_at, reservoir_pressure_mpa, permeability_md, skin_factor)
SELECT md5(d.test_code || '/' || d.series_code || '/interpretation/' || calc.demo_order)::uuid,
       r.series_id, d.shut_in_at + calc.start_delay, d.shut_in_at + INTERVAL '4 hours',
       d.shut_in_at + INTERVAL '1 day' + calc.demo_order * INTERVAL '1 hour',
       d.reference_pressure + calc.pressure_shift,
       CASE WHEN d.test_no % 5 <> 0 THEN 18 + d.well_no * 0.9 + calc.demo_order END,
       CASE WHEN d.test_no % 5 <> 0 THEN -0.5 + (d.test_no % 11) * 0.25 END
FROM demo_record AS d
JOIN well_measurements.pressure_series AS r USING (test_id, series_code)
CROSS JOIN (
    VALUES (1, INTERVAL '12 min', 0.00),
           (2, INTERVAL '20 min', -0.08)
) AS calc(demo_order, start_delay, pressure_shift)
WHERE d.series_code = 'MAIN-01' AND (calc.demo_order = 1 OR d.test_no % 17 = 0)
ON CONFLICT (interpretation_id) DO NOTHING;

COMMIT;

ANALYZE well_measurements.pressure_reading;
ANALYZE well_measurements.pressure_series;
ANALYZE well_measurements.well_test;
