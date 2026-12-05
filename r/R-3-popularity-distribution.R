# ==========================================================================
# CHART 3: HOW RARE IS A HIT?
# Goal: the distribution of popularity, with the hit line drawn at HIT_MIN
#
# Grain: songs_unique (one row per song) -- a song filed under five genres
# must not add five bars to the histogram.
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

songs        <- load_songs_clean()
unique_songs <- to_songs_unique(songs)

if (nrow(unique_songs) == 0) stop("Nothing to plot.", call. = FALSE)

n_hits      <- sum(unique_songs$is_hit == 1)
hit_percent <- round(100 * n_hits / nrow(unique_songs), 1)
median_pop  <- median(unique_songs$popularity)

p <- ggplot(unique_songs, aes(x = popularity)) +
  geom_histogram(binwidth = 5, boundary = 0,
                 fill = PALETTE$blue, colour = "white") +
  geom_vline(xintercept = HIT_MIN, colour = PALETTE$red,
             linetype = "dashed", linewidth = 0.7) +
  annotate("label", x = HIT_MIN + 1, y = Inf, vjust = 1.3, hjust = 0,
           colour = PALETTE$red, fill = "white", linewidth = 0, size = 3.4,
           label = sprintf("Hit zone (%d+)\n%s songs = %.1f%%",
                           HIT_MIN, format(n_hits, big.mark = ","), hit_percent)) +
  # no hard limits here: they clipped the first and last histogram bin
  scale_x_continuous(breaks = seq(0, 100, 10)) +
  labs(
    title    = "Distribution of Song Popularity",
    subtitle = sprintf("%s distinct songs | median popularity %g | only %.1f%% reach the hit threshold",
                       format(nrow(unique_songs), big.mark = ","),
                       median_pop, hit_percent),
    x = "Popularity score (0-100)",
    y = "Number of songs",
    caption = "Bin width 5 | grain: one row per song"
  ) +
  theme_light(base_size = 12)

# Show the chart in RStudio. Guarded so that running the script with
# Rscript does not also leave an empty Rplots.pdf behind.
if (interactive()) print(p)
save_chart(p, "chart3_popularity_distribution.png")
