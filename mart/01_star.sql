BEGIN;

CREATE SCHEMA measurement_mart;
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA measurement_mart;

CREATE TABLE measurement_mart.dim_date (
    event_date DATE PRIMARY KEY,
    month_start DATE NOT NULL
);

CREATE TABLE measurement_mart.dim_well (
    well_key UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_well_id UUID NOT NULL,
    field_code TEXT NOT NULL,
    well_code TEXT NOT NULL,
    reporting_group TEXT NOT NULL,
    valid_from TIMESTAMPTZ NOT NULL,
    valid_to TIMESTAMPTZ,
    CONSTRAINT dim_well_version_uk UNIQUE (source_well_id, valid_from),
    CONSTRAINT dim_well_period_ck CHECK (valid_to IS NULL OR valid_from < valid_to),
    CONSTRAINT dim_well_period_excl EXCLUDE USING gist (
        source_well_id WITH =, tstzrange(valid_from, valid_to, '[)') WITH &&
    )
);
CREATE UNIQUE INDEX dim_well_one_current_idx
    ON measurement_mart.dim_well (source_well_id) WHERE valid_to IS NULL;

CREATE TABLE measurement_mart.dim_gauge (
    gauge_id UUID PRIMARY KEY,
    manufacturer TEXT NOT NULL,
    model TEXT NOT NULL,
    serial_number TEXT NOT NULL
);

CREATE TABLE measurement_mart.fact_record (
    source_series_id UUID PRIMARY KEY,
    well_key UUID NOT NULL REFERENCES measurement_mart.dim_well (well_key) ON DELETE RESTRICT,
    event_date DATE NOT NULL REFERENCES measurement_mart.dim_date (event_date) ON DELETE RESTRICT,
    gauge_id UUID NOT NULL REFERENCES measurement_mart.dim_gauge (gauge_id) ON DELETE RESTRICT,
    shut_in_at TIMESTAMPTZ NOT NULL,
    test_code TEXT NOT NULL,
    series_code TEXT NOT NULL,
    point_count INTEGER NOT NULL,
    accepted_count INTEGER NOT NULL,
    suspect_count INTEGER NOT NULL,
    rejected_count INTEGER NOT NULL,
    first_accepted_mpa NUMERIC,
    last_accepted_mpa NUMERIC,
    CONSTRAINT fact_record_counts_ck CHECK (
        point_count > 0 AND least(accepted_count, suspect_count, rejected_count) >= 0
        AND point_count = accepted_count + suspect_count + rejected_count
    ),
    CONSTRAINT fact_record_values_ck CHECK (
        (accepted_count = 0 AND first_accepted_mpa IS NULL AND last_accepted_mpa IS NULL)
        OR (accepted_count > 0 AND first_accepted_mpa IS NOT NULL AND last_accepted_mpa IS NOT NULL)
    )
);

COMMENT ON TABLE measurement_mart.fact_record IS 'Одна строка на ряд манометра завершённого исследования с точками после остановки';
COMMENT ON TABLE measurement_mart.dim_well IS 'Версии принадлежности скважины к отчётной группе, SCD Type 2';
COMMIT;
