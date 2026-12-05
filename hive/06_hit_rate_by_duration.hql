SET hive.cli.print.header=true;
USE music;

-- QUERY 6: Is there an ideal song length for a hit?
--
-- Table: songs_unique (one row per song).
-- The inner query puts every song in a length bucket, the outer one counts
-- hits per bucket. Buckets are numbered so ORDER BY puts them in length order
-- rather than alphabetical order.
--
-- duration_min cannot be NULL here: songs_clean required duration_ms > 0, so
-- every surviving row has a real length and no song can escape the buckets.
SELECT
    duration_bucket,
    COUNT(*)                                   AS total_songs,
    SUM(is_hit)                                AS hit_songs,
    ROUND(100.0 * SUM(is_hit) / COUNT(*), 2)   AS hit_percent,
    ROUND(AVG(popularity), 2)                  AS avg_popularity
FROM (
    SELECT
        is_hit,
        popularity,
        CASE
            WHEN duration_min <  2 THEN '1. Under 2 min'
            WHEN duration_min <  3 THEN '2. 2 to 3 min'
            WHEN duration_min <  4 THEN '3. 3 to 4 min'
            WHEN duration_min <  5 THEN '4. 4 to 5 min'
            ELSE                        '5. Over 5 min'
        END AS duration_bucket
    FROM songs_unique
) t
GROUP BY duration_bucket
ORDER BY duration_bucket;
