
-- Попроще
CREATE OR REPLACE FUNCTION well_measurements.problem_percent(
    problem_count NUMERIC,
    total_count NUMERIC
)
RETURNS NUMERIC
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    IF total_count = 0 THEN
        RETURN NULL;
    END IF;

    RETURN 100 * problem_count / total_count;
END;
$$;

COMMENT ON FUNCTION well_measurements.problem_percent(NUMERIC, NUMERIC) IS
    'Процент проблемных замеров. При отсутствии замеров возвращает NULL.';





--Более сложная
CREATE OR REPLACE FUNCTION well_measurements.problem_percent_by_field()
RETURNS TABLE (
    field_code VARCHAR,
    field_name TEXT,
    total_count BIGINT,
    problem_count BIGINT,
    problem_percentage NUMERIC
)
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    RETURN QUERY
    SELECT f.field_code, f.field_name,
           count(p.reading_id),
           count(p.reading_id) FILTER (WHERE p.quality_status <> 'accepted'),
           round(well_measurements.problem_percent(
               count(p.reading_id) FILTER (WHERE p.quality_status <> 'accepted'),
               count(p.reading_id)
           ), 3)
    FROM well_measurements.field AS f
    LEFT JOIN well_measurements.well AS w ON w.field_id = f.field_id
    LEFT JOIN well_measurements.well_test AS t ON t.well_id = w.well_id
    LEFT JOIN well_measurements.pressure_series AS s ON s.test_id = t.test_id
    LEFT JOIN well_measurements.pressure_reading AS p ON p.series_id = s.series_id
    GROUP BY f.field_code, f.field_name
    ORDER BY f.field_code;
END;
$$;

COMMENT ON FUNCTION well_measurements.problem_percent_by_field() IS
    'Все и проблемные замеры по месторождениям. Если замеров нет, процент равен NULL.';
