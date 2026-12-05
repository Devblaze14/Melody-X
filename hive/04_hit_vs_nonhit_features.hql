SET hive.cli.print.header=true;
USE music;

-- QUERY 4: What do hit songs sound like compared to non-hits?
--
-- Table: songs_unique (one row per song).
--
-- is_hit is kept in the SELECT list on purpose. The old version ordered by a
-- column that was not selected, which older Hive versions reject with
-- "Invalid table alias or column reference". Selecting it is also honest
-- output: the reader can see which row is which without decoding the label.
--
-- AVG() skips NULLs, so a feature that is missing on a few rows is averaged
-- over slightly fewer songs than the "songs" column shows. songs_with_features
-- makes that visible rather than leaving it implied.
SELECT
    is_hit,
    CASE WHEN is_hit = 1 THEN 'Hit (70+)' ELSE 'Non-hit' END AS song_type,
    COUNT(*)                         AS songs,
    COUNT(energy)                    AS songs_with_features,
    ROUND(AVG(danceability), 3)      AS avg_danceability,
    ROUND(AVG(energy), 3)            AS avg_energy,
    ROUND(AVG(valence), 3)           AS avg_valence_happiness,
    ROUND(AVG(acousticness), 3)      AS avg_acousticness,
    ROUND(AVG(loudness), 2)          AS avg_loudness_db,
    ROUND(AVG(tempo), 1)             AS avg_tempo_bpm,
    ROUND(AVG(duration_min), 2)      AS avg_duration_min
FROM songs_unique
GROUP BY is_hit
ORDER BY is_hit DESC;
