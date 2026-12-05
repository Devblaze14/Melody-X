# ==========================================================================
# CHART 2: WHAT MAKES A HIT SOUND DIFFERENT?
# Goal: compare the average audio features of hits and non-hits
# Hive counterpart: 04_hit_vs_nonhit_features.hql
#
# Grain: songs_unique (one row per song), so a song listed under several
# genres is not counted several times.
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
library(tidyr)

songs  <- load_songs_clean()
unique_songs <- to_songs_unique(songs)

feature_avg <- unique_songs %>%
  mutate(song_type = ifelse(is_hit == 1,
                            sprintf("Hit (%d+)", HIT_MIN),
                            "Non-hit")) %>%
  group_by(song_type) %>%
  summarise(
    Danceability = mean(danceability, na.rm = TRUE),
    Energy       = mean(energy,       na.rm = TRUE),
    Happiness    = mean(valence,      na.rm = TRUE),
    Acousticness = mean(acousticness, na.rm = TRUE),
    Speechiness  = mean(speechiness,  na.rm = TRUE),
    Liveness     = mean(liveness,     na.rm = TRUE),
    .groups = "drop"
  ) %>%
  pivot_longer(cols = -song_type, names_to = "feature", values_to = "average")

if (nrow(feature_avg) == 0) stop("Nothing to plot.", call. = FALSE)

hit_label <- sprintf("Hit (%d+)", HIT_MIN)
fills <- c(PALETTE$green, PALETTE$grey)
names(fills) <- c(hit_label, "Non-hit")

n_hit    <- sum(unique_songs$is_hit == 1)
n_nonhit <- sum(unique_songs$is_hit == 0)

p <- ggplot(feature_avg,
            aes(x = reorder(feature, -average), y = average, fill = song_type)) +
  geom_col(position = position_dodge(width = 0.8), width = 0.75) +
  geom_text(aes(label = sprintf("%.2f", average)),
            position = position_dodge(width = 0.8),
            vjust = -0.4, size = 3) +
  scale_fill_manual(values = fills) +
  scale_y_continuous(expand = expansion(mult = c(0, 0.12))) +
  labs(
    title    = "Audio Features: Hit Songs vs Non-Hit Songs",
    subtitle = sprintf("%s hits vs %s non-hits (one row per song); every feature is on a 0-1 scale",
                       format(n_hit, big.mark = ","), format(n_nonhit, big.mark = ",")),
    x = "Audio feature",
    y = "Mean value (0 to 1)",
    fill = "Song type",
    caption = "Means ignore missing values | grain: one row per song"
  ) +
  theme_minimal(base_size = 12)

# Show the chart in RStudio. Guarded so that running the script with
# Rscript does not also leave an empty Rplots.pdf behind.
if (interactive()) print(p)
save_chart(p, "chart2_hit_vs_nonhit.png")
