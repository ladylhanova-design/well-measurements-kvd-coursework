-- Учебный импорт двух записей манометра. Скрипт не изменяет рабочие таблицы.
BEGIN;

CREATE TEMP TABLE norm_raw (
    record_uuid UUID PRIMARY KEY, test_code TEXT NOT NULL, shut_in_at TIMESTAMPTZ NOT NULL,
    field_code TEXT NOT NULL, field_name TEXT NOT NULL, well_code TEXT NOT NULL,
    gauge_code TEXT NOT NULL, gauge_model TEXT NOT NULL, depth_m NUMERIC NOT NULL,
    samples JSONB NOT NULL
) ON COMMIT DROP;

INSERT INTO norm_raw VALUES
('00000000-0000-4000-8000-000000000001', 'NORM-T01', '2025-03-12 08:00+00',
 'NORM-F01', 'Учебное', 'W-17', 'M-204', 'Q-100', 2150,
 '[{"at":"2025-03-12T08:00:10Z","p":12.40},{"at":"2025-03-12T08:05:00Z","p":12.90}]'),
('00000000-0000-4000-8000-000000000002', 'NORM-T01', '2025-03-12 08:00+00',
 'NORM-F01', 'Учебное', 'W-17', 'M-204', 'Q-100', 2153,
 '[{"at":"2025-03-12T08:00:10Z","p":12.43},{"at":"2025-03-12T08:05:00Z","p":12.93}]');

-- 1НФ: отдельная строка для точки, составной ключ (ряд, время).
CREATE TEMP TABLE norm_1 (
    record_uuid UUID NOT NULL, measured_at TIMESTAMPTZ NOT NULL, pressure_mpa NUMERIC NOT NULL,
    test_code TEXT NOT NULL, shut_in_at TIMESTAMPTZ NOT NULL, field_code TEXT NOT NULL,
    field_name TEXT NOT NULL, well_code TEXT NOT NULL, gauge_code TEXT NOT NULL,
    gauge_model TEXT NOT NULL, depth_m NUMERIC NOT NULL, PRIMARY KEY (record_uuid, measured_at)
) ON COMMIT DROP;
INSERT INTO norm_1
SELECT r.record_uuid, (s.point->>'at')::timestamptz, (s.point->>'p')::numeric,
       r.test_code, r.shut_in_at, r.field_code, r.field_name, r.well_code, r.gauge_code, r.gauge_model, r.depth_m
FROM norm_raw AS r CROSS JOIN LATERAL jsonb_array_elements(r.samples) AS s(point);

-- Аномалия вставки: справочный объект нельзя добавить без фиктивного отсчёта.
DO $$
BEGIN
    BEGIN
        INSERT INTO norm_1 (field_code, field_name) VALUES ('NORM-F02', 'Новое поле');
        RAISE EXCEPTION 'Не удалось продемонстрировать аномалию вставки';
    EXCEPTION WHEN not_null_violation THEN
        RAISE NOTICE '1НФ: справочник нельзя пополнить отдельно от отсчёта';
    END;
END;
$$;

-- Аномалии обновления и удаления показаны на копии, откат сохраняет пример.
SAVEPOINT anomaly_demo;
UPDATE norm_1 SET field_name = 'Переименовано'
WHERE record_uuid = '00000000-0000-4000-8000-000000000001';
SELECT field_code, count(DISTINCT field_name) AS conflicting_names_after_partial_update
FROM norm_1 GROUP BY field_code;
DELETE FROM norm_1 WHERE test_code = 'NORM-T01';
SELECT count(DISTINCT test_code) AS tests_left_after_deleting_measurements FROM norm_1;
ROLLBACK TO SAVEPOINT anomaly_demo;
RELEASE SAVEPOINT anomaly_demo;

-- 2НФ: свойства ряда зависят от record_uuid, а давление — от всего ключа точки.
CREATE TEMP TABLE norm_2_record ON COMMIT DROP AS
SELECT DISTINCT record_uuid, test_code, shut_in_at, field_code, field_name,
       well_code, gauge_code, gauge_model, depth_m
FROM norm_1;
ALTER TABLE norm_2_record ADD PRIMARY KEY (record_uuid);
CREATE TEMP TABLE norm_2_reading ON COMMIT DROP AS
SELECT record_uuid, measured_at, pressure_mpa FROM norm_1;
ALTER TABLE norm_2_reading ADD PRIMARY KEY (record_uuid, measured_at),
    ADD FOREIGN KEY (record_uuid) REFERENCES norm_2_record (record_uuid);

-- 3НФ: test_code -> скважина и время остановки,
-- (field_code, well_code) -> скважина, field_code -> field_name, gauge_code -> gauge_model.
CREATE TEMP TABLE norm_3_field ON COMMIT DROP AS SELECT DISTINCT field_code, field_name FROM norm_2_record;
ALTER TABLE norm_3_field ADD PRIMARY KEY (field_code);
CREATE TEMP TABLE norm_3_well ON COMMIT DROP AS SELECT DISTINCT field_code, well_code FROM norm_2_record;
ALTER TABLE norm_3_well ADD PRIMARY KEY (field_code, well_code),
    ADD FOREIGN KEY (field_code) REFERENCES norm_3_field (field_code);
CREATE TEMP TABLE norm_3_test ON COMMIT DROP AS
SELECT DISTINCT test_code, shut_in_at, field_code, well_code FROM norm_2_record;
ALTER TABLE norm_3_test ADD PRIMARY KEY (test_code),
    ADD FOREIGN KEY (field_code, well_code) REFERENCES norm_3_well (field_code, well_code);
CREATE TEMP TABLE norm_3_gauge ON COMMIT DROP AS SELECT DISTINCT gauge_code, gauge_model FROM norm_2_record;
ALTER TABLE norm_3_gauge ADD PRIMARY KEY (gauge_code);
CREATE TEMP TABLE norm_3_record ON COMMIT DROP AS
SELECT record_uuid, test_code, gauge_code, depth_m FROM norm_2_record;
ALTER TABLE norm_3_record ADD PRIMARY KEY (record_uuid),
    ADD FOREIGN KEY (test_code) REFERENCES norm_3_test (test_code),
    ADD FOREIGN KEY (gauge_code) REFERENCES norm_3_gauge (gauge_code);
CREATE TEMP TABLE norm_3_reading ON COMMIT DROP AS SELECT * FROM norm_2_reading;
ALTER TABLE norm_3_reading ADD PRIMARY KEY (record_uuid, measured_at),
    ADD FOREIGN KEY (record_uuid) REFERENCES norm_3_record (record_uuid);

-- Сборка исходных фактов и указанных в них справочных атрибутов без потерь.
CREATE TEMP VIEW norm_rebuilt AS
SELECT p.record_uuid, p.measured_at, p.pressure_mpa, t.test_code, t.shut_in_at,
       f.field_code, f.field_name, w.well_code, g.gauge_code, g.gauge_model, r.depth_m
FROM norm_3_reading AS p
JOIN norm_3_record AS r USING (record_uuid)
JOIN norm_3_test AS t USING (test_code)
JOIN norm_3_well AS w USING (field_code, well_code)
JOIN norm_3_field AS f USING (field_code)
JOIN norm_3_gauge AS g USING (gauge_code);

DO $$
BEGIN
    IF EXISTS (
        (SELECT * FROM norm_rebuilt EXCEPT ALL SELECT * FROM norm_1)
        UNION ALL (SELECT * FROM norm_1 EXCEPT ALL SELECT * FROM norm_rebuilt)
    ) THEN
        RAISE EXCEPTION 'Разложение изменило исходный набор';
    END IF;
END;
$$;
SELECT (SELECT count(*) FROM norm_1) AS atomic_rows,
       (SELECT count(*) FROM norm_rebuilt) AS restored_rows;

INSERT INTO norm_3_field VALUES ('NORM-F02', 'Новое поле');
UPDATE norm_3_field SET field_name = 'Переименовано' WHERE field_code = 'NORM-F01';
SELECT count(DISTINCT field_name) AS names_after_one_update FROM norm_rebuilt;
DELETE FROM norm_3_reading;
SELECT count(*) AS tests_retained_without_points FROM norm_3_test;

ROLLBACK;
