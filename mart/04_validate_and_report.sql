-- Сверка зерна витрины и выбора версии SCD-2 на дату остановки.
DO $$
DECLARE
    expected_count integer;
BEGIN
    SELECT count(*) INTO expected_count
    FROM well_measurements.pressure_record AS r
    JOIN well_measurements.well_test AS t USING (test_id)
    WHERE t.observation_ended_at IS NOT NULL AND EXISTS (
        SELECT 1 FROM well_measurements.pressure_reading AS p
        WHERE p.record_id = r.record_id AND p.measured_at >= t.shut_in_at
    );
    IF expected_count = 0 OR expected_count <> (SELECT count(*) FROM measurement_mart.fact_record) THEN
        RAISE EXCEPTION 'Ошибка сверки зерна витрины';
    END IF;
    IF EXISTS (
        SELECT 1 FROM measurement_mart.fact_record AS f
        JOIN measurement_mart.dim_well AS w USING (well_key)
        WHERE NOT (tstzrange(w.valid_from, w.valid_to, '[)') @> f.shut_in_at)
    ) THEN
        RAISE EXCEPTION 'Факт связался с неверной версией скважины';
    END IF;
    IF (SELECT count(DISTINCT w.reporting_group)
        FROM measurement_mart.fact_record AS f JOIN measurement_mart.dim_well AS w USING (well_key)
        WHERE w.field_code='DEMO-03' AND w.well_code='W-017') <> 2 THEN
        RAISE EXCEPTION 'Нет подтверждения двух исторических групп W-017 в фактах';
    END IF;
END;
$$;

SELECT w.field_code, w.well_code, w.reporting_group, min(f.event_date) AS first_day,
       max(f.event_date) AS last_day, count(*) AS records
FROM measurement_mart.fact_record AS f
JOIN measurement_mart.dim_well AS w USING (well_key)
WHERE w.field_code = 'DEMO-03' AND w.well_code = 'W-017'
GROUP BY w.field_code, w.well_code, w.reporting_group
ORDER BY first_day;

SELECT d.month_start, w.reporting_group, count(*) AS pressure_records,
       sum(f.point_count) AS readings, sum(f.suspect_count + f.rejected_count) AS problematic_readings,
       round(100.0 * sum(f.suspect_count + f.rejected_count) / nullif(sum(f.point_count), 0), 3) AS problematic_pct
FROM measurement_mart.fact_record AS f
JOIN measurement_mart.dim_date AS d USING (event_date)
JOIN measurement_mart.dim_well AS w USING (well_key)
GROUP BY d.month_start, w.reporting_group
ORDER BY d.month_start, w.reporting_group;
