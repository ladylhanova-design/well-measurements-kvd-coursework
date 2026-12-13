-- Одна строка — один ряд давления.
-- В readings лежит текст. Формат одного замера — время=давление.
-- Несколько замеров в одной ячейке разделены пробелами.
BEGIN;

CREATE SCHEMA IF NOT EXISTS kvd_learning;

CREATE TABLE IF NOT EXISTS kvd_learning.kvd_denormalized_simple (
    series_id INTEGER PRIMARY KEY,
    test_code VARCHAR(32) NOT NULL,
    field_code VARCHAR(32) NOT NULL,
    field_name TEXT NOT NULL,
    well_code VARCHAR(32) NOT NULL,
    shut_in_at TIMESTAMPTZ NOT NULL,
    gauge_serial VARCHAR(64) NOT NULL,
    gauge_model VARCHAR(64) NOT NULL,
    gauge_depth_m NUMERIC(7,2) NOT NULL,
    readings TEXT NOT NULL
);

INSERT INTO kvd_learning.kvd_denormalized_simple (
    series_id, test_code, field_code, field_name, well_code, shut_in_at,
    gauge_serial, gauge_model, gauge_depth_m, readings
) VALUES
    (1, 'КВД-01', 'SEV', 'Северное', '105', '2025-03-12 12:00+05',
     'SN-204', 'Q-100', 2150,
     '2025-03-12T12:00:00+05:00=15.20 2025-03-12T13:00:00+05:00=16.40 2025-03-12T16:00:00+05:00=17.90'),
    (2, 'КВД-01', 'SEV', 'Северное', '105', '2025-03-12 12:00+05',
     'SN-205', 'Q-100', 2140,
     '2025-03-12T12:00:00+05:00=15.14 2025-03-12T16:00:00+05:00=17.81'),
    (3, 'КВД-02', 'SEV', 'Северное', '105', '2025-06-10 12:00+05',
     'SN-204', 'Q-100', 2200,
     '2025-06-10T12:00:00+05:00=15.60 2025-06-10T14:00:00+05:00=17.05 2025-06-10T18:00:00+05:00=18.10')
ON CONFLICT (series_id) DO NOTHING;

COMMIT;

SELECT * FROM kvd_learning.kvd_denormalized_simple
ORDER BY series_id;

-- Демонстрация аномалий. Можно выполнить этот блок отдельно после создания таблицы.

CREATE TEMP TABLE demo_denormalized (LIKE kvd_learning.kvd_denormalized_simple INCLUDING ALL);
INSERT INTO demo_denormalized SELECT * FROM kvd_learning.kvd_denormalized_simple;

-- 1. Вставка. Новый манометр уже есть, но его ещё не использовали.
-- Этот запрос выдаст ошибку. Для строки требуются также данные ряда и исследования.
-- INSERT INTO demo_denormalized (gauge_serial, gauge_model) VALUES ('SN-999', 'Q-300');

-- 2. Обновление. Исправили модель SN-204 только в одном ряду.
-- Для одного прибора теперь видны две разные модели.
UPDATE demo_denormalized
SET gauge_model = 'Q-200'
WHERE series_id = 1;

SELECT series_id, gauge_serial, gauge_model
FROM demo_denormalized
WHERE gauge_serial = 'SN-204'
ORDER BY series_id;

-- 3. Удаление. Вместе с единственным рядом SN-205 исчезают сведения о приборе.
DELETE FROM demo_denormalized WHERE series_id = 2;

SELECT count(*) AS rows_with_sn_205
FROM demo_denormalized
WHERE gauge_serial = 'SN-205';
