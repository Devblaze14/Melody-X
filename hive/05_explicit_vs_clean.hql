SET hive.cli.print.header=true;
USE music;

-- QUERY 5: Do explicit songs do better than clean songs?
--
-- Table: songs_unique (one row per song).
-- is_explicit is selected as well as grouped, for the same portability reason
-- as in Query 4.
SELECT
    is_explicit,
    CASE WHEN is_explicit = 1 THEN 'Explicit' ELSE 'Not explicit' END AS lyrics_type,
    COUNT(*)                                   AS total_songs,
    ROUND(AVG(popularity), 2)                  AS avg_popularity,
    SUM(is_hit)                                AS hit_songs,
    ROUND(100.0 * SUM(is_hit) / COUNT(*), 2)   AS hit_percent
FROM songs_unique
GROUP BY is_explicit
ORDER BY is_explicit DESC;
