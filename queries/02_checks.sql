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
    IF well_measurements.recovery_percent(10, 12, 14) IS DISTINCT FROM 50::numeric
       OR well_measurements.recovery_percent(NULL, 12, 14) IS NOT NULL
       OR well_measurements.recovery_percent(10, 12, 10) IS NOT NULL
       OR well_measurements.recovery_percent(10, 12, 9) IS NOT NULL
       OR well_measurements.recovery_percent(10, 'NaN'::numeric, 14) IS NOT NULL THEN
        RAISE EXCEPTION 'Ошибка расчётной функции';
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
    INSERT INTO well_measurements.rate_interval (test_id, interval_started_at, interval_ended_at, liquid_rate_m3_day, source_ref)
    VALUES (temporary_test, first_time - interval '1 hour', first_time, 20, 'check:rate'),
           (rates_only_test, first_time, first_time + interval '1 hour', 15, 'check:rate');
    INSERT INTO well_measurements.pressure_record (test_id, gauge_id, record_code, gauge_depth_m, source_ref)
    VALUES (temporary_test, reference_gauge, 'A', 2100, 'check:gauge')
    RETURNING record_id INTO temporary_record;
    INSERT INTO well_measurements.pressure_reading (record_id, measured_at, pressure_mpa, quality_status)
    VALUES (temporary_record, first_time, 12, 'accepted'),
           (temporary_record, first_time + interval '10 seconds', 13, 'accepted');

    BEGIN
        UPDATE well_measurements.well_test SET observation_ended_at = NULL WHERE test_id = temporary_test;
        INSERT INTO well_measurements.interpretation
            (record_id, version_no, window_started_at, window_ended_at, interpreted_at, method_name, reservoir_pressure_mpa)
        VALUES (temporary_record, 1, first_time, first_time + interval '30 seconds',
                first_time + interval '1 hour', 'учебный результат', 15);
        RAISE EXCEPTION 'Интерпретация открытого исследования должна быть запрещена';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    INSERT INTO well_measurements.interpretation
        (record_id, version_no, window_started_at, window_ended_at, interpreted_at, method_name, reservoir_pressure_mpa)
    VALUES (temporary_record, 1, first_time, first_time + interval '30 seconds',
            first_time + interval '1 hour', 'учебный результат', 15);

    BEGIN
        UPDATE well_measurements.well_test SET observation_ended_at = NULL WHERE test_id = temporary_test;
        RAISE EXCEPTION 'Снятие окончания наблюдения с готовой интерпретацией должно быть запрещено';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        DELETE FROM well_measurements.pressure_record WHERE record_id = temporary_record;
        RAISE EXCEPTION 'Ряд с интерпретацией должен быть защищён';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
    IF (SELECT count(*) FROM well_measurements.pressure_reading WHERE record_id = temporary_record) <> 2 THEN
        RAISE EXCEPTION 'Защищённое удаление ошибочно затронуло замеры';
    END IF;

    UPDATE well_measurements.pressure_reading SET quality_status = 'suspect'
    WHERE record_id = temporary_record AND measured_at = first_time;

    BEGIN
        DELETE FROM well_measurements.pressure_reading
        WHERE record_id = temporary_record AND measured_at = first_time + interval '10 seconds';
        RAISE EXCEPTION 'Удаление последнего принятого отсчёта должно быть запрещено';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        UPDATE well_measurements.pressure_reading SET quality_status = 'rejected'
        WHERE record_id = temporary_record AND measured_at = first_time + interval '10 seconds';
        RAISE EXCEPTION 'Понижение качества последнего принятого отсчёта должно быть запрещено';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        DELETE FROM well_measurements.well_test WHERE test_id = temporary_test;
        RAISE EXCEPTION 'Исследование с рядом должно быть защищено';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
    IF NOT EXISTS (SELECT 1 FROM well_measurements.rate_interval WHERE test_id = temporary_test) THEN
        RAISE EXCEPTION 'Защищённое удаление ошибочно затронуло дебит';
    END IF;

    BEGIN
        INSERT INTO well_measurements.rate_interval (test_id, interval_started_at, interval_ended_at, liquid_rate_m3_day, source_ref)
        VALUES (temporary_test, first_time - interval '30 minutes', first_time, 10, 'check:overlap');
        RAISE EXCEPTION 'Перекрывающиеся интервалы должны быть запрещены';
    EXCEPTION WHEN exclusion_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO well_measurements.pressure_reading (record_id, measured_at, pressure_mpa, quality_status)
        VALUES (temporary_record, first_time, 12, 'accepted');
        RAISE EXCEPTION 'Повтор отсчёта должен быть запрещён';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO well_measurements.pressure_reading (record_id, measured_at, pressure_mpa, quality_status)
        VALUES (temporary_record, first_time + interval '2 hours', 13, 'accepted');
        RAISE EXCEPTION 'Отсчёт после конца наблюдения должен быть запрещён';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO well_measurements.pressure_reading (record_id, measured_at, pressure_mpa, quality_status)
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

    DELETE FROM well_measurements.interpretation WHERE record_id = temporary_record;
    DELETE FROM well_measurements.pressure_record WHERE record_id = temporary_record;
    IF EXISTS (SELECT 1 FROM well_measurements.pressure_reading WHERE record_id = temporary_record) THEN
        RAISE EXCEPTION 'Каскад ряда не удалил отсчёты';
    END IF;
    DELETE FROM well_measurements.well_test WHERE test_id IN (temporary_test, rates_only_test);
    IF EXISTS (SELECT 1 FROM well_measurements.rate_interval WHERE test_id IN (temporary_test, rates_only_test))
       OR NOT EXISTS (SELECT 1 FROM well_measurements.gauge WHERE gauge_id = reference_gauge) THEN
        RAISE EXCEPTION 'Каскад интервалов затронул неверную область';
    END IF;
END;
$$;

SELECT 'OK' AS integrity_and_delete_tests,
       well_measurements.recovery_percent(10,12,14) AS recovery_percent;
ROLLBACK;
