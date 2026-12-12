BEGIN;

INSERT INTO measurement_mart.dim_date (event_date, month_start)
SELECT DISTINCT d.event_date, date_trunc('month', d.event_date::timestamp)::date
FROM well_measurements.well_test AS t
CROSS JOIN LATERAL (VALUES ((t.shut_in_at AT TIME ZONE 'UTC')::date)) AS d(event_date)
ON CONFLICT (event_date) DO NOTHING;

INSERT INTO measurement_mart.dim_gauge (gauge_id, manufacturer, model, serial_number)
SELECT gauge_id, manufacturer, model, serial_number FROM well_measurements.gauge
ON CONFLICT (gauge_id) DO UPDATE SET
    manufacturer = excluded.manufacturer, model = excluded.model, serial_number = excluded.serial_number;

INSERT INTO measurement_mart.dim_well (source_well_id, field_code, well_code, reporting_group, valid_from)
SELECT w.well_id, f.field_code, w.well_code, 'Группа A', '-infinity'::timestamptz
FROM well_measurements.well AS w
JOIN well_measurements.field AS f USING (field_id)
ON CONFLICT (source_well_id, valid_from) DO NOTHING;

-- Учебное событие SCD-2: с указанного момента скважину учитывают в другой группе.
-- Повторный запуск не переписывает и не удваивает версию.
WITH change AS (
    SELECT source_well_id, TIMESTAMPTZ '2025-08-01 00:00+00' AS effective_at
    FROM measurement_mart.dim_well
    WHERE field_code = 'DEMO-03' AND well_code = 'W-017'
      AND valid_to IS NULL AND reporting_group = 'Группа A'
), closed AS (
    UPDATE measurement_mart.dim_well AS w
    SET valid_to = c.effective_at
    FROM change AS c
    WHERE w.source_well_id = c.source_well_id AND w.valid_to IS NULL
      AND w.valid_from < c.effective_at
    RETURNING w.source_well_id, w.field_code, w.well_code, w.valid_to
)
INSERT INTO measurement_mart.dim_well (source_well_id, field_code, well_code, reporting_group, valid_from)
SELECT source_well_id, field_code, well_code, 'Группа B', valid_to FROM closed;

COMMIT;
