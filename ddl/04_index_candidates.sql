-- Поиск замеров за короткий период по всем рядам.
-- Индекс (series_id, measured_at) удобен, когда известен ряд.
CREATE INDEX IF NOT EXISTS pressure_reading_measured_btree_idx
    ON well_measurements.pressure_reading USING btree (measured_at);

-- Для проверки качества. В индекс попадают только сомнительные и отклонённые замеры.
CREATE INDEX IF NOT EXISTS pressure_reading_problem_partial_idx
    ON well_measurements.pressure_reading (series_id, measured_at)
    WHERE quality_status <> 'accepted';

-- Для диапазонов времени. BRIN хранит границы времени для групп страниц.
CREATE INDEX IF NOT EXISTS pressure_reading_measured_brin_idx
    ON well_measurements.pressure_reading USING brin (measured_at)
    WITH (pages_per_range = 16);
