BEGIN;
SET LOCAL TIME ZONE 'UTC';

DO $$
DECLARE
    reference_well uuid;
    reference_gauge uuid;
    temporary_test uuid;
    rates_only_test uuid;
    temporary_record uuid;
    first_time timestamptz := TIMESTAMPTZ '2040-01-01 10:00+00';
BEGIN
    IF (SELECT count(*) FROM well_measurements.pressure_reading) < 1000 THEN
        RAISE EXCEPTION 'Нужно не менее 1000 учебных отсчётов';
    END IF;
    SELECT well_id INTO STRICT reference_well
    FROM well_measurements.well WHERE well_code = 'W-017';
    SELECT gauge_id INTO STRICT reference_gauge
    FROM well_measurements.gauge WHERE serial_number = 'DEMO-G-01';
    INSERT INTO well_measurements.well_test
        (well_id, test_code, observation_started_at, shut_in_at, observation_ended_at)
    VALUES (reference_well, 'CHECK-DELETE', first_time - interval '1 minute', first_time, first_time + interval '1 hour')
    RETURNING test_id INTO temporary_test;
    INSERT INTO well_measurements.well_test (well_id, test_code, observation_started_at, shut_in_at)
    VALUES (reference_well, 'CHECK-ONLY-RATE', first_time, first_time + interval '1 day')
    RETURNING test_id INTO rates_only_test;
    INSERT INTO well_measurements.rate_interval (test_id, interval_started_at, interval_ended_at, liquid_rate_m3_day)
    VALUES (temporary_test, first_time - interval '1 hour', first_time, 20),
           (rates_only_test, first_time, first_time + interval '1 hour', 15);
    INSERT INTO well_measurements.pressure_series (test_id, gauge_id, series_code, gauge_depth_m)
    VALUES (temporary_test, reference_gauge, 'A', 2100)
    RETURNING series_id INTO temporary_record;
    INSERT INTO well_measurements.pressure_reading (series_id, measured_at, pressure_mpa, quality_status)
    VALUES (temporary_record, first_time, 12, 'accepted'),
           (temporary_record, first_time + interval '10 seconds', 13, 'accepted');

    INSERT INTO well_measurements.interpretation
        (series_id, window_started_at, window_ended_at, interpreted_at, reservoir_pressure_mpa)
    VALUES (temporary_record, first_time, first_time + interval '30 seconds',
            first_time + interval '1 hour', 15);

    BEGIN
        DELETE FROM well_measurements.well_test WHERE test_id = temporary_test;
        RAISE EXCEPTION 'Исследование с рядом должно быть защищено';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
    IF NOT EXISTS (SELECT 1 FROM well_measurements.rate_interval WHERE test_id = temporary_test) THEN
        RAISE EXCEPTION 'Защищённое удаление ошибочно затронуло дебит';
    END IF;

    BEGIN
        INSERT INTO well_measurements.pressure_reading (series_id, measured_at, pressure_mpa, quality_status)
        VALUES (temporary_record, first_time, 12, 'accepted');
        RAISE EXCEPTION 'Повтор отсчёта должен быть запрещён';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO well_measurements.pressure_reading (series_id, measured_at, pressure_mpa, quality_status)
        VALUES (temporary_record, first_time + interval '20 seconds', 0, 'accepted');
        RAISE EXCEPTION 'Нулевое абсолютное давление принятого замера должно быть запрещено';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        UPDATE well_measurements.well_test SET observation_started_at = first_time + interval '2 minutes'
        WHERE test_id = temporary_test;
        RAISE EXCEPTION 'Начало наблюдения после остановки должно быть запрещено';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO well_measurements.interpretation
            (series_id, window_started_at, window_ended_at, interpreted_at)
        VALUES (temporary_record, first_time, first_time + interval '30 seconds',
                first_time + interval '1 hour');
        RAISE EXCEPTION 'Интерпретация без оценки должна быть запрещена';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    DELETE FROM well_measurements.interpretation WHERE series_id = temporary_record;
    DELETE FROM well_measurements.pressure_series WHERE series_id = temporary_record;
    IF EXISTS (SELECT 1 FROM well_measurements.pressure_reading WHERE series_id = temporary_record) THEN
        RAISE EXCEPTION 'Каскад ряда не удалил отсчёты';
    END IF;
    DELETE FROM well_measurements.well_test WHERE test_id IN (temporary_test, rates_only_test);
    IF EXISTS (SELECT 1 FROM well_measurements.rate_interval WHERE test_id IN (temporary_test, rates_only_test))
       OR NOT EXISTS (SELECT 1 FROM well_measurements.gauge WHERE gauge_id = reference_gauge) THEN
        RAISE EXCEPTION 'Каскад интервалов затронул неверную область';
    END IF;
END;
$$;

SELECT 'OK' AS integrity_and_delete_tests;
ROLLBACK;
