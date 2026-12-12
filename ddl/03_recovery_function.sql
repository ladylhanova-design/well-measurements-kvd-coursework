CREATE OR REPLACE FUNCTION well_measurements.recovery_percent(
    start_pressure_mpa numeric,
    observed_pressure_mpa numeric,
    reference_pressure_mpa numeric
)
RETURNS numeric
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM unnest(ARRAY[start_pressure_mpa, observed_pressure_mpa, reference_pressure_mpa]) AS input(value)
        WHERE value IS NULL OR value <= 0
           OR value IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    ) THEN
        RETURN NULL;
    END IF;

    IF reference_pressure_mpa <= start_pressure_mpa THEN
        RETURN NULL;
    END IF;

    RETURN round(
        100 * (observed_pressure_mpa - start_pressure_mpa)
        / (reference_pressure_mpa - start_pressure_mpa), 2
    );
END;
$$;

COMMENT ON FUNCTION well_measurements.recovery_percent(numeric, numeric, numeric) IS
    'Изменение давления относительно выбранного стартового уровня в процентах от разности между опорным и стартовым давлениями. Это диагностический показатель, опорное давление задаётся извне.';
