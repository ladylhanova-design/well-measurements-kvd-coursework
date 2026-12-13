-- 2НФ. Ключ замера состоит из номера ряда и времени замера.
-- Глубина, прибор и сведения об исследовании зависят только от номера ряда.

CREATE TABLE kvd_learning.kvd_2nf_series (
    series_id INTEGER PRIMARY KEY,
    test_code VARCHAR(32) NOT NULL,
    field_code VARCHAR(32) NOT NULL,
    field_name TEXT NOT NULL,
    well_code VARCHAR(32) NOT NULL,
    shut_in_at TIMESTAMPTZ NOT NULL,
    gauge_serial VARCHAR(64) NOT NULL,
    gauge_model VARCHAR(64) NOT NULL,
    gauge_depth_m NUMERIC(7,2) NOT NULL
);

CREATE TABLE kvd_learning.kvd_2nf_reading (
    series_id INTEGER REFERENCES kvd_learning.kvd_2nf_series (series_id),
    measured_at TIMESTAMPTZ,
    pressure_mpa NUMERIC(7,4) NOT NULL,
    PRIMARY KEY (series_id, measured_at)
);

-- Берём поля ряда и убираем их одинаковые копии.
INSERT INTO kvd_learning.kvd_2nf_series
SELECT DISTINCT series_id, test_code, field_code, field_name, well_code,
       shut_in_at, gauge_serial, gauge_model, gauge_depth_m
FROM kvd_learning.kvd_1nf_simple;

-- Для каждой точки сохраняем номер ряда, время и давление.
INSERT INTO kvd_learning.kvd_2nf_reading
SELECT series_id, measured_at, pressure_mpa
FROM kvd_learning.kvd_1nf_simple;

SELECT * FROM kvd_learning.kvd_2nf_series ORDER BY series_id;
SELECT * FROM kvd_learning.kvd_2nf_reading ORDER BY series_id, measured_at;

-- Демонстрация аномалий 2НФ. Можно выполнить этот блок отдельно.
BEGIN;
CREATE TEMP TABLE demo_2nf_series (LIKE kvd_learning.kvd_2nf_series INCLUDING ALL);
CREATE TEMP TABLE demo_2nf_reading (LIKE kvd_learning.kvd_2nf_reading INCLUDING ALL);
INSERT INTO demo_2nf_series SELECT * FROM kvd_learning.kvd_2nf_series;
INSERT INTO demo_2nf_reading SELECT * FROM kvd_learning.kvd_2nf_reading;

-- 1. Вставка. В 2НФ уже можно добавить ряд, у которого ещё нет замеров.
INSERT INTO demo_2nf_series
SELECT 9, test_code, field_code, field_name, well_code, shut_in_at,
       gauge_serial, gauge_model, 2160
FROM demo_2nf_series
WHERE series_id = 1;

SELECT series_id, gauge_depth_m FROM demo_2nf_series WHERE series_id = 9;
SELECT count(*) AS readings_for_series_9 FROM demo_2nf_reading WHERE series_id = 9;

-- Но отдельно добавить новый прибор всё ещё нельзя. Запрос ниже выдаст ошибку.
-- INSERT INTO demo_2nf_series (gauge_serial, gauge_model) VALUES ('SN-999', 'Q-300');

-- 2. Обновление. Глубину можно исправить одной командой в одной строке ряда.
UPDATE demo_2nf_series SET gauge_depth_m = 2160 WHERE series_id = 1;
SELECT series_id, gauge_depth_m FROM demo_2nf_series WHERE series_id = 1;

-- Но модель ещё повторяется в разных рядах. Исправили её только в одном из них.
UPDATE demo_2nf_series SET gauge_model = 'Q-200' WHERE series_id = 1;
SELECT series_id, gauge_model FROM demo_2nf_series
WHERE gauge_serial = 'SN-204' ORDER BY series_id;

-- 3. Удаление. Удаляем точки ряда № 2. Сведения о самом ряде остаются.
DELETE FROM demo_2nf_reading WHERE series_id = 2;
SELECT series_id, gauge_serial FROM demo_2nf_series WHERE series_id = 2;

-- Но если удалить и сам ряд, мы потеряем сведения о приборе SN-205.
DELETE FROM demo_2nf_series WHERE series_id = 2;
SELECT count(*) AS rows_with_sn_205 FROM demo_2nf_series WHERE gauge_serial = 'SN-205';

ROLLBACK;
