-- 1НФ. Из каждой ячейки readings делаем столько строк, сколько в ней замеров.
-- Сведения о ряде пока повторяются. Уберём этот повтор на шаге 2НФ.

CREATE TABLE IF NOT EXISTS kvd_learning.kvd_1nf_simple (
    series_id INTEGER,
    test_code VARCHAR(32) NOT NULL,
    field_code VARCHAR(32) NOT NULL,
    field_name TEXT NOT NULL,
    well_code VARCHAR(32) NOT NULL,
    shut_in_at TIMESTAMPTZ NOT NULL,
    gauge_serial VARCHAR(64) NOT NULL,
    gauge_model VARCHAR(64) NOT NULL,
    gauge_depth_m NUMERIC(7,2) NOT NULL,
    measured_at TIMESTAMPTZ,
    pressure_mpa NUMERIC(7,4) NOT NULL,
    PRIMARY KEY (series_id, measured_at)
);

INSERT INTO kvd_learning.kvd_1nf_simple (
    series_id, test_code, field_code, field_name, well_code, shut_in_at,
    gauge_serial, gauge_model, gauge_depth_m, measured_at, pressure_mpa
)
-- Слева от знака = берём время, справа — давление.
SELECT series_id, test_code, field_code, field_name, well_code, shut_in_at,
       gauge_serial, gauge_model, gauge_depth_m,
       split_part(reading, '=', 1)::timestamptz,
       split_part(reading, '=', 2)::numeric
FROM (
    -- Разделяем текст по пробелам. Теперь в каждой строке один reading.
    SELECT series_id, test_code, field_code, field_name, well_code, shut_in_at,
           gauge_serial, gauge_model, gauge_depth_m,
           regexp_split_to_table(readings, ' ') AS reading
    FROM kvd_learning.kvd_denormalized_simple
) AS points;

-- Сравни ряд № 1 с исходной таблицей. Из одной ячейки получились три строки.
SELECT series_id, gauge_depth_m, measured_at, pressure_mpa
FROM kvd_learning.kvd_1nf_simple
WHERE series_id = 1
ORDER BY measured_at;

-- Демонстрация аномалий 1НФ. Можно выполнить этот блок отдельно.
CREATE TEMP TABLE demo_1nf (LIKE kvd_learning.kvd_1nf_simple INCLUDING ALL);
INSERT INTO demo_1nf SELECT * FROM kvd_learning.kvd_1nf_simple;

-- 1. Вставка. Новый ряд уже подготовлен, но замеров ещё нет.
-- Этот запрос выдаст ошибку. Для каждой строки нужны время и давление.
-- INSERT INTO demo_1nf (
--     series_id, test_code, field_code, field_name, well_code, shut_in_at,
--     gauge_serial, gauge_model, gauge_depth_m
-- ) VALUES (9, 'КВД-01', 'SEV', 'Северное', '105', '2025-03-12 12:00+05',
--           'SN-204', 'Q-100', 2160);

-- 2. Обновление. Исправили глубину только у первой точки ряда № 1.
-- У одного ряда теперь видны две разные глубины.
UPDATE demo_1nf
SET gauge_depth_m = 2160
WHERE series_id = 1 AND measured_at = '2025-03-12 12:00+05';

SELECT series_id, measured_at, gauge_depth_m
FROM demo_1nf
WHERE series_id = 1
ORDER BY measured_at;

-- 3. Удаление. Удаляем все точки ряда № 2 и теряем сведения о самом ряде.
DELETE FROM demo_1nf WHERE series_id = 2;

SELECT count(*) AS rows_for_series_2
FROM demo_1nf
WHERE series_id = 2;
