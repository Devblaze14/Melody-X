# ==========================================================================
# 00_common.R  -- shared loading and cleaning for every chart script
#
# WHY THIS FILE EXISTS
#   The six chart scripts each used to call read.csv("dataset.csv") and then
#   work straight off the raw columns. That caused three problems:
#
#   1. NO CLEANING. Hive's songs_clean table drops rows with a missing song
#      name, a non-numeric popularity or a zero duration; R kept them. The two
#      halves of the project therefore reported numbers from different row
#      sets and could not be reconciled.
#
#   2. SILENT TYPE DAMAGE. read.csv() turns a whole column into text as soon
#      as ONE value in it is not a number. The dataset has such a row. After
#      that, popularity >= 70 is a STRING comparison: "8" >= "70" is TRUE
#      because "8" sorts after "7". Every hit count in the project would have
#      been wrong, with no error message. Nothing warned about it.
#
#   3. NON-DETERMINISTIC DE-DUPLICATION. distinct(track_id, .keep_all = TRUE)
#      after arrange(desc(popularity)) keeps an arbitrary row whenever two
#      copies of a song share the same popularity, so a re-run could change
#      the genre and the audio features of a song.
#
#   Everything below is written once here and used by all six scripts, so R
#   and Hive now apply exactly the same rules. The rule numbers R1..R7 match
#   the comments in hive/00_setup.hql line for line.
# ==========================================================================

suppressPackageStartupMessages({
  library(dplyr)
})

# The one place the hit threshold is defined on the R side.
# It must match HIT_LIMIT in mapreduce/GenreHitCount.java and the 70 in
# hive/00_setup.hql. Change all three together.
HIT_MIN <- 70

PALETTE <- list(
  green  = "#1DB954",   # Spotify green
  grey   = "#9E9E9E",
  blue   = "#1F77B4",
  orange = "#FF7F0E",
  purple = "#9467BD",
  red    = "#D62728"
)

# --------------------------------------------------------------------------
# Where am I? Used to find data files and to source this file reliably.
# --------------------------------------------------------------------------
script_dir <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  hit  <- grep("^--file=", args, value = TRUE)
  if (length(hit) > 0) {
    return(dirname(normalizePath(sub("^--file=", "", hit[1]))))
  }
  # RStudio "Source" button
  for (i in seq_along(sys.frames())) {
    of <- sys.frames()[[i]]$ofile
    if (!is.null(of)) return(dirname(normalizePath(of)))
  }
  getwd()
}

# --------------------------------------------------------------------------
# Find a data file instead of demanding one exact working directory.
#
# The old scripts only looked in getwd(), so the README had to tell you to
# copy both CSVs into the charts folder first; forgetting that step produced
# the bare message "cannot open file 'dataset.csv'". We now look in the
# obvious places and, if the file really is missing, say so in a way that
# tells you what to do.
# --------------------------------------------------------------------------
find_data_file <- function(filename) {
  here <- tryCatch(script_dir(), error = function(e) getwd())
  candidates <- c(
    file.path(getwd(), filename),
    file.path(getwd(), "data", filename),
    file.path(getwd(), "..", "data", filename),
    file.path(here, filename),
    file.path(here, "..", "data", filename),
    file.path(here, "..", "..", "data", filename)
  )
  for (p in candidates) {
    if (file.exists(p)) return(normalizePath(p))
  }
  stop(sprintf(
    paste0("Could not find '%s'.\n",
           "  Looked in:\n%s\n",
           "  Put %s in the project's data/ folder, or run the script from a\n",
           "  folder that contains it."),
    filename,
    paste("   -", candidates, collapse = "\n"),
    filename), call. = FALSE)
}

# --------------------------------------------------------------------------
# Force a column to numeric, and REPORT what could not be converted instead
# of letting it turn into NA quietly.
# --------------------------------------------------------------------------
to_numeric <- function(x, column_name) {
  if (is.numeric(x)) return(x)
  converted <- suppressWarnings(as.numeric(as.character(x)))
  bad <- sum(is.na(converted) & !is.na(x) & trimws(as.character(x)) != "")
  if (bad > 0) {
    message(sprintf("  note: %d value(s) in '%s' were not numeric and became NA",
                    bad, column_name))
  }
  converted
}

# --------------------------------------------------------------------------
# load_songs_clean()
#   The R equivalent of Hive's songs_clean table:
#   one row per (track_id, track_genre), cleaned, with is_hit added.
#   Use this for GENRE questions.
# --------------------------------------------------------------------------
load_songs_clean <- function(verbose = TRUE) {
  path <- find_data_file("dataset.csv")
  if (verbose) message("Reading ", path)

  raw <- read.csv(path, stringsAsFactors = FALSE, check.names = TRUE)

  # ---- tolerate alternative column names -------------------------------
  # Mirrors HeaderSchema.java on the MapReduce side: if the file names a
  # column differently, rename it rather than failing. Only the two columns
  # the whole project depends on are aliased; the rest are filled with NA so
  # a dataset missing an optional audio feature still produces most charts.
  aliases <- list(
    popularity  = c("popularity", "track_popularity", "song_popularity"),
    track_genre = c("track_genre", "genre", "playlist_genre", "genres"),
    track_name  = c("track_name", "name", "title", "song"),
    artists     = c("artists", "artist", "artist_name"),
    track_id    = c("track_id", "id", "song_id"),
    duration_ms = c("duration_ms", "duration", "length_ms")
  )
  for (target in names(aliases)) {
    if (!target %in% names(raw)) {
      found <- intersect(aliases[[target]], names(raw))
      if (length(found) > 0) {
        names(raw)[names(raw) == found[1]] <- target
        message(sprintf("  note: using column '%s' as '%s'", found[1], target))
      }
    }
  }

  # Columns we cannot work without.
  essential <- c("popularity", "track_genre")
  missing_essential <- setdiff(essential, names(raw))
  if (length(missing_essential) > 0) {
    stop(sprintf(
      paste0("dataset.csv has no %s column.\n",
             "  Columns found: %s\n",
             "  Rename the column in the CSV, or add its name to 'aliases' in r/00_common.R."),
      paste(missing_essential, collapse = " and "),
      paste(names(raw), collapse = ", ")), call. = FALSE)
  }

  # Optional columns: create them as NA rather than failing. Charts that need
  # them will simply have nothing to draw for that feature.
  optional <- c("track_id", "artists", "track_name", "duration_ms", "explicit",
                "danceability", "energy", "loudness", "speechiness",
                "acousticness", "instrumentalness", "liveness", "valence", "tempo")
  for (cc in setdiff(optional, names(raw))) {
    message(sprintf("  note: column '%s' is absent - filling with NA", cc))
    raw[[cc]] <- NA
  }
  # track_id is used to de-duplicate; without one, every row is its own song.
  if (all(is.na(raw$track_id))) {
    message("  note: no track_id - using row number, so no de-duplication happens")
    raw$track_id <- as.character(seq_len(nrow(raw)))
  }

  n_raw <- nrow(raw)

  # ---- types: never trust read.csv's guess -------------------------------
  num_cols <- c("popularity", "duration_ms", "danceability", "energy",
                "loudness", "speechiness", "acousticness",
                "instrumentalness", "liveness", "valence", "tempo")
  for (cc in num_cols) raw[[cc]] <- to_numeric(raw[[cc]], cc)

  songs <- raw %>%
    mutate(
      track_id    = trimws(as.character(track_id)),
      artists     = trimws(as.character(artists)),
      track_name  = trimws(as.character(track_name)),
      track_genre = tolower(trimws(as.character(track_genre))),
      main_artist = trimws(sub(";.*$", "", artists)),
      # 'True'/'False' in the file; accept any case and 0/1 too
      is_explicit = as.integer(tolower(trimws(as.character(explicit)))
                               %in% c("true", "1"))
    ) %>%
    # R1 song name present | R2 id present | R3 genre present
    filter(!is.na(track_name),  track_name  != "",
           !is.na(track_id),    track_id    != "",
           !is.na(track_genre), track_genre != "",
           # R4 popularity is a number in 0..100
           !is.na(popularity), popularity >= 0, popularity <= 100,
           # R5 duration is a number above zero
           !is.na(duration_ms), duration_ms > 0) %>%
    mutate(
      is_hit       = as.integer(popularity >= HIT_MIN),   # R6
      duration_min = duration_ms / 60000
    )

  n_rules <- nrow(songs)

  # R7 one row per (track_id, track_genre), deterministic.
  # Same ordering as the ROW_NUMBER() in hive/00_setup.hql.
  songs <- songs %>%
    arrange_c(track_id, track_genre, desc(popularity), track_name, artists) %>%
    distinct(track_id, track_genre, .keep_all = TRUE)

  if (verbose) {
    message(sprintf("  raw rows                      : %d", n_raw))
    message(sprintf("  removed by cleaning rules R1-R5: %d", n_raw - n_rules))
    message(sprintf("  removed as duplicate (id,genre): %d", n_rules - nrow(songs)))
    message(sprintf("  rows in songs_clean           : %d", nrow(songs)))
  }

  if (nrow(songs) == 0) {
    stop("No rows survived cleaning. Is dataset.csv the right file?", call. = FALSE)
  }
  songs
}

# --------------------------------------------------------------------------
# to_songs_unique()
#   The R equivalent of Hive's songs_unique table: one row per track_id,
#   keeping the most popular copy and, on a tie, the alphabetically first
#   genre. Use this for every question that is NOT about genres.
# --------------------------------------------------------------------------
to_songs_unique <- function(songs_clean, verbose = TRUE) {
  out <- songs_clean %>%
    arrange_c(track_id, desc(popularity), track_genre) %>%
    distinct(track_id, .keep_all = TRUE)
  if (verbose) {
    message(sprintf("  rows in songs_unique          : %d", nrow(out)))
  }
  out
}

# --------------------------------------------------------------------------
# arrange_c(): arrange() with C (byte) collation when the installed dplyr
# supports it, so the de-duplication tie-breakers do not depend on the
# machine's locale. Falls back to plain arrange() on older dplyr.
# --------------------------------------------------------------------------
arrange_c <- function(.data, ...) {
  if (utils::packageVersion("dplyr") >= "1.1.0") {
    dplyr::arrange(.data, ..., .locale = "C")
  } else {
    dplyr::arrange(.data, ...)
  }
}

# --------------------------------------------------------------------------
# save_chart(): one place for size, resolution and the "saved X" message.
# --------------------------------------------------------------------------
save_chart <- function(plot, filename, width = 9, height = 6) {
  ggplot2::ggsave(filename, plot = plot, width = width, height = height,
                  dpi = 120, bg = "white")
  message("  saved ", normalizePath(filename))
  invisible(filename)
}
