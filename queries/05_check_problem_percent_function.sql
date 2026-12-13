-- Пять проблемных из ста, ни одного проблемного, замеров совсем нет.
DO $$
BEGIN
    IF well_measurements.problem_percent(5, 100) IS DISTINCT FROM 5
       OR well_measurements.problem_percent(0, 100) IS DISTINCT FROM 0
       OR well_measurements.problem_percent(0, 0) IS NOT NULL THEN
        RAISE EXCEPTION 'Ошибка расчёта процента проблемных замеров';
    END IF;
END;
$$;

SELECT 'OK' AS problem_percent_test;

SELECT * FROM well_measurements.problem_percent_by_field();

-- Проверяем итоговые количества и месторождение без замеров.
BEGIN;
INSERT INTO well_measurements.field (field_code, field_name)
VALUES ('CHECK-NO-READINGS', 'Проверка без замеров');

DO $$
BEGIN
    IF (SELECT sum(total_count) FROM well_measurements.problem_percent_by_field())
           IS DISTINCT FROM (SELECT count(*) FROM well_measurements.pressure_reading)
       OR (SELECT sum(problem_count) FROM well_measurements.problem_percent_by_field())
           IS DISTINCT FROM (SELECT count(*) FROM well_measurements.pressure_reading WHERE quality_status <> 'accepted')
       OR NOT EXISTS (
           SELECT 1 FROM well_measurements.problem_percent_by_field()
           WHERE field_code = 'CHECK-NO-READINGS'
             AND total_count = 0 AND problem_count = 0 AND problem_percentage IS NULL
       ) THEN
        RAISE EXCEPTION 'Ошибка отчёта по месторождениям';
    END IF;
END;
$$;

SELECT 'OK' AS problem_percent_by_field_test;
ROLLBACK;
