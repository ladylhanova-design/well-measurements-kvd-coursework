-- Целевая СУБД PostgreSQL 15. Выполнять в базе без схемы well_measurements.


CREATE SCHEMA well_measurements;

CREATE TABLE well_measurements.field (
    field_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    field_code VARCHAR(32) NOT NULL UNIQUE,
    field_name TEXT NOT NULL,
    CONSTRAINT field_valid_values_ck CHECK (
        trim(field_code) <> ''
        AND trim(field_name) <> ''
    )
);

CREATE TABLE well_measurements.well (
    well_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    field_id UUID NOT NULL REFERENCES well_measurements.field (field_id) ON DELETE RESTRICT,
    well_code VARCHAR(32) NOT NULL,
    CONSTRAINT well_field_code_uk UNIQUE (field_id, well_code),
    CONSTRAINT well_valid_values_ck CHECK (trim(well_code) <> '')
);

CREATE TABLE well_measurements.well_test (
    test_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    well_id UUID NOT NULL REFERENCES well_measurements.well (well_id) ON DELETE RESTRICT,
    test_code VARCHAR(32) NOT NULL UNIQUE,
    observation_started_at TIMESTAMPTZ NOT NULL,
    shut_in_at TIMESTAMPTZ NOT NULL,
    observation_ended_at TIMESTAMPTZ,
    CONSTRAINT well_test_well_shut_in_uk UNIQUE (well_id, shut_in_at),
    CONSTRAINT well_test_schedule_ck CHECK (
        observation_started_at <= shut_in_at
        AND (observation_ended_at IS NULL OR observation_ended_at > shut_in_at)
    ),
    CONSTRAINT well_test_valid_values_ck CHECK (trim(test_code) <> '')
);

CREATE TABLE well_measurements.rate_interval (
    rate_interval_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    test_id UUID NOT NULL REFERENCES well_measurements.well_test (test_id) ON DELETE CASCADE,
    interval_started_at TIMESTAMPTZ NOT NULL,
    interval_ended_at TIMESTAMPTZ NOT NULL,
    liquid_rate_m3_day NUMERIC(9,2) NOT NULL,
    CONSTRAINT rate_interval_test_start_uk UNIQUE (test_id, interval_started_at),
    CONSTRAINT rate_interval_duration_ck CHECK (interval_ended_at > interval_started_at),
    CONSTRAINT rate_interval_rate_ck CHECK (liquid_rate_m3_day >= 0)
);

CREATE TABLE well_measurements.gauge (
    gauge_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    manufacturer TEXT NOT NULL,
    model VARCHAR(64) NOT NULL,
    serial_number VARCHAR(64) NOT NULL,
    CONSTRAINT gauge_device_uk UNIQUE (manufacturer, model, serial_number),
    CONSTRAINT gauge_valid_values_ck CHECK (
        trim(manufacturer) <> ''
        AND trim(model) <> ''
        AND trim(serial_number) <> ''
    )
);

CREATE TABLE well_measurements.pressure_series (
    series_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    test_id UUID NOT NULL REFERENCES well_measurements.well_test (test_id) ON DELETE RESTRICT,
    gauge_id UUID NOT NULL REFERENCES well_measurements.gauge (gauge_id) ON DELETE RESTRICT,
    series_code VARCHAR(32) NOT NULL,
    gauge_depth_m NUMERIC(7,2) NOT NULL,
    CONSTRAINT pressure_series_test_code_uk UNIQUE (test_id, series_code),
    CONSTRAINT pressure_series_depth_ck CHECK (gauge_depth_m > 0),
    CONSTRAINT pressure_series_valid_values_ck CHECK (trim(series_code) <> '')
);

CREATE TABLE well_measurements.pressure_reading (
    reading_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    series_id UUID NOT NULL REFERENCES well_measurements.pressure_series (series_id) ON DELETE CASCADE,
    measured_at TIMESTAMPTZ NOT NULL,
    pressure_mpa NUMERIC(7,4) NOT NULL,
    quality_status VARCHAR(8) NOT NULL,
    CONSTRAINT pressure_reading_series_time_uk UNIQUE (series_id, measured_at),
    CONSTRAINT pressure_reading_accepted_pressure_ck CHECK (
        quality_status <> 'accepted' OR pressure_mpa > 0
    ),
    CONSTRAINT pressure_reading_valid_values_ck CHECK (
        quality_status IN ('accepted', 'suspect', 'rejected')
    )
);

CREATE TABLE well_measurements.interpretation (
    interpretation_id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
    series_id UUID NOT NULL REFERENCES well_measurements.pressure_series (series_id) ON DELETE RESTRICT,
    window_started_at TIMESTAMPTZ NOT NULL,
    window_ended_at TIMESTAMPTZ NOT NULL,
    interpreted_at TIMESTAMPTZ NOT NULL,
    reservoir_pressure_mpa NUMERIC(6,3),
    permeability_md NUMERIC(10,4),
    skin_factor NUMERIC(6,2),
    CONSTRAINT interpretation_window_ck CHECK (
        window_started_at < window_ended_at AND window_ended_at <= interpreted_at
    ),
    CONSTRAINT interpretation_estimates_ck CHECK (
        num_nonnulls(reservoir_pressure_mpa, permeability_md, skin_factor) > 0
        AND (reservoir_pressure_mpa IS NULL OR reservoir_pressure_mpa > 0)
        AND (permeability_md IS NULL OR permeability_md > 0)
    )
);

COMMENT ON SCHEMA well_measurements IS 'Замеры забойного давления для построения КВД';
COMMENT ON TABLE well_measurements.field IS 'Месторождение, в пределах которого идентифицируются скважины';
COMMENT ON TABLE well_measurements.well IS 'Добывающая скважина с одним исследуемым эксплуатационным интервалом';
COMMENT ON TABLE well_measurements.well_test IS 'Наблюдение давления при одной фактической остановке скважины';
COMMENT ON TABLE well_measurements.rate_interval IS 'История среднего поверхностного дебита жидкости до остановки';
COMMENT ON TABLE well_measurements.gauge IS 'Физический глубинный прибор';
COMMENT ON TABLE well_measurements.pressure_series IS 'Паспорт ряда давления одного манометра на одной глубине';
COMMENT ON TABLE well_measurements.pressure_reading IS 'Центральный факт. Один отсчёт давления в ряду в конкретный момент';
COMMENT ON TABLE well_measurements.interpretation IS 'Результат интерпретации выбранного участка ряда';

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
COMMENT ON COLUMN well_measurements.gauge.gauge_id IS 'Внутренний идентификатор манометра';
COMMENT ON COLUMN well_measurements.gauge.manufacturer IS 'Изготовитель манометра';
COMMENT ON COLUMN well_measurements.gauge.model IS 'Модель манометра';
COMMENT ON COLUMN well_measurements.gauge.serial_number IS 'Серийный номер манометра';
COMMENT ON COLUMN well_measurements.pressure_series.series_id IS 'Внутренний идентификатор ряда';
COMMENT ON COLUMN well_measurements.pressure_series.test_id IS 'Исследование, в котором получен ряд';
COMMENT ON COLUMN well_measurements.pressure_series.gauge_id IS 'Манометр, зарегистрировавший ряд';
COMMENT ON COLUMN well_measurements.pressure_series.series_code IS 'Стабильный код ряда внутри исследования';
COMMENT ON COLUMN well_measurements.pressure_series.gauge_depth_m IS 'Глубина манометра по стволу от принятой отметки устья, м';
COMMENT ON COLUMN well_measurements.pressure_reading.reading_id IS 'Внутренний идентификатор отсчёта';
COMMENT ON COLUMN well_measurements.pressure_reading.series_id IS 'Ряд, которому принадлежит отсчёт';
COMMENT ON COLUMN well_measurements.pressure_reading.measured_at IS 'Момент измерения, приведённый к общей шкале времени';
COMMENT ON COLUMN well_measurements.pressure_reading.pressure_mpa IS 'Абсолютное давление на глубине манометра, МПа';
COMMENT ON COLUMN well_measurements.pressure_reading.quality_status IS 'Статус проверки качества отсчёта';
COMMENT ON COLUMN well_measurements.interpretation.interpretation_id IS 'Внутренний идентификатор результата обработки';
COMMENT ON COLUMN well_measurements.interpretation.series_id IS 'Ряд, выбранный для интерпретации';
COMMENT ON COLUMN well_measurements.interpretation.window_started_at IS 'Включённое начало окна интерпретации';
COMMENT ON COLUMN well_measurements.interpretation.window_ended_at IS 'Включённый конец окна интерпретации';
COMMENT ON COLUMN well_measurements.interpretation.interpreted_at IS 'Момент выполнения интерпретации';
COMMENT ON COLUMN well_measurements.interpretation.reservoir_pressure_mpa IS 'Оценка абсолютного пластового давления, МПа';
COMMENT ON COLUMN well_measurements.interpretation.permeability_md IS 'Оценка проницаемости, мД';
COMMENT ON COLUMN well_measurements.interpretation.skin_factor IS 'Расчётный безразмерный скин-фактор';
