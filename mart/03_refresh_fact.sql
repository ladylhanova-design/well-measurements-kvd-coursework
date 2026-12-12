BEGIN ISOLATION LEVEL REPEATABLE READ;
LOCK TABLE measurement_mart.fact_record IN SHARE ROW EXCLUSIVE MODE;

CREATE TEMP TABLE eligible_record ON COMMIT DROP AS
SELECT r.record_id, r.gauge_id, r.record_code, t.test_code, t.shut_in_at, t.well_id,
       (t.shut_in_at AT TIME ZONE 'UTC')::date AS event_date
FROM well_measurements.pressure_record AS r
JOIN well_measurements.well_test AS t USING (test_id)
WHERE t.observation_ended_at IS NOT NULL
  AND EXISTS (
    SELECT 1 FROM well_measurements.pressure_reading AS p
    WHERE p.record_id = r.record_id AND p.measured_at >= t.shut_in_at
  );

CREATE TEMP TABLE staged_fact ON COMMIT DROP AS
WITH quality AS (
    SELECT r.record_id,
           count(*)::integer AS point_count,
           count(*) FILTER (WHERE p.quality_status = 'accepted')::integer AS accepted_count,
           count(*) FILTER (WHERE p.quality_status = 'suspect')::integer AS suspect_count,
           count(*) FILTER (WHERE p.quality_status = 'rejected')::integer AS rejected_count
    FROM eligible_record AS r
    JOIN well_measurements.pressure_reading AS p USING (record_id)
    WHERE p.measured_at >= r.shut_in_at
    GROUP BY r.record_id
)
SELECT r.record_id AS source_record_id, w.well_key, r.event_date, r.gauge_id, r.shut_in_at,
       r.test_code, r.record_code, q.point_count, q.accepted_count, q.suspect_count, q.rejected_count,
       first_point.pressure_mpa AS first_accepted_mpa, last_point.pressure_mpa AS last_accepted_mpa
FROM eligible_record AS r
JOIN quality AS q USING (record_id)
JOIN measurement_mart.dim_date AS d USING (event_date)
JOIN measurement_mart.dim_gauge AS g USING (gauge_id)
JOIN measurement_mart.dim_well AS w ON w.source_well_id = r.well_id
    AND tstzrange(w.valid_from, w.valid_to, '[)') @> r.shut_in_at
LEFT JOIN LATERAL (
    SELECT p.pressure_mpa
    FROM well_measurements.pressure_reading AS p
    WHERE p.record_id = r.record_id AND p.measured_at >= r.shut_in_at AND p.quality_status = 'accepted'
    ORDER BY p.measured_at ASC LIMIT 1
) AS first_point ON true
LEFT JOIN LATERAL (
    SELECT p.pressure_mpa
    FROM well_measurements.pressure_reading AS p
    WHERE p.record_id = r.record_id AND p.measured_at >= r.shut_in_at AND p.quality_status = 'accepted'
    ORDER BY p.measured_at DESC LIMIT 1
) AS last_point ON true;

DO $$
BEGIN
    IF (SELECT count(*) FROM staged_fact) <> (SELECT count(*) FROM eligible_record) THEN
        RAISE EXCEPTION 'Не все ряды получили измерения витрины. Сначала обновите измерения звезды';
    END IF;
END;
$$;

INSERT INTO measurement_mart.fact_record AS current
    (source_record_id, well_key, event_date, gauge_id, shut_in_at, test_code, record_code,
     point_count, accepted_count, suspect_count, rejected_count, first_accepted_mpa, last_accepted_mpa)
SELECT source_record_id, well_key, event_date, gauge_id, shut_in_at, test_code, record_code,
       point_count, accepted_count, suspect_count, rejected_count, first_accepted_mpa, last_accepted_mpa
FROM staged_fact
ON CONFLICT (source_record_id) DO UPDATE SET
    well_key = excluded.well_key, event_date = excluded.event_date, gauge_id = excluded.gauge_id,
    shut_in_at = excluded.shut_in_at, test_code = excluded.test_code, record_code = excluded.record_code,
    point_count = excluded.point_count, accepted_count = excluded.accepted_count,
    suspect_count = excluded.suspect_count, rejected_count = excluded.rejected_count,
    first_accepted_mpa = excluded.first_accepted_mpa, last_accepted_mpa = excluded.last_accepted_mpa;

DELETE FROM measurement_mart.fact_record AS f
WHERE NOT EXISTS (SELECT 1 FROM staged_fact AS s WHERE s.source_record_id = f.source_record_id);

COMMIT;
