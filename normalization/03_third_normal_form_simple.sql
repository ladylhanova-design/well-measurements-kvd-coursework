-- 3НФ. Храним каждое сведение у того объекта, которому оно принадлежит.
-- Название определяется кодом месторождения, модель — номером манометра.
-- Время остановки относится к исследованию, глубина установки — к ряду.

CREATE TABLE kvd_learning.kvd_3nf_field (
    field_code VARCHAR(32) PRIMARY KEY,
    field_name TEXT NOT NULL
);

CREATE TABLE kvd_learning.kvd_3nf_well (
    field_code VARCHAR(32) REFERENCES kvd_learning.kvd_3nf_field (field_code),
    well_code VARCHAR(32),
    PRIMARY KEY (field_code, well_code)
);

CREATE TABLE kvd_learning.kvd_3nf_test (
    test_code VARCHAR(32) PRIMARY KEY,
    field_code VARCHAR(32) NOT NULL,
    well_code VARCHAR(32) NOT NULL,
    shut_in_at TIMESTAMPTZ NOT NULL,
    FOREIGN KEY (field_code, well_code)
        REFERENCES kvd_learning.kvd_3nf_well (field_code, well_code)
);

-- В учебном наборе серийный номер однозначно определяет прибор.
CREATE TABLE kvd_learning.kvd_3nf_gauge (
    gauge_serial VARCHAR(64) PRIMARY KEY,
    gauge_model VARCHAR(64) NOT NULL
);

CREATE TABLE kvd_learning.kvd_3nf_series (
    series_id INTEGER PRIMARY KEY,
    test_code VARCHAR(32) NOT NULL REFERENCES kvd_learning.kvd_3nf_test (test_code),
    gauge_serial VARCHAR(64) NOT NULL REFERENCES kvd_learning.kvd_3nf_gauge (gauge_serial),
    gauge_depth_m NUMERIC(7,2) NOT NULL
);

CREATE TABLE kvd_learning.kvd_3nf_reading (
    series_id INTEGER REFERENCES kvd_learning.kvd_3nf_series (series_id),
    measured_at TIMESTAMPTZ,
    pressure_mpa NUMERIC(7,4) NOT NULL,
    PRIMARY KEY (series_id, measured_at)
);

-- DISTINCT оставляет одну строку для каждого месторождения, скважины,
-- исследования и манометра, даже если они встречались в нескольких рядах.
INSERT INTO kvd_learning.kvd_3nf_field
SELECT DISTINCT field_code, field_name
FROM kvd_learning.kvd_2nf_series;

INSERT INTO kvd_learning.kvd_3nf_well
SELECT DISTINCT field_code, well_code
FROM kvd_learning.kvd_2nf_series;

INSERT INTO kvd_learning.kvd_3nf_test
SELECT DISTINCT test_code, field_code, well_code, shut_in_at
FROM kvd_learning.kvd_2nf_series;

INSERT INTO kvd_learning.kvd_3nf_gauge
SELECT DISTINCT gauge_serial, gauge_model
FROM kvd_learning.kvd_2nf_series;

INSERT INTO kvd_learning.kvd_3nf_series
SELECT series_id, test_code, gauge_serial, gauge_depth_m
FROM kvd_learning.kvd_2nf_series;

INSERT INTO kvd_learning.kvd_3nf_reading
SELECT series_id, measured_at, pressure_mpa
FROM kvd_learning.kvd_2nf_reading;

-- Один манометр SN-204 используется в двух рядах с разной глубиной.
SELECT * FROM kvd_learning.kvd_3nf_gauge ORDER BY gauge_serial;
SELECT * FROM kvd_learning.kvd_3nf_series ORDER BY series_id;

-- Демонстрация 3НФ. Проверяем те же операции на временных копиях.
BEGIN;
CREATE TEMP TABLE demo_3nf_gauge (LIKE kvd_learning.kvd_3nf_gauge INCLUDING ALL);
CREATE TEMP TABLE demo_3nf_series (LIKE kvd_learning.kvd_3nf_series INCLUDING ALL);
CREATE TEMP TABLE demo_3nf_reading (LIKE kvd_learning.kvd_3nf_reading INCLUDING ALL);
INSERT INTO demo_3nf_gauge SELECT * FROM kvd_learning.kvd_3nf_gauge;
INSERT INTO demo_3nf_series SELECT * FROM kvd_learning.kvd_3nf_series;
INSERT INTO demo_3nf_reading SELECT * FROM kvd_learning.kvd_3nf_reading;

-- 1. Вставка. Можно зарегистрировать прибор, даже если у него пока нет ряда.
INSERT INTO demo_3nf_gauge (gauge_serial, gauge_model) VALUES ('SN-999', 'Q-300');
SELECT gauge_serial, gauge_model FROM demo_3nf_gauge WHERE gauge_serial = 'SN-999';
SELECT count(*) AS series_for_sn_999 FROM demo_3nf_series WHERE gauge_serial = 'SN-999';

-- 2. Обновление. Исправляем модель в одном месте, и оба ряда показывают её правильно.
UPDATE demo_3nf_gauge SET gauge_model = 'Q-200' WHERE gauge_serial = 'SN-204';

SELECT series.series_id, gauge.gauge_serial, gauge.gauge_model
FROM demo_3nf_series AS series
JOIN demo_3nf_gauge AS gauge USING (gauge_serial)
WHERE gauge.gauge_serial = 'SN-204'
ORDER BY series.series_id;

-- 3. Удаление. Удаляем точки и ряд № 2. Сведения о приборе SN-205 остаются.
DELETE FROM demo_3nf_reading WHERE series_id = 2;
DELETE FROM demo_3nf_series WHERE series_id = 2;
SELECT gauge_serial, gauge_model FROM demo_3nf_gauge WHERE gauge_serial = 'SN-205';

ROLLBACK;
