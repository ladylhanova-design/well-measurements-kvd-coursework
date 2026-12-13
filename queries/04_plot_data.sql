-- Выгрузка двух сценариев для scripts/plot.py. Все времена относительно остановки.
WITH points AS (
    SELECT t.test_code, extract(epoch FROM p.measured_at - t.shut_in_at) AS from_s,
           p.pressure_mpa, p.quality_status
    FROM well_measurements.well_test AS t
    JOIN well_measurements.pressure_series AS r USING (test_id)
    JOIN well_measurements.pressure_reading AS p USING (series_id)
    WHERE t.test_code = 'TEST-017' AND r.series_code = 'MAIN-01'
), rates AS (
    SELECT t.test_code, extract(epoch FROM r.interval_started_at - t.shut_in_at) AS from_s,
           extract(epoch FROM r.interval_ended_at - t.shut_in_at) AS to_s, r.liquid_rate_m3_day
    FROM well_measurements.well_test AS t
    JOIN well_measurements.rate_interval AS r USING (test_id)
    WHERE t.test_code IN ('TEST-017', 'TEST-018')
)
SELECT 'pressure' AS series, test_code, from_s, NULL::numeric AS to_s, pressure_mpa,
       quality_status, NULL::numeric AS liquid_rate_m3_day
FROM points
UNION ALL
SELECT 'rate', test_code, from_s, to_s, NULL, NULL, liquid_rate_m3_day
FROM rates
ORDER BY series, test_code, from_s;
