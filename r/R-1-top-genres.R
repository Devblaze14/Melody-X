# ==========================================================================
# CHART 1: GENRE POPULARITY
# Goal: the Top 10 genres by average popularity
# Hive counterpart: 01_top_genres.hql    MapReduce counterpart: Job 2
#
# Grain: songs_clean (one row per song-genre pair), because a genre question
# should count a song in every genre it is filed under.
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

genre_stats <- songs %>%
  group_by(track_genre) %>%
  summarise(
    total_songs    = n(),
    avg_popularity = round(mean(popularity), 1),
    .groups = "drop"
  ) %>%
  # tie-break on the name so the Top 10 is the same on every run
  arrange(desc(avg_popularity), track_genre) %>%
  head(10)

if (nrow(genre_stats) == 0) stop("No genres to plot.", call. = FALSE)

p <- ggplot(genre_stats,
            aes(x = reorder(track_genre, avg_popularity), y = avg_popularity)) +
  geom_col(fill = PALETTE$green) +
  geom_text(aes(label = sprintf("%.1f", avg_popularity)), hjust = -0.15, size = 3.5) +
  coord_flip() +
  # headroom so the value labels are never clipped at the panel edge
  scale_y_continuous(expand = expansion(mult = c(0, 0.12))) +
  labs(
    title    = "Top 10 Genres by Average Popularity",
    subtitle = sprintf("Mean Spotify popularity per genre, %s song-genre rows after cleaning",
                       format(nrow(songs), big.mark = ",")),
    x = "Genre",
    y = "Average popularity score (0-100)",
    caption = "Source: Spotify Tracks Dataset | grain: one row per song-genre pair"
  ) +
  theme_minimal(base_size = 12)

# Show the chart in RStudio. Guarded so that running the script with
# Rscript does not also leave an empty Rplots.pdf behind.
if (interactive()) print(p)
save_chart(p, "chart1_top_genres.png")

