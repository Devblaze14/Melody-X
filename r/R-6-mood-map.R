# ==========================================================================
# CHART 6: THE MOOD OF HIT SONGS
# Goal: energy vs happiness (valence) for the hit songs, split into 4 moods
# Hive counterpart: 07_hit_rate_by_mood.hql
#
# Grain: songs_unique (one row per song), filtered to hits.
#
# NULL HANDLING: rows whose energy or valence is missing are removed before
# the quadrant shares are computed. The Hive query puts them in their own
# "Unknown" bucket; here they cannot be plotted at all, so dropping them and
# saying how many were dropped is the honest equivalent. Previously such rows
# were silently counted as "Sad and Calm" on both sides.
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

hits_all <- unique_songs %>% filter(is_hit == 1)
hits     <- hits_all %>% filter(!is.na(energy), !is.na(valence))

dropped <- nrow(hits_all) - nrow(hits)
if (dropped > 0) {
  message(sprintf("  note: %d hit song(s) dropped - energy or valence missing", dropped))
}
if (nrow(hits) == 0) {
  stop(sprintf("No hit songs (popularity >= %d) with usable energy and valence.",
               HIT_MIN), call. = FALSE)
}

share <- function(condition) round(100 * mean(condition), 1)
pct_happy_energetic <- share(hits$energy >= 0.5 & hits$valence >= 0.5)
pct_angry_intense   <- share(hits$energy >= 0.5 & hits$valence <  0.5)
pct_peaceful        <- share(hits$energy <  0.5 & hits$valence >= 0.5)
pct_sad_calm        <- share(hits$energy <  0.5 & hits$valence <  0.5)

quadrants <- data.frame(
  valence = c(0.75, 0.25, 0.75, 0.25),
  energy  = c(0.97, 0.97, 0.03, 0.03),
  label   = c(sprintf("Happy and Energetic\n%.1f%% of hits",   pct_happy_energetic),
              sprintf("Angry and Intense\n%.1f%% of hits",     pct_angry_intense),
              sprintf("Peaceful and Positive\n%.1f%% of hits", pct_peaceful),
              sprintf("Sad and Calm\n%.1f%% of hits",          pct_sad_calm)),
  vjust   = c(1, 1, 0, 0)
)

p <- ggplot(hits, aes(x = valence, y = energy)) +
  geom_point(alpha = 0.25, colour = PALETTE$purple, size = 1.1) +
  geom_vline(xintercept = 0.5, linetype = "dashed", colour = "grey30") +
  geom_hline(yintercept = 0.5, linetype = "dashed", colour = "grey30") +
  geom_label(data = quadrants,
             aes(x = valence, y = energy, label = label, vjust = vjust),
             inherit.aes = FALSE, fontface = "bold", size = 3.2,
             fill = "white", alpha = 0.85, linewidth = 0) +
  scale_x_continuous(limits = c(0, 1), breaks = seq(0, 1, 0.25)) +
  scale_y_continuous(limits = c(0, 1), breaks = seq(0, 1, 0.25)) +
  coord_fixed() +
  labs(
    title    = "Mood Map of Hit Songs",
    subtitle = sprintf("Each dot is one of the %s distinct hit songs (popularity %d+)",
                       format(nrow(hits), big.mark = ","), HIT_MIN),
    x = "Valence (0 = sad, 1 = happy)",
    y = "Energy (0 = calm, 1 = intense)",
    caption = "Percentages are shares of hit songs in each quadrant | grain: one row per song"
  ) +
  theme_bw(base_size = 12)

# Show the chart in RStudio. Guarded so that running the script with
# Rscript does not also leave an empty Rplots.pdf behind.
if (interactive()) print(p)
save_chart(p, "chart6_mood_map.png", width = 8.5, height = 7)

