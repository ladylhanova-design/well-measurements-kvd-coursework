-- Кандидаты по результатам эксперимента. Запускать по нужному профилю нагрузки.
-- Этот файл создаёт весь демонстрационный набор, включая конкурирующие индексы по времени.
BEGIN;

CREATE INDEX IF NOT EXISTS pressure_reading_measured_btree_idx
    ON well_measurements.pressure_reading USING btree (measured_at);

CREATE INDEX IF NOT EXISTS pressure_reading_problem_partial_idx
    ON well_measurements.pressure_reading (record_id, measured_at)
    WHERE quality_status <> 'accepted';

CREATE INDEX IF NOT EXISTS pressure_reading_measured_brin_idx
    ON well_measurements.pressure_reading USING brin (measured_at) WITH (pages_per_range = 16);

COMMIT;
