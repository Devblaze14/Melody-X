# ==========================================================================
# CHART 4: WHICH GENRE FAMILY CREATES THE MOST HITS?
# Goal: hit percentage per genre family (joins dataset with genre_family.csv)
# Hive counterpart: 02_hit_rate_by_family.hql
#
# Grain: songs_clean, matching the Hive query, because this is a genre
# question. The JOIN mirrors the LEFT JOIN + COALESCE in Hive: a genre that
# is not in the lookup is reported as "Other" rather than dropped.
# ==========================================================================

# --- load the shared loading/cleaning helpers ----------------------------
# Works both with "Rscript R-x.R" and with the RStudio Source button.
.find_common <- function() {
  d <- NULL
  m <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  if (length(m) > 0) d <- dirname(normalizePath(sub("^--file=", "", m[1])))
  if (is.null(d)) {
    for (i in seq_along(sys.frames())) {
      of <- sys.frames()[[i]]$ofile
      if (!is.null(of)) { d <- dirname(normalizePath(of)); break }
    }
  }
  tries <- c(if (!is.null(d)) file.path(d, "00_common.R"),
             "00_common.R", "r/00_common.R", "../r/00_common.R")
  for (p in tries) if (file.exists(p)) return(normalizePath(p))
  stop("Cannot find 00_common.R (expected next to this script, or in r/).",
       call. = FALSE)
}
source(.find_common())
library(ggplot2)

songs <- load_songs_clean()

family_path <- find_data_file("genre_family.csv")
message("Reading ", family_path)
family <- read.csv(family_path, header = FALSE,
                   col.names = c("track_genre", "family"),
                   stringsAsFactors = FALSE) %>%
  # trim and lower-case both sides, exactly like TRIM(LOWER(...)) in Hive;
  # one stray space here used to push a whole family into "Other"
  mutate(track_genre = tolower(trimws(track_genre)),
         family      = trimws(family)) %>%
  filter(track_genre != "") %>%
  distinct(track_genre, .keep_all = TRUE)

family_stats <- songs %>%
  left_join(family, by = "track_genre") %>%
  mutate(family = ifelse(is.na(family) | family == "", "Other", family)) %>%
  group_by(family) %>%
  summarise(
    total_songs = n(),
    hit_songs   = sum(is_hit),
    .groups = "drop"
  ) %>%
  mutate(hit_percent = round(100 * hit_songs / total_songs, 1)) %>%
  arrange(desc(hit_percent), family)

unmapped <- sum(family_stats$family == "Other")
if (unmapped > 0) {
  message("  note: some genres had no family in the lookup and are shown as 'Other'")
}
if (nrow(family_stats) == 0) stop("Nothing to plot.", call. = FALSE)

p <- ggplot(family_stats,
            aes(x = reorder(family, hit_percent), y = hit_percent)) +
  geom_col(fill = PALETTE$orange) +
  geom_text(aes(label = sprintf("%.1f%%  (%s/%s)",
                                hit_percent,
                                format(hit_songs, big.mark = ","),
                                format(total_songs, big.mark = ","))),
            hjust = -0.08, size = 3.1) +
  coord_flip() +
  scale_y_continuous(expand = expansion(mult = c(0, 0.30))) +
  labs(
    title    = "Hit Rate by Genre Family",
    subtitle = sprintf("Share of song-genre rows with popularity %d or more, 114 genres grouped into families",
                       HIT_MIN),
    x = "Genre family",
    y = "Hit rate (%)",
    caption = "Join: dataset.csv x genre_family.csv | grain: one row per song-genre pair"
  ) +
  theme_minimal(base_size = 12)

# Show the chart in RStudio. Guarded so that running the script with
# Rscript does not also leave an empty Rplots.pdf behind.
if (interactive()) print(p)
save_chart(p, "chart4_hit_rate_by_family.png")
