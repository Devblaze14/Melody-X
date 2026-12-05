SET hive.cli.print.header=true;
USE music;

-- QUERY 2 (JOIN): What percentage of songs become hits in each genre family?
--
-- songs_clean is joined with the small genre_family lookup table, which groups
-- the 114 genres into 11 families.
--
-- LEFT JOIN + COALESCE: a genre that is missing from the lookup is reported
-- under "Other" instead of silently disappearing. 00_setup.hql prints how many
-- genres (if any) land there.
--
-- TRIM on BOTH lookup columns. This matters on Windows: a CSV unzipped there
-- keeps CRLF line endings, and Hive's TEXTFILE reader splits on \n only, so the
-- LAST column of every row (here: family) arrives with a trailing carriage
-- return. Without TRIM the join key would miss and every family name would
-- carry an invisible \r into the output and the charts.
--
-- No division by zero is possible: COUNT(*) is at least 1 inside every group
-- produced by GROUP BY.
SELECT
    COALESCE(TRIM(f.family), 'Other')          AS genre_family,
    COUNT(*)                                   AS total_songs,
    SUM(c.is_hit)                              AS hit_songs,
    ROUND(100.0 * SUM(c.is_hit) / COUNT(*), 2) AS hit_percent
FROM songs_clean c
LEFT JOIN genre_family f
       ON c.track_genre = TRIM(LOWER(f.genre))
GROUP BY COALESCE(TRIM(f.family), 'Other')
ORDER BY hit_percent DESC, genre_family ASC;
