SET hive.cli.print.header=true;
USE music;

-- QUERY 7: Which "mood" produces the most hits?
--   energy  (0 = calm, 1 = intense)
--   valence (0 = sad,  1 = happy)
-- Splitting both at 0.5 gives four moods.
--
-- Table: songs_unique (one row per song).
--
-- THE NULL BUG THIS FIXES
--   The old CASE had no NULL branch. Its ELSE caught both "energy < 0.5 AND
--   valence < 0.5" AND every row where energy or valence was missing, so songs
--   with no audio features were silently reported as "Sad and Calm" and
--   inflated that bucket's totals. A missing feature is not a mood, so such
--   rows now go to their own clearly labelled bucket. If that bucket shows 0
--   songs, nothing was affected -- and that is worth being able to state.
SELECT
    mood,
    COUNT(*)                                   AS total_songs,
    SUM(is_hit)                                AS hit_songs,
    ROUND(100.0 * SUM(is_hit) / COUNT(*), 2)   AS hit_percent
FROM (
    SELECT
        is_hit,
        CASE
            WHEN energy IS NULL OR valence IS NULL      THEN '5. Unknown (feature missing)'
            WHEN energy >= 0.5 AND valence >= 0.5        THEN '1. Happy and Energetic'
            WHEN energy >= 0.5 AND valence <  0.5        THEN '2. Angry and Intense'
            WHEN energy <  0.5 AND valence >= 0.5        THEN '3. Peaceful and Positive'
            ELSE                                              '4. Sad and Calm'
        END AS mood
    FROM songs_unique
) t
GROUP BY mood
ORDER BY hit_percent DESC, mood ASC;
