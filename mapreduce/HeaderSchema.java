import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import org.apache.hadoop.conf.Configuration;
import org.apache.hadoop.fs.FileStatus;
import org.apache.hadoop.fs.FileSystem;
import org.apache.hadoop.fs.Path;

/*
 * WORKS OUT WHICH COLUMN IS WHICH, BY READING THE CSV HEADER.
 *
 * WHY THIS EXISTS
 *   The first version of these jobs hard-coded three numbers:
 *       EXPECTED_COLS = 21, popularity = column 5, track_genre = column 20.
 *   That ties the whole project to one exact Kaggle file. Swap in a different
 *   Spotify export -- a bigger one, or the same data with the columns in a
 *   different order -- and the jobs do not crash. They silently read the wrong
 *   column, or reject every row as malformed. Either way you get a confident
 *   looking answer that is wrong.
 *
 * HOW IT WORKS
 *   The DRIVER (not the mapper) reads the first line of the input file once,
 *   finds the columns by NAME, and puts the resulting indices into the job
 *   Configuration. Every mapper then reads them back in setup(). This is the
 *   normal Hadoop way to share small job-wide values with every task.
 *
 *   It has to be the driver because a mapper only sees the header if its split
 *   happens to start at byte 0 -- the other mappers would have nothing to read.
 *
 * RESULT
 *   To use a different dataset you change nothing in the Java at all, as long
 *   as the file has a header naming a popularity column and a genre column.
 *
 * FALLBACK (why this class never stops the job)
 *   If anything about header detection goes wrong -- the header is missing, the
 *   file cannot be read, or the column names are not recognised -- we do NOT
 *   abort. We fall back to the known layout of the reference dataset
 *   (maharshipandya "Spotify Tracks Dataset": 21 columns, popularity at 5,
 *   track_genre at 20) so the job still runs.
 *
 *   That is a deliberate trade-off, and it is made safe by being loud about it:
 *     * a banner is printed by the driver,
 *     * the mapper raises a SCHEMA_FALLBACK_USED counter, which appears in the
 *       job output next to the record counts.
 *   So the job completes during a demo, and you can still see in the counters
 *   that the fallback was used and the numbers deserve a second look.
 */
public final class HeaderSchema {

    public static final String CONF_POPULARITY = "music.col.popularity";
    public static final String CONF_GENRE      = "music.col.genre";
    public static final String CONF_NCOLS      = "music.col.count";
    public static final String CONF_HEADER     = "music.header.line";

    /** Column names accepted for the popularity measure, in order of preference. */
    private static final String[] POPULARITY_NAMES = {"popularity", "track_popularity", "song_popularity"};
    /** Column names accepted for the genre. */
    private static final String[] GENRE_NAMES      = {"track_genre", "genre", "playlist_genre", "genres"};

    /** Set to "true" in the Configuration when the fallback layout was used. */
    public static final String CONF_FALLBACK = "music.col.fallback";

    /*
     * The known layout of the reference dataset, used only when detection fails.
     * Kaggle "Spotify Tracks Dataset" (maharshipandya), 114,000 rows:
     *   0 index | 1 track_id | 2 artists | 3 album_name | 4 track_name
     *   5 popularity | 6 duration_ms | ... | 20 track_genre
     */
    private static final int FALLBACK_NCOLS      = 21;
    private static final int FALLBACK_POPULARITY = 5;
    private static final int FALLBACK_GENRE      = 20;

    public final int popularity;
    public final int genre;
    public final int columnCount;
    public final String headerLine;
    public final boolean usedFallback;

    private HeaderSchema(int popularity, int genre, int columnCount,
                         String headerLine, boolean usedFallback) {
        this.popularity   = popularity;
        this.genre        = genre;
        this.columnCount  = columnCount;
        this.headerLine   = headerLine;
        this.usedFallback = usedFallback;
    }

    /** The reference dataset's layout, used when the header cannot be understood. */
    private static HeaderSchema fallback(String headerLine, String reason) {
        System.err.println();
        System.err.println("  ============================================================");
        System.err.println("   WARNING: could not work out the CSV layout from the header.");
        System.err.println("   Reason: " + reason);
        System.err.println();
        System.err.println("   Falling back to the reference dataset's known layout so the");
        System.err.println("   job can still run:");
        System.err.println("     " + FALLBACK_NCOLS + " columns"
                         + ", popularity = column " + FALLBACK_POPULARITY
                         + ", genre = column " + FALLBACK_GENRE);
        System.err.println();
        System.err.println("   If your file is NOT the 114,000-row Kaggle Spotify Tracks");
        System.err.println("   Dataset, the results below may be wrong. Check the");
        System.err.println("   SCHEMA_FALLBACK_USED counter in the job output.");
        System.err.println("  ============================================================");
        System.err.println();
        return new HeaderSchema(FALLBACK_POPULARITY, FALLBACK_GENRE, FALLBACK_NCOLS,
                                headerLine == null ? "" : headerLine, true);
    }

    /**
     * Works out the column layout from the CSV header.
     * NEVER throws: on any problem it returns the reference dataset's layout and
     * flags that the fallback was used. See the class comment.
     */
    public static HeaderSchema read(Path inputPath, Configuration conf) {
        String header = null;
        try {
            FileSystem fs = inputPath.getFileSystem(conf);
            Path file = firstDataFile(fs, inputPath);

            BufferedReader in = new BufferedReader(
                    new InputStreamReader(fs.open(file), StandardCharsets.UTF_8));
            try {
                header = in.readLine();
            } finally {
                in.close();
            }

            if (header == null || header.trim().isEmpty()) {
                return fallback(header, "the input file " + file + " has no header row.");
            }

            String[] names = CsvLineParser.parse(header);
            int pop   = findColumn(names, POPULARITY_NAMES);
            int genre = findColumn(names, GENRE_NAMES);

            if (pop < 0 || genre < 0) {
                StringBuilder why = new StringBuilder();
                if (pop   < 0) why.append("no popularity column (looked for: ").append(join(POPULARITY_NAMES)).append(") ");
                if (genre < 0) why.append("no genre column (looked for: ").append(join(GENRE_NAMES)).append(") ");
                why.append("- header says: ").append(header);
                return fallback(header, why.toString());
            }

            return new HeaderSchema(pop, genre, names.length, header, false);

        } catch (IOException e) {
            return fallback(header, "could not read the input (" + e.getMessage() + ")");
        } catch (RuntimeException e) {
            return fallback(header, "unexpected problem reading the header (" + e + ")");
        }
    }

    /** Copies the resolved indices into the job configuration for the mappers. */
    public void writeTo(Configuration conf) {
        conf.setInt(CONF_POPULARITY, popularity);
        conf.setInt(CONF_GENRE,      genre);
        conf.setInt(CONF_NCOLS,      columnCount);
        conf.set(CONF_HEADER,        headerLine);
        conf.setBoolean(CONF_FALLBACK, usedFallback);
    }

    public String describe() {
        return (usedFallback ? "CSV schema FALLBACK in use: " : "CSV schema detected: ")
             + columnCount + " columns"
             + ", popularity = column " + popularity
             + ", genre = column " + genre;
    }

    // ---------------------------------------------------------------- helpers

    private static Path firstDataFile(FileSystem fs, Path inputPath) throws IOException {
        FileStatus status = fs.getFileStatus(inputPath);
        if (status.isFile()) {
            return inputPath;
        }
        FileStatus[] children = fs.listStatus(inputPath);
        if (children != null) {
            for (FileStatus c : children) {
                String name = c.getPath().getName();
                if (c.isFile() && c.getLen() > 0 && !name.startsWith("_") && !name.startsWith(".")) {
                    return c.getPath();
                }
            }
        }
        throw new IOException("No readable data file found in " + inputPath);
    }

    private static int findColumn(String[] names, String[] wanted) {
        for (int w = 0; w < wanted.length; w++) {
            for (int i = 0; i < names.length; i++) {
                if (normalise(names[i]).equals(wanted[w])) {
                    return i;
                }
            }
        }
        return -1;
    }

    /** lower-cases, trims, strips quotes and turns spaces/dashes into underscores. */
    private static String normalise(String s) {
        if (s == null) return "";
        return s.trim().toLowerCase()
                .replace("\"", "")
                .replace(' ', '_')
                .replace('-', '_');
    }

    private static String join(String[] a) {
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < a.length; i++) {
            if (i > 0) b.append(", ");
            b.append(a[i]);
        }
        return b.toString();
    }
}
