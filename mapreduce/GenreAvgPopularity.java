import java.io.IOException;
import java.util.Locale;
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
 * JOB 2: WHICH GENRES ARE THE MOST POPULAR ON AVERAGE?
 *
 * Input  : dataset.csv  (Spotify Tracks Dataset, 114,000 data rows, 21 columns)
 * Output : genre <TAB> number_of_songs <TAB> average_popularity
 *
 * WHY THIS JOB HAS NO COMBINER  (the precise answer for the viva)
 *   Job 1's reducer can double as a combiner because it emits a SUM: a sum of
 *   partial sums equals the total, and its input and output types match.
 *   This job's reducer emits an AVERAGE, which breaks both requirements:
 *     * the average of several averages is not the overall average unless the
 *       groups happen to be the same size, so re-applying it is wrong;
 *     * its output type is Text (two tab-separated fields), which is not the
 *       IntWritable the next stage would expect, so Hadoop could not feed its
 *       output back in anyway.
 *   The honest general statement is therefore NOT "an average cannot be
 *   combined" -- it can, but only with a different design that carries a
 *   (sum, count) PAIR through the combiner and divides once at the very end.
 *   We deliberately keep the simple no-combiner version here so the contrast
 *   with Job 1 stays easy to explain.
 *
 * GRAIN NOTE
 *   One CSV line is one (song, genre) pair, so this average is "average
 *   popularity of the rows filed under this genre", which is what a per-genre
 *   question asks for. Hive Query 1 answers the same question on the cleaned,
 *   de-duplicated table, so the two numbers are close but need not be
 *   identical. The counters below report how many rows each side used.
 */
public class GenreAvgPopularity extends Configured implements Tool {

    private static final String COUNTER_GROUP = "MusicProject";

    // MAPPER CLASS : emits (genre, popularity) for every valid song row
    public static class PopularityMapper extends Mapper<LongWritable, Text, Text, IntWritable> {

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

        private final Text genre = new Text();
        private final IntWritable popularity = new IntWritable();

        @Override
        public void map(LongWritable key, Text value, Context context)
                throws IOException, InterruptedException {

            String line = value.toString();

            if (line.trim().isEmpty()) {
                context.getCounter(COUNTER_GROUP, "BLANK_LINES_SKIPPED").increment(1);
                return;
            }

            // The header is the line at byte offset 0; we confirm it looks like
            // one so a real data row is never discarded by mistake.
            if (key.get() == 0 && isHeader(line)) {
                context.getCounter(COUNTER_GROUP, "HEADER_LINES_SKIPPED").increment(1);
                return;
            }

            // RFC 4180 parsing; see CsvLineParser for why the old regex was wrong.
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

            int p;
            try {
                p = Integer.parseInt(CsvLineParser.field(fields, colPopularity));
            } catch (NumberFormatException e) {
                context.getCounter(COUNTER_GROUP, "UNPARSEABLE_POPULARITY").increment(1);
                return;
            }

            if (p < 0 || p > 100) {
                context.getCounter(COUNTER_GROUP, "POPULARITY_OUT_OF_RANGE").increment(1);
                return;
            }

            context.getCounter(COUNTER_GROUP, "RECORDS_ACCEPTED").increment(1);
            if (fallbackUsed) {
                // Loud marker in the job counters: the column positions were
                // assumed, not read from the header. See HeaderSchema.
                context.getCounter(COUNTER_GROUP, "SCHEMA_FALLBACK_USED").increment(1);
            }

            genre.set(genreText);
            popularity.set(p);
            context.write(genre, popularity);
        }

        /* Compares against the exact header the driver read. */
        private boolean isHeader(String line) {
            return !headerLine.isEmpty() && line.trim().equals(headerLine.trim());
        }
    }

    // REDUCER CLASS : receives ALL popularity values of one genre, averages them
    public static class AvgReducer extends Reducer<Text, IntWritable, Text, Text> {

        private final Text result = new Text();

        @Override
        public void reduce(Text key, Iterable<IntWritable> values, Context context)
                throws IOException, InterruptedException {
            long sum = 0;
            long count = 0;
            for (IntWritable val : values) {
                sum += val.get();
                count++;
            }

            // Hadoop never calls reduce() with an empty value list, but dividing
            // by a count we did not check would be a silent NaN if it ever did.
            if (count == 0) {
                context.getCounter(COUNTER_GROUP, "EMPTY_GENRE_GROUP").increment(1);
                return;
            }

            double average = (double) sum / (double) count;
            result.set(count + "\t" + String.format(Locale.US, "%.2f", average));
            context.write(key, result);
        }
    }

    /*
     * DRIVER. Launched through ToolRunner so the job accepts the generic Hadoop
     * options (-D, -conf, -files, -libjars) before its two path arguments.
     */
    @Override
    public int run(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println("Usage: hadoop jar music.jar GenreAvgPopularity [generic options] <input> <output>");
            System.err.println("  <input>   HDFS folder holding dataset.csv");
            System.err.println("  <output>  HDFS folder to create (it must NOT already exist)");
            return 2;
        }

        // Read the CSV header ONCE here, not in every mapper, and publish the
        // column positions to the whole job through the Configuration.
        HeaderSchema schema = HeaderSchema.read(new Path(args[0]), getConf());
        System.out.println(schema.describe());
        schema.writeTo(getConf());

        Job job = Job.getInstance(getConf(), "Genre Average Popularity");

        job.setJarByClass(GenreAvgPopularity.class);
        job.setMapperClass(PopularityMapper.class);
        job.setReducerClass(AvgReducer.class);
        job.setNumReduceTasks(1);                 // one reducer -> exactly one part-r-00000

        // NO combiner here on purpose: see the class comment above.

        // The mapper outputs (Text, IntWritable) but the reducer outputs
        // (Text, Text), so both pairs have to be declared.
        job.setMapOutputKeyClass(Text.class);
        job.setMapOutputValueClass(IntWritable.class);
        job.setOutputKeyClass(Text.class);
        job.setOutputValueClass(Text.class);

        FileInputFormat.addInputPath(job, new Path(args[0]));
        FileOutputFormat.setOutputPath(job, new Path(args[1]));

        return job.waitForCompletion(true) ? 0 : 1;
    }

    public static void main(String[] args) throws Exception {
        int exitCode = ToolRunner.run(new Configuration(), new GenreAvgPopularity(), args);
        System.exit(exitCode);
    }
}
