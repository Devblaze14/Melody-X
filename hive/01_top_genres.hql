SET hive.cli.print.header=true;
USE music;

-- QUERY 1: Which 10 genres have the highest average popularity?
--
-- Table: songs_clean, because a genre question needs one row per
-- (song, genre) pair -- a song filed under three genres should count in all
-- three. songs_clean already removed rows the CSV repeated verbatim inside a
-- single genre, so no song is counted twice within the same genre.
--
-- This is the Hive counterpart of MapReduce Job 2. The two answers are close
-- but not necessarily identical: Job 2 reads the raw CSV, this reads the
-- cleaned, de-duplicated table. 00_setup.hql prints how many rows the
-- difference comes from.
SELECT
    track_genre,
    COUNT(*)                   AS total_songs,
    ROUND(AVG(popularity), 2)  AS avg_popularity,
    SUM(is_hit)                AS hit_songs
FROM songs_clean
GROUP BY track_genre
ORDER BY avg_popularity DESC, track_genre ASC
LIMIT 10;
