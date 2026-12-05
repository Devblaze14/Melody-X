# ==========================================================================
# CHART 5: WHAT IS RELATED TO POPULARITY?
# Goal: correlation heatmap of popularity and the audio features
#       (+1 = move together, -1 = move opposite, 0 = no relation)
#
# Grain: songs_unique (one row per song).
#
# BUG THIS FIXES: cor(features) with no 'use' argument returns a matrix that
# is ENTIRELY NA as soon as a single cell anywhere in the input is NA, and the
# dataset does contain such rows. The old chart could therefore come out as a
# grid of blank tiles with no error raised. use = "pairwise.complete.obs"
# computes each pair from the rows where both values are present.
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

features <- unique_songs %>%
  transmute(
    Popularity   = popularity,
    Danceability = danceability,
    Energy       = energy,
    Loudness     = loudness,
    Speechiness  = speechiness,
    Acousticness = acousticness,
    Instrumental = instrumentalness,
    Liveness     = liveness,
    Happiness    = valence,
    Tempo        = tempo,
    `Duration m` = duration_min      # minutes, to match the Hive queries
  )

complete_rows <- sum(stats::complete.cases(features))
message(sprintf("  rows with every feature present: %d of %d",
                complete_rows, nrow(features)))
if (complete_rows < 3) {
  stop("Not enough complete rows to compute correlations.", call. = FALSE)
}

cor_matrix <- round(cor(features, use = "pairwise.complete.obs"), 2)

# Order the variables by how strongly they relate to popularity, so the
# chart answers the question instead of listing columns in input order.
ord <- names(sort(cor_matrix[, "Popularity"], decreasing = TRUE))
cor_matrix <- cor_matrix[ord, ord]

cor_long <- as.data.frame(as.table(cor_matrix), stringsAsFactors = FALSE)
names(cor_long) <- c("feature_x", "feature_y", "correlation")
cor_long$feature_x <- factor(cor_long$feature_x, levels = ord)
cor_long$feature_y <- factor(cor_long$feature_y, levels = rev(ord))

p <- ggplot(cor_long, aes(x = feature_x, y = feature_y, fill = correlation)) +
  geom_tile(colour = "white", linewidth = 0.5) +
  geom_text(aes(label = sprintf("%.2f", correlation),
                colour = abs(correlation) > 0.6), size = 2.9, show.legend = FALSE) +
  scale_colour_manual(values = c(`FALSE` = "grey15", `TRUE` = "white")) +
  scale_fill_gradient2(low = PALETTE$red, mid = "white", high = "#2CA02C",
                       midpoint = 0, limits = c(-1, 1)) +
  coord_fixed() +
  labs(
    title    = "Correlation Between Popularity and Audio Features",
    subtitle = "Rows and columns ordered by correlation with popularity; green = positive, red = negative",
    x = NULL, y = NULL, fill = "Pearson r",
    caption = sprintf("Pairwise complete observations | %s distinct songs",
                      format(nrow(features), big.mark = ","))
  ) +
  theme_minimal(base_size = 11) +
  theme(axis.text.x = element_text(angle = 45, hjust = 1),
        panel.grid  = element_blank())

# Show the chart in RStudio. Guarded so that running the script with
# Rscript does not also leave an empty Rplots.pdf behind.
if (interactive()) print(p)
save_chart(p, "chart5_correlation_heatmap.png", width = 9, height = 7.5)
