import java.io.IOException;
import org.apache.hadoop.conf.Configuration;
import org.apache.hadoop.conf.Configured;
import org.apache.hadoop.fs.Path;
import org.apache.hadoop.io.IntWritable;
import org.apache.hadoop.io.LongWritable;
import org.apache.hadoop.io.Text;
import org.apache.hadoop.mapreduce.Job;
import org.apache.hadoop.mapreduce.Mapper;
import org.apache.hadoop.mapreduce.Reducer;
import org.apache.hadoop.mapreduce.lib.input.FileInputFormat;
import org.apache.hadoop.mapreduce.lib.output.FileOutputFormat;
import org.apache.hadoop.util.Tool;
import org.apache.hadoop.util.ToolRunner;

/*
 * JOB 1: HOW MANY "HIT" SONGS DOES EACH GENRE HAVE?
 * A song is a HIT when its Spotify popularity score is 70 or more.
 *
 * Input  : dataset.csv  (Spotify Tracks Dataset, 114,000 data rows, 21 columns)
 * Output : genre <TAB> number_of_hit_songs
 *
 * Column numbers in dataset.csv (counting starts at 0):
 *   0 = (unnamed index), 1 = track_id, 2 = artists, 3 = album_name,
 *   4 = track_name, 5 = popularity, 6 = duration_ms, 7 = explicit,
 *   8 = danceability, 9 = energy, 10 = key, 11 = loudness, 12 = mode,
 *   13 = speechiness, 14 = acousticness, 15 = instrumentalness,
 *   16 = liveness, 17 = valence, 18 = tempo, 19 = time_signature,
 *   20 = track_genre
 *
 * GRAIN NOTE (important for the viva)
 *   One line of the CSV is one (song, genre) pair, so a song listed under
 *   three genres contributes to all three counts. That is intended for a
 *   "per genre" question. It also means this job counts the handful of rows
 *   that the CSV repeats verbatim inside one genre; Hive's songs_clean table
 *   removes those, so Hive's per-genre numbers can be very slightly lower.
 *   The counters below report exactly how many rows were used.
 */
public class GenreHitCount extends Configured implements Tool {

    private static final String COUNTER_GROUP = "MusicProject";

    // MAPPER CLASS : reads one line at a time, emits (genre, 1) for every hit song
    public static class HitMapper extends Mapper<LongWritable, Text, Text, IntWritable> {

        private static final int HIT_LIMIT      = 70;
        // Column positions are NOT hard-coded. The driver reads the CSV header
        // and puts the real indices here, so a different Spotify export works
        // with no code change. See HeaderSchema.java.
        private int expectedCols;
        private int colPopularity;
        private int colGenre;
        private String headerLine;
        private boolean fallbackUsed;

        @Override
        protected void setup(Context context) {
            Configuration c = context.getConfiguration();
            expectedCols  = c.getInt(HeaderSchema.CONF_NCOLS, 21);
            colPopularity = c.getInt(HeaderSchema.CONF_POPULARITY, 5);
            colGenre      = c.getInt(HeaderSchema.CONF_GENRE, 20);
            headerLine    = c.get(HeaderSchema.CONF_HEADER, "");
            fallbackUsed  = c.getBoolean(HeaderSchema.CONF_FALLBACK, false);
        }

        private static final IntWritable ONE = new IntWritable(1);
        private final Text genre = new Text();

        @Override
        public void map(LongWritable key, Text value, Context context)
                throws IOException, InterruptedException {

            String line = value.toString();

            // Blank lines (for example a trailing newline at the end of the file)
            if (line.trim().isEmpty()) {
                context.getCounter(COUNTER_GROUP, "BLANK_LINES_SKIPPED").increment(1);
                return;
            }

            // Header handling. The header is the line at byte offset 0 of each
            // input file. We also check that it really looks like the header, so
            // a genuine data row is never thrown away if the file has no header.
            if (key.get() == 0 && isHeader(line)) {
                context.getCounter(COUNTER_GROUP, "HEADER_LINES_SKIPPED").increment(1);
                return;
            }

            // Proper RFC 4180 parsing: handles "Earth, Wind & Fire" (comma inside
            // quotes) AND "Say ""Hello"" Again" (doubled quote inside quotes),
            // which the old regex-based split silently corrupted.
            String[] fields = CsvLineParser.parse(line);

            if (fields.length != expectedCols) {
                context.getCounter(COUNTER_GROUP, "MALFORMED_FIELD_COUNT").increment(1);
                return;
            }

            String genreText = CsvLineParser.field(fields, colGenre);
            if (genreText.isEmpty()) {
                context.getCounter(COUNTER_GROUP, "MISSING_GENRE").increment(1);
                return;
            }

            int popularity;
            try {
                popularity = Integer.parseInt(CsvLineParser.field(fields, colPopularity));
            } catch (NumberFormatException e) {
                context.getCounter(COUNTER_GROUP, "UNPARSEABLE_POPULARITY").increment(1);
                return;
            }

            // Spotify popularity is defined on 0..100. Anything else is corrupt.
            if (popularity < 0 || popularity > 100) {
                context.getCounter(COUNTER_GROUP, "POPULARITY_OUT_OF_RANGE").increment(1);
                return;
            }

            context.getCounter(COUNTER_GROUP, "RECORDS_ACCEPTED").increment(1);
            if (fallbackUsed) {
                // Loud marker in the job counters: the column positions were
                // assumed, not read from the header. See HeaderSchema.
                context.getCounter(COUNTER_GROUP, "SCHEMA_FALLBACK_USED").increment(1);
            }

            if (popularity >= HIT_LIMIT) {
                context.getCounter(COUNTER_GROUP, "HIT_RECORDS").increment(1);
                genre.set(genreText);
                context.write(genre, ONE);
            }
        }

        /*
         * True when the line is the CSV header rather than a data row.
         * We compare against the exact header the driver read, so this works
         * for any dataset instead of looking for Spotify-specific names.
         */
        private boolean isHeader(String line) {
            return !headerLine.isEmpty() && line.trim().equals(headerLine.trim());
        }
    }

    /*
     * REDUCER CLASS : adds up the 1s for each genre.
     *
     * This class is used BOTH as the combiner and as the reducer. That is
     * mathematically safe here for three reasons:
     *   1. addition is associative and commutative, so partial sums in any
     *      grouping give the same total;
     *   2. its input and output types are identical (Text, IntWritable), which
     *      a combiner requires;
     *   3. it is idempotent over re-application: summing a list of partial
     *      sums is the same as summing the original values.
     * Hadoop may run a combiner zero, one or many times, so all three must hold.
     */
    public static class SumReducer extends Reducer<Text, IntWritable, Text, IntWritable> {

        private final IntWritable result = new IntWritable();

        @Override
        public void reduce(Text key, Iterable<IntWritable> values, Context context)
                throws IOException, InterruptedException {
            long sum = 0;                       // long: no overflow while adding
            for (IntWritable val : values) {
                sum += val.get();
            }
            result.set((int) sum);
            context.write(key, result);
        }
    }

    /*
     * DRIVER.
     * Implementing Tool and launching through ToolRunner is the standard Hadoop
     * idiom. It makes the job accept the generic options (-D, -conf, -files,
     * -libjars) BEFORE the two path arguments, so settings can be changed from
     * the command line without touching the code, for example:
     *
     *   hadoop jar music.jar GenreHitCount -D mapreduce.job.reduces=2 IN OUT
     *   hadoop jar music.jar GenreHitCount -D fs.defaultFS=file:/// IN OUT
     *
     * Without ToolRunner those options would be handed to main() as plain
     * arguments and the job would reject them.
     */
    @Override
    public int run(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println("Usage: hadoop jar music.jar GenreHitCount [generic options] <input> <output>");
            System.err.println("  <input>   HDFS folder holding dataset.csv");
            System.err.println("  <output>  HDFS folder to create (it must NOT already exist)");
            return 2;
        }

        // Read the CSV header ONCE here, not in every mapper, and publish the
        // column positions to the whole job through the Configuration.
        HeaderSchema schema = HeaderSchema.read(new Path(args[0]), getConf());
        System.out.println(schema.describe());
        schema.writeTo(getConf());

        Job job = Job.getInstance(getConf(), "Genre Hit Count");

        job.setJarByClass(GenreHitCount.class);
        job.setMapperClass(HitMapper.class);
        job.setCombinerClass(SumReducer.class);   // safe: see the comment on SumReducer
        job.setReducerClass(SumReducer.class);
        job.setNumReduceTasks(1);                 // one reducer -> exactly one part-r-00000

        job.setOutputKeyClass(Text.class);
        job.setOutputValueClass(IntWritable.class);

        FileInputFormat.addInputPath(job, new Path(args[0]));
        FileOutputFormat.setOutputPath(job, new Path(args[1]));

        return job.waitForCompletion(true) ? 0 : 1;
    }

    public static void main(String[] args) throws Exception {
        int exitCode = ToolRunner.run(new Configuration(), new GenreHitCount(), args);
        System.exit(exitCode);
    }
}
