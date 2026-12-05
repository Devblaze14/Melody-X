-- ============================================================
-- 00_setup.hql   (run this ONCE, before any other query)
--
-- Creates the database and 4 tables:
--   spotify_raw   : the CSV exactly as downloaded (all columns as text)
--   genre_family  : small lookup table  (genre -> family), used for a JOIN
--   songs_clean   : cleaned data, ONE row per (song, genre)
--   songs_unique  : cleaned data, ONE row per song
--
-- HOW TO RUN
--   The HDFS folder is passed in from the command line, so this file never
--   has to be edited:
--
--     hive --hivevar musicdir=/user/$USER/music -f 00_setup.hql
--
--   (The previous version told you to run "sed -i s/YOURUSER/$USER/g" first.
--   That permanently rewrote this file, so it only ever worked for the first
--   username it was run with and left the project in a modified state.)
-- ============================================================

CREATE DATABASE IF NOT EXISTS music;
USE music;

-- ------------------------------------------------------------
-- TABLE 1: raw data (points to the folder we uploaded to HDFS)
--
-- OpenCSVSerde is needed because artist, album and song names contain commas
-- inside "quotes". It reads every column as STRING; the types are converted
-- in TABLE 3.
--
-- escapeChar is "\"" (a double quote), NOT "\\" as before. The Spotify CSV
-- follows RFC 4180, which escapes a quote inside a quoted field by DOUBLING
-- it ("Say ""Hello"""). Declaring the backslash as the escape character made
-- OpenCSV swallow any genuine backslash that appears in a song title.
-- ------------------------------------------------------------
DROP TABLE IF EXISTS spotify_raw;
CREATE EXTERNAL TABLE spotify_raw (
    idx              STRING,
    track_id         STRING,
    artists          STRING,
    album_name       STRING,
    track_name       STRING,
    popularity       STRING,
    duration_ms      STRING,
    is_explicit      STRING,
    danceability     STRING,
    energy           STRING,
    song_key         STRING,
    loudness         STRING,
    song_mode        STRING,
    speechiness      STRING,
    acousticness     STRING,
    instrumentalness STRING,
    liveness         STRING,
    valence          STRING,
    tempo            STRING,
    time_signature   STRING,
    track_genre      STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES ("separatorChar" = ",", "quoteChar" = "\"", "escapeChar" = "\"")
STORED AS TEXTFILE
LOCATION '${hivevar:musicdir}/raw'
TBLPROPERTIES ("skip.header.line.count" = "1");

-- ------------------------------------------------------------
-- TABLE 2: genre -> family lookup (116 rows, from data/genre_family.csv)
-- TRIM is applied to BOTH columns wherever this table is used, so a stray
-- space, or the trailing carriage return a CRLF file leaves on the last
-- column, cannot make the JOIN miss. This is the normal case on Windows.
-- ------------------------------------------------------------
DROP TABLE IF EXISTS genre_family;
CREATE EXTERNAL TABLE genre_family (
    genre   STRING,
    family  STRING
)
ROW FORMAT DELIMITED FIELDS TERMINATED BY ','
STORED AS TEXTFILE
LOCATION '${hivevar:musicdir}/lookup';

-- ------------------------------------------------------------
-- STAGING VIEW: cast once, reuse everywhere.
--
-- The previous version called CAST(popularity AS INT) three times in the same
-- statement (twice in the SELECT, once in the WHERE). Casting once in a view
-- is easier to read and lets the cleaning rules live in exactly one place, so
-- the R scripts can be matched to them line by line.
--
-- A CAST that fails returns NULL in Hive, which is how bad values are found.
-- ------------------------------------------------------------
DROP VIEW IF EXISTS songs_typed;
CREATE VIEW songs_typed AS
SELECT
    TRIM(track_id)                          AS track_id,
    TRIM(artists)                           AS artists,
    TRIM(SPLIT(artists, ';')[0])            AS main_artist,
    TRIM(track_name)                        AS track_name,
    TRIM(LOWER(track_genre))                AS track_genre,
    CAST(popularity  AS INT)                AS popularity,
    CAST(duration_ms AS INT)                AS duration_ms,
    -- 'True'/'False' in the file, but accept any case and 0/1 as well
    CASE WHEN LOWER(TRIM(is_explicit)) IN ('true', '1') THEN 1 ELSE 0 END AS is_explicit,
    CAST(danceability     AS DOUBLE)        AS danceability,
    CAST(energy           AS DOUBLE)        AS energy,
    CAST(loudness         AS DOUBLE)        AS loudness,
    CAST(speechiness      AS DOUBLE)        AS speechiness,
    CAST(acousticness     AS DOUBLE)        AS acousticness,
    CAST(instrumentalness AS DOUBLE)        AS instrumentalness,
    CAST(liveness         AS DOUBLE)        AS liveness,
    CAST(valence          AS DOUBLE)        AS valence,
    CAST(tempo            AS DOUBLE)        AS tempo
FROM spotify_raw;

-- ------------------------------------------------------------
-- TABLE 3: cleaned data, ONE row per (song, genre)
--
-- Cleaning rules (the R scripts apply exactly these same rules):
--   R1  track_name must be present
--   R2  track_id must be present      (needed to de-duplicate)
--   R3  track_genre must be present
--   R4  popularity must be a number in 0..100
--   R5  duration_ms must be a number greater than 0
--   R6  is_hit = 1 when popularity >= 70
--   R7  ONE row per (track_id, track_genre)
--
-- Rule R7 is new and it matters. The CSV repeats some rows verbatim inside a
-- single genre. Without R7 those songs were counted twice in every per-genre
-- figure. A song that genuinely belongs to several genres still keeps one row
-- in each of them, which is what a "per genre" question needs.
--
-- The de-duplication is DETERMINISTIC. The old version ordered only by
-- "popularity DESC"; when the same song appeared twice with the SAME
-- popularity, Hive was free to keep either row, so track_genre and the audio
-- features could change between two runs of the very same script. Every
-- ORDER BY below ends in a unique tie-breaker so the result is repeatable.
-- ------------------------------------------------------------
DROP TABLE IF EXISTS songs_clean;
CREATE TABLE songs_clean
STORED AS ORC
AS
SELECT
    track_id,
    artists,
    main_artist,
    track_name,
    track_genre,
    popularity,
    CASE WHEN popularity >= 70 THEN 1 ELSE 0 END AS is_hit,
    duration_ms / 60000.0                        AS duration_min,
    is_explicit,
    danceability, energy, loudness, speechiness, acousticness,
    instrumentalness, liveness, valence, tempo
FROM (
    SELECT
        t.*,
        ROW_NUMBER() OVER (
            PARTITION BY track_id, track_genre
            ORDER BY popularity DESC, track_name ASC, artists ASC
        ) AS rn
    FROM songs_typed t
    WHERE track_name  IS NOT NULL AND track_name  <> ''      -- R1
      AND track_id    IS NOT NULL AND track_id    <> ''      -- R2
      AND track_genre IS NOT NULL AND track_genre <> ''      -- R3
      AND popularity  IS NOT NULL                            -- R4
      AND popularity  BETWEEN 0 AND 100                      -- R4
      AND duration_ms IS NOT NULL AND duration_ms > 0        -- R5
) d
WHERE rn = 1;                                                -- R7

-- ------------------------------------------------------------
-- TABLE 4: ONE row per song
--
-- The same song can be filed under several genres. For every question that is
-- NOT about genres (artists, audio features, duration, mood, explicitness) we
-- keep a single copy so nothing is double counted. We keep the most popular
-- copy, and on a tie the alphabetically first genre, so the choice is
-- deterministic and the same on every run.
-- ------------------------------------------------------------
DROP TABLE IF EXISTS songs_unique;
CREATE TABLE songs_unique
STORED AS ORC
AS
SELECT
    track_id, artists, main_artist, track_name, track_genre,
    popularity, is_hit, duration_min, is_explicit,
    danceability, energy, loudness, speechiness, acousticness,
    instrumentalness, liveness, valence, tempo
FROM (
    SELECT
        c.*,
        ROW_NUMBER() OVER (
            PARTITION BY track_id
            ORDER BY popularity DESC, track_genre ASC
        ) AS rn
    FROM songs_clean c
) t
WHERE rn = 1;

-- ============================================================
-- QUICK CHECKS  (screenshot these for the report)
-- Every number the cleaning step changes is reported, so the gap between the
-- raw file, the MapReduce output and the Hive tables can be explained instead
-- of guessed at.
-- ============================================================
SELECT 'rows in raw CSV'                  AS check_name, COUNT(*) AS value FROM spotify_raw;
SELECT 'rows failing a cleaning rule'     AS check_name,
       COUNT(*) AS value
FROM songs_typed
WHERE track_name  IS NULL OR track_name  = ''
   OR track_id    IS NULL OR track_id    = ''
   OR track_genre IS NULL OR track_genre = ''
   OR popularity  IS NULL OR popularity NOT BETWEEN 0 AND 100
   OR duration_ms IS NULL OR duration_ms <= 0;
SELECT 'rows in songs_clean'              AS check_name, COUNT(*) AS value FROM songs_clean;
SELECT 'distinct songs (track_id)'        AS check_name, COUNT(DISTINCT track_id) AS value FROM songs_clean;
SELECT 'rows in songs_unique'             AS check_name, COUNT(*) AS value FROM songs_unique;
SELECT 'genres in songs_clean'            AS check_name, COUNT(DISTINCT track_genre) AS value FROM songs_clean;
SELECT 'genres in lookup table'           AS check_name, COUNT(*) AS value FROM genre_family;
SELECT 'genres with NO family in lookup'  AS check_name, COUNT(*) AS value
FROM (
    SELECT c.track_genre
    FROM songs_clean c
    LEFT JOIN genre_family f ON c.track_genre = TRIM(LOWER(f.genre))
    WHERE f.genre IS NULL
    GROUP BY c.track_genre
) x;
SELECT 'rows with a missing audio feature' AS check_name, COUNT(*) AS value
FROM songs_clean
WHERE energy IS NULL OR valence IS NULL OR danceability IS NULL;
