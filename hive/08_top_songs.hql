SET hive.cli.print.header=true;
USE music;

-- QUERY 8: The 10 most popular songs in the dataset
--
-- Table: songs_unique, which holds one row per track_id.
--
-- ONE MORE DE-DUPLICATION IS NEEDED HERE
--   track_id is Spotify's ID for a RECORDING, not for a song. The same song
--   released on a single and again on an album has two different track_ids, so
--   de-duplicating by track_id alone is not enough for a "top songs" list: the
--   old version could fill several of its ten places with the same song.
--   Grouping by (song title, main artist) collapses those re-releases and
--   keeps the most popular version, so the list really is ten different songs.
--   Note this grouping is used ONLY here; the per-song statistics elsewhere
--   stay on the track_id grain, which is the grain Spotify's own features are
--   measured on.
SELECT
    track_name,
    main_artist,
    MAX(popularity)                                      AS popularity,
    COUNT(*)                                             AS versions_in_dataset,
    MIN(track_genre)                                     AS a_genre
FROM songs_unique
GROUP BY LOWER(track_name), LOWER(main_artist), track_name, main_artist
ORDER BY popularity DESC, track_name ASC, main_artist ASC
LIMIT 10;
