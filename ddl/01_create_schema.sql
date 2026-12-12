-- Целевая СУБД PostgreSQL 15. Выполнять в базе без схемы well_measurements.
BEGIN;

CREATE SCHEMA well_measurements;
CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE well_measurements.field (
    field_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    field_code TEXT NOT NULL UNIQUE,
    field_name TEXT NOT NULL,
    CONSTRAINT field_valid_values_ck CHECK (
        field_code ~ '[^[:space:]]'
        AND field_name ~ '[^[:space:]]'
    )
);

CREATE TABLE well_measurements.well (
    well_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    field_id UUID NOT NULL REFERENCES well_measurements.field (field_id) ON DELETE RESTRICT,
    well_code TEXT NOT NULL,
    CONSTRAINT well_field_code_uk UNIQUE (field_id, well_code),
    CONSTRAINT well_valid_values_ck CHECK (
        well_code ~ '[^[:space:]]'
    )
);

CREATE TABLE well_measurements.well_test (
    test_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    well_id UUID NOT NULL REFERENCES well_measurements.well (well_id) ON DELETE RESTRICT,
    test_code TEXT NOT NULL UNIQUE,
    observation_started_at TIMESTAMPTZ NOT NULL,
    shut_in_at TIMESTAMPTZ NOT NULL,
    observation_ended_at TIMESTAMPTZ,
    CONSTRAINT well_test_well_shut_in_uk UNIQUE (well_id, shut_in_at),
    CONSTRAINT well_test_schedule_ck CHECK (
        observation_started_at <= shut_in_at
        AND (observation_ended_at IS NULL OR observation_ended_at > shut_in_at)
    ),
    CONSTRAINT well_test_valid_values_ck CHECK (
        test_code ~ '[^[:space:]]'
        AND isfinite(observation_started_at)
        AND isfinite(shut_in_at)
        AND isfinite(observation_ended_at)
    )
);

CREATE TABLE well_measurements.rate_interval (
    rate_interval_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    test_id UUID NOT NULL REFERENCES well_measurements.well_test (test_id) ON DELETE CASCADE,
    interval_started_at TIMESTAMPTZ NOT NULL,
    interval_ended_at TIMESTAMPTZ NOT NULL,
    liquid_rate_m3_day NUMERIC NOT NULL,
    source_ref TEXT NOT NULL,
    CONSTRAINT rate_interval_test_start_uk UNIQUE (test_id, interval_started_at),
    CONSTRAINT rate_interval_duration_ck CHECK (interval_ended_at > interval_started_at),
    CONSTRAINT rate_interval_rate_ck CHECK (liquid_rate_m3_day >= 0),
    CONSTRAINT rate_interval_overlap_excl EXCLUDE USING gist (
        test_id WITH =,
        tstzrange(interval_started_at, interval_ended_at, '[)') WITH &&
    ),
    CONSTRAINT rate_interval_valid_values_ck CHECK (
        isfinite(interval_started_at)
        AND isfinite(interval_ended_at)
        AND liquid_rate_m3_day NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
        AND source_ref ~ '[^[:space:]]'
    )
);

CREATE TABLE well_measurements.gauge (
    gauge_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    manufacturer TEXT NOT NULL,
    model TEXT NOT NULL,
    serial_number TEXT NOT NULL,
    CONSTRAINT gauge_device_uk UNIQUE (manufacturer, model, serial_number),
    CONSTRAINT gauge_valid_values_ck CHECK (
        manufacturer ~ '[^[:space:]]'
        AND model ~ '[^[:space:]]'
        AND serial_number ~ '[^[:space:]]'
    )
);

CREATE TABLE well_measurements.pressure_record (
    record_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    test_id UUID NOT NULL REFERENCES well_measurements.well_test (test_id) ON DELETE RESTRICT,
    gauge_id UUID NOT NULL REFERENCES well_measurements.gauge (gauge_id) ON DELETE RESTRICT,
    record_code TEXT NOT NULL,
    gauge_depth_m NUMERIC NOT NULL,
    source_ref TEXT NOT NULL,
    CONSTRAINT pressure_record_test_code_uk UNIQUE (test_id, record_code),
    CONSTRAINT pressure_record_depth_ck CHECK (gauge_depth_m > 0),
    CONSTRAINT pressure_record_valid_values_ck CHECK (
        record_code ~ '[^[:space:]]'
        AND gauge_depth_m NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
        AND source_ref ~ '[^[:space:]]'
    )
);

CREATE TABLE well_measurements.pressure_reading (
    reading_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    record_id UUID NOT NULL REFERENCES well_measurements.pressure_record (record_id) ON DELETE CASCADE,
    measured_at TIMESTAMPTZ NOT NULL,
    pressure_mpa NUMERIC NOT NULL,
    quality_status TEXT NOT NULL,
    CONSTRAINT pressure_reading_record_time_uk UNIQUE (record_id, measured_at),
    CONSTRAINT pressure_reading_accepted_pressure_ck CHECK (
        quality_status <> 'accepted' OR pressure_mpa > 0
    ),
    CONSTRAINT pressure_reading_valid_values_ck CHECK (
        isfinite(measured_at)
        AND pressure_mpa NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
        AND quality_status IN ('accepted', 'suspect', 'rejected')
    )
);

CREATE TABLE well_measurements.interpretation (
    interpretation_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    record_id UUID NOT NULL REFERENCES well_measurements.pressure_record (record_id) ON DELETE RESTRICT,
    version_no INTEGER NOT NULL,
    window_started_at TIMESTAMPTZ NOT NULL,
    window_ended_at TIMESTAMPTZ NOT NULL,
    method_name TEXT NOT NULL,
    interpreted_at TIMESTAMPTZ NOT NULL,
    reservoir_pressure_mpa NUMERIC,
    permeability_md NUMERIC,
    skin_factor NUMERIC,
    CONSTRAINT interpretation_record_version_uk UNIQUE (record_id, version_no),
    CONSTRAINT interpretation_version_ck CHECK (version_no >= 1),
    CONSTRAINT interpretation_window_ck CHECK (
        window_started_at < window_ended_at AND window_ended_at <= interpreted_at
    ),
    CONSTRAINT interpretation_estimates_ck CHECK (
        num_nonnulls(reservoir_pressure_mpa, permeability_md, skin_factor) > 0
        AND (reservoir_pressure_mpa IS NULL OR reservoir_pressure_mpa > 0)
        AND (permeability_md IS NULL OR permeability_md > 0)
    ),
    CONSTRAINT interpretation_valid_values_ck CHECK (
        isfinite(window_started_at)
        AND isfinite(window_ended_at)
        AND method_name ~ '[^[:space:]]'
        AND isfinite(interpreted_at)
        AND reservoir_pressure_mpa NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
        AND permeability_md NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
        AND skin_factor NOT IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
    )
);

CREATE INDEX pressure_record_gauge_idx ON well_measurements.pressure_record (gauge_id);

CREATE INDEX pressure_reading_accepted_idx
    ON well_measurements.pressure_reading (record_id, measured_at)
    WHERE quality_status = 'accepted';

-- Межтабличные проверки делят версию строки исследования с изменением его расписания.
-- Обновление тем же значением сериализует записи и обнаруживает конфликт даже
-- со старым снимком REPEATABLE READ. Для пачки замеров оно выполняется на исследование.
CREATE FUNCTION well_measurements.check_rate_interval_schedule()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    test_shut_in_at timestamptz;
BEGIN
    UPDATE well_measurements.well_test AS test
    SET observation_started_at = test.observation_started_at
    WHERE test.test_id = NEW.test_id
    RETURNING shut_in_at INTO test_shut_in_at;

    IF NEW.interval_ended_at > test_shut_in_at THEN
        RAISE EXCEPTION 'Интервал дебита должен заканчиваться не позже остановки скважины'
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER rate_interval_schedule
BEFORE INSERT OR UPDATE OF test_id, interval_ended_at ON well_measurements.rate_interval
FOR EACH ROW EXECUTE FUNCTION well_measurements.check_rate_interval_schedule();

CREATE FUNCTION well_measurements.check_pressure_record_context()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'Для другого исследования, прибора или глубины создайте отдельный ряд'
        USING ERRCODE = 'check_violation';
END;
$$;

CREATE TRIGGER pressure_record_context
BEFORE UPDATE OF test_id, gauge_id, gauge_depth_m ON well_measurements.pressure_record
FOR EACH ROW
WHEN ((OLD.test_id, OLD.gauge_id, OLD.gauge_depth_m)
      IS DISTINCT FROM (NEW.test_id, NEW.gauge_id, NEW.gauge_depth_m))
EXECUTE FUNCTION well_measurements.check_pressure_record_context();

CREATE FUNCTION well_measurements.check_pressure_readings_schedule()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE well_measurements.well_test AS test
    SET observation_started_at = test.observation_started_at
    FROM (
        SELECT DISTINCT record.test_id
        FROM changed_readings AS reading
        JOIN well_measurements.pressure_record AS record USING (record_id)
    ) AS affected
    WHERE test.test_id = affected.test_id;

    IF EXISTS (
        SELECT 1
        FROM changed_readings AS reading
        JOIN well_measurements.pressure_record AS record USING (record_id)
        JOIN well_measurements.well_test AS test USING (test_id)
        WHERE reading.measured_at < test.observation_started_at
           OR reading.measured_at > test.observation_ended_at
    ) THEN
        RAISE EXCEPTION 'Время замера вне периода наблюдения исследования'
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NULL;
END;
$$;

CREATE TRIGGER pressure_reading_insert_schedule
AFTER INSERT ON well_measurements.pressure_reading
REFERENCING NEW TABLE AS changed_readings
FOR EACH STATEMENT EXECUTE FUNCTION well_measurements.check_pressure_readings_schedule();

CREATE TRIGGER pressure_reading_update_schedule
AFTER UPDATE ON well_measurements.pressure_reading
REFERENCING NEW TABLE AS changed_readings
FOR EACH STATEMENT EXECUTE FUNCTION well_measurements.check_pressure_readings_schedule();

CREATE FUNCTION well_measurements.check_interpretation_input()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE well_measurements.well_test AS test
    SET observation_started_at = test.observation_started_at
    FROM (
        SELECT DISTINCT record.test_id
        FROM previous_readings AS reading
        JOIN well_measurements.pressure_record AS record USING (record_id)
        WHERE reading.quality_status = 'accepted'
    ) AS affected
    WHERE test.test_id = affected.test_id;

    IF EXISTS (
        SELECT 1
        FROM well_measurements.interpretation AS result
        WHERE EXISTS (
            SELECT 1 FROM previous_readings AS reading
            WHERE reading.record_id = result.record_id
              AND reading.quality_status = 'accepted'
              AND reading.measured_at BETWEEN result.window_started_at AND result.window_ended_at
        ) AND NOT EXISTS (
            SELECT 1 FROM well_measurements.pressure_reading AS reading
            WHERE reading.record_id = result.record_id
              AND reading.quality_status = 'accepted'
              AND reading.measured_at BETWEEN result.window_started_at AND result.window_ended_at
        )
    ) THEN
        RAISE EXCEPTION 'Изменение оставляет окно интерпретации без принятых замеров'
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NULL;
END;
$$;

CREATE TRIGGER pressure_reading_delete_interpretation
AFTER DELETE ON well_measurements.pressure_reading
REFERENCING OLD TABLE AS previous_readings
FOR EACH STATEMENT EXECUTE FUNCTION well_measurements.check_interpretation_input();

CREATE TRIGGER pressure_reading_update_interpretation
AFTER UPDATE ON well_measurements.pressure_reading
REFERENCING OLD TABLE AS previous_readings
FOR EACH STATEMENT EXECUTE FUNCTION well_measurements.check_interpretation_input();

CREATE FUNCTION well_measurements.check_interpretation_window()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    test_shut_in_at timestamptz;
    test_observation_ended_at timestamptz;
BEGIN
    UPDATE well_measurements.well_test AS test
    SET observation_started_at = test.observation_started_at
    FROM well_measurements.pressure_record AS record
    WHERE record.record_id = NEW.record_id AND test.test_id = record.test_id
    RETURNING test.shut_in_at, test.observation_ended_at
        INTO test_shut_in_at, test_observation_ended_at;

    IF NOT FOUND THEN
        RETURN NEW; -- Отсутствующий ряд отклонит внешний ключ.
    END IF;

    IF test_observation_ended_at IS NULL
       OR NEW.window_started_at < test_shut_in_at
       OR NEW.window_ended_at > test_observation_ended_at THEN
        RAISE EXCEPTION 'Окно интерпретации должно входить в завершённый период восстановления давления'
            USING ERRCODE = 'check_violation';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM well_measurements.pressure_reading AS reading
        WHERE reading.record_id = NEW.record_id
          AND reading.quality_status = 'accepted'
          AND reading.measured_at BETWEEN NEW.window_started_at AND NEW.window_ended_at
    ) THEN
        RAISE EXCEPTION 'В окне интерпретации отсутствуют принятые замеры выбранного ряда'
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER interpretation_window
BEFORE INSERT OR UPDATE OF record_id, window_started_at, window_ended_at
ON well_measurements.interpretation
FOR EACH ROW EXECUTE FUNCTION well_measurements.check_interpretation_window();

CREATE FUNCTION well_measurements.check_test_schedule()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM well_measurements.rate_interval AS rate
        WHERE rate.test_id = NEW.test_id
          AND rate.interval_ended_at > NEW.shut_in_at
    ) THEN
        RAISE EXCEPTION 'Изменение исследования оставляет интервал дебита после остановки'
            USING ERRCODE = 'check_violation';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM well_measurements.pressure_record AS record
        JOIN well_measurements.pressure_reading AS reading USING (record_id)
        WHERE record.test_id = NEW.test_id
          AND (reading.measured_at < NEW.observation_started_at
               OR reading.measured_at > NEW.observation_ended_at)
    ) THEN
        RAISE EXCEPTION 'Изменение исследования оставляет замеры вне периода наблюдения'
            USING ERRCODE = 'check_violation';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM well_measurements.pressure_record AS record
        JOIN well_measurements.interpretation AS interpretation USING (record_id)
        WHERE record.test_id = NEW.test_id
          AND (NEW.observation_ended_at IS NULL
               OR interpretation.window_started_at < NEW.shut_in_at
               OR interpretation.window_ended_at > NEW.observation_ended_at)
    ) THEN
        RAISE EXCEPTION 'Изменение исследования оставляет окно интерпретации вне периода восстановления'
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER well_test_schedule_dependents
AFTER UPDATE OF observation_started_at, shut_in_at, observation_ended_at ON well_measurements.well_test
FOR EACH ROW
WHEN ((OLD.observation_started_at, OLD.shut_in_at, OLD.observation_ended_at)
      IS DISTINCT FROM (NEW.observation_started_at, NEW.shut_in_at, NEW.observation_ended_at))
EXECUTE FUNCTION well_measurements.check_test_schedule();

COMMENT ON SCHEMA well_measurements IS 'Замеры забойного давления для построения КВД';
COMMENT ON TABLE well_measurements.field IS 'Месторождение, в пределах которого идентифицируются скважины';
COMMENT ON TABLE well_measurements.well IS 'Добывающая скважина с одним исследуемым эксплуатационным интервалом';
COMMENT ON TABLE well_measurements.well_test IS 'Наблюдение давления при одной фактической остановке скважины';
COMMENT ON TABLE well_measurements.rate_interval IS 'История среднего поверхностного дебита жидкости до остановки';
COMMENT ON TABLE well_measurements.gauge IS 'Физический глубинный прибор';
COMMENT ON TABLE well_measurements.pressure_record IS 'Паспорт ряда давления одного манометра на одной глубине';
COMMENT ON TABLE well_measurements.pressure_reading IS 'Центральный факт. Один отсчёт давления в ряду в конкретный момент';
COMMENT ON TABLE well_measurements.interpretation IS 'Версия готовых результатов интерпретации выбранного ряда';

COMMENT ON COLUMN well_measurements.field.field_id IS 'Внутренний идентификатор месторождения';
COMMENT ON COLUMN well_measurements.field.field_code IS 'Уникальный код месторождения';
COMMENT ON COLUMN well_measurements.field.field_name IS 'Название месторождения';
COMMENT ON COLUMN well_measurements.well.well_id IS 'Внутренний идентификатор скважины';
COMMENT ON COLUMN well_measurements.well.field_id IS 'Месторождение скважины';
COMMENT ON COLUMN well_measurements.well.well_code IS 'Код скважины внутри месторождения';
COMMENT ON COLUMN well_measurements.well_test.test_id IS 'Внутренний идентификатор исследования';
COMMENT ON COLUMN well_measurements.well_test.well_id IS 'Исследуемая скважина';
COMMENT ON COLUMN well_measurements.well_test.test_code IS 'Уникальный регистрационный код исследования';
COMMENT ON COLUMN well_measurements.well_test.observation_started_at IS 'Момент начала наблюдения за давлением';
COMMENT ON COLUMN well_measurements.well_test.shut_in_at IS 'Фактический момент остановки скважины и ноль времени КВД';
COMMENT ON COLUMN well_measurements.well_test.observation_ended_at IS 'Момент окончания наблюдения. NULL, пока окончание неизвестно';
COMMENT ON COLUMN well_measurements.rate_interval.rate_interval_id IS 'Внутренний идентификатор интервала дебита';
COMMENT ON COLUMN well_measurements.rate_interval.test_id IS 'Исследование, для которого собрана история дебита';
COMMENT ON COLUMN well_measurements.rate_interval.interval_started_at IS 'Включённая нижняя граница интервала дебита';
COMMENT ON COLUMN well_measurements.rate_interval.interval_ended_at IS 'Исключённая верхняя граница интервала дебита';
COMMENT ON COLUMN well_measurements.rate_interval.liquid_rate_m3_day IS 'Средний поверхностный дебит жидкости, м³/сут';
COMMENT ON COLUMN well_measurements.rate_interval.source_ref IS 'Ссылка или обозначение документа, из которого взят дебит';
COMMENT ON COLUMN well_measurements.gauge.gauge_id IS 'Внутренний идентификатор манометра';
COMMENT ON COLUMN well_measurements.gauge.manufacturer IS 'Изготовитель манометра';
COMMENT ON COLUMN well_measurements.gauge.model IS 'Модель манометра';
COMMENT ON COLUMN well_measurements.gauge.serial_number IS 'Серийный номер манометра';
COMMENT ON COLUMN well_measurements.pressure_record.record_id IS 'Внутренний идентификатор ряда';
COMMENT ON COLUMN well_measurements.pressure_record.test_id IS 'Исследование, в котором получен ряд';
COMMENT ON COLUMN well_measurements.pressure_record.gauge_id IS 'Манометр, зарегистрировавший ряд';
COMMENT ON COLUMN well_measurements.pressure_record.record_code IS 'Стабильный код ряда внутри исследования';
COMMENT ON COLUMN well_measurements.pressure_record.gauge_depth_m IS 'Глубина манометра по стволу от принятой отметки устья, м';
COMMENT ON COLUMN well_measurements.pressure_record.source_ref IS 'Ссылка на исходный экспорт или идентификатор исходной записи';
COMMENT ON COLUMN well_measurements.pressure_reading.reading_id IS 'Внутренний идентификатор отсчёта';
COMMENT ON COLUMN well_measurements.pressure_reading.record_id IS 'Ряд, которому принадлежит отсчёт';
COMMENT ON COLUMN well_measurements.pressure_reading.measured_at IS 'Момент измерения, приведённый к общей шкале времени';
COMMENT ON COLUMN well_measurements.pressure_reading.pressure_mpa IS 'Абсолютное давление на глубине манометра, МПа';
COMMENT ON COLUMN well_measurements.pressure_reading.quality_status IS 'Статус проверки качества отсчёта';
COMMENT ON COLUMN well_measurements.interpretation.interpretation_id IS 'Внутренний идентификатор результата обработки';
COMMENT ON COLUMN well_measurements.interpretation.record_id IS 'Ряд, выбранный для интерпретации';
COMMENT ON COLUMN well_measurements.interpretation.version_no IS 'Номер версии интерпретации в пределах ряда';
COMMENT ON COLUMN well_measurements.interpretation.window_started_at IS 'Включённое начало окна интерпретации';
COMMENT ON COLUMN well_measurements.interpretation.window_ended_at IS 'Включённый конец окна интерпретации';
COMMENT ON COLUMN well_measurements.interpretation.method_name IS 'Использованный метод интерпретации';
COMMENT ON COLUMN well_measurements.interpretation.interpreted_at IS 'Момент выполнения интерпретации';
COMMENT ON COLUMN well_measurements.interpretation.reservoir_pressure_mpa IS 'Оценка абсолютного пластового давления, МПа';
COMMENT ON COLUMN well_measurements.interpretation.permeability_md IS 'Оценка проницаемости, мД';
COMMENT ON COLUMN well_measurements.interpretation.skin_factor IS 'Расчётный безразмерный скин-фактор';

COMMIT;
