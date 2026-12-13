INSERT INTO measurement_mart.dim_date (event_date, month_start)
SELECT DISTINCT (t.shut_in_at AT TIME ZONE 'UTC')::date,
       date_trunc('month', t.shut_in_at AT TIME ZONE 'UTC')::date
FROM well_measurements.well_test AS t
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

-- SCD-2. Закрываем старую версию в день перевода скважины.
UPDATE measurement_mart.dim_well
SET valid_to = '2025-08-01 00:00+00'
WHERE field_code = 'DEMO-03' AND well_code = 'W-017'
  AND reporting_group = 'Группа A' AND valid_to IS NULL
  AND valid_from < '2025-08-01 00:00+00';

-- Создаём новую версию. Её начало равно концу старой.
INSERT INTO measurement_mart.dim_well (source_well_id, field_code, well_code, reporting_group, valid_from)
SELECT source_well_id, field_code, well_code, 'Группа B', valid_to
FROM measurement_mart.dim_well
WHERE field_code = 'DEMO-03' AND well_code = 'W-017'
  AND reporting_group = 'Группа A' AND valid_to = '2025-08-01 00:00+00'
ON CONFLICT (source_well_id, valid_from) DO NOTHING;
