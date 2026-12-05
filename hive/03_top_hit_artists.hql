SET hive.cli.print.header=true;
USE music;

-- QUERY 3: Which 10 artists have the most hit songs (popularity >= 70)?
--
-- Table: songs_unique, so a song listed under several genres is counted once.
--
-- "Artist" here means the MAIN artist: the first name in the semicolon-
-- separated artists field. A featured artist does not get credit for the hit.
-- That is a deliberate definition, not an accident -- splitting credit across
-- every collaborator would need a different (exploded) table.
--
-- Column naming: the average below is the average popularity OF THAT ARTIST'S
-- HIT SONGS only, because the WHERE clause already dropped their non-hits. The
-- old name "avg_popularity" read as if it covered the artist's whole
-- catalogue. The extra avg_popularity_all_songs column gives that figure too,
-- so the two cannot be confused.
SELECT
    h.main_artist,
    COUNT(*)                        AS hit_songs,
    ROUND(AVG(h.popularity), 1)     AS avg_popularity_of_hits,
    MAX(a.songs_total)              AS songs_total,
    MAX(a.avg_all)                  AS avg_popularity_all_songs
FROM songs_unique h
JOIN (
    SELECT main_artist,
           COUNT(*)                  AS songs_total,
           ROUND(AVG(popularity), 1) AS avg_all
    FROM songs_unique
    GROUP BY main_artist
) a ON h.main_artist = a.main_artist
WHERE h.is_hit = 1
GROUP BY h.main_artist
ORDER BY hit_songs DESC, avg_popularity_of_hits DESC, h.main_artist ASC
LIMIT 10;
