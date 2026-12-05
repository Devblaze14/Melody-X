import java.util.ArrayList;
import java.util.List;

/*
 * A small RFC 4180 CSV field splitter, shared by both MapReduce jobs.
 *
 * WHY THIS EXISTS
 * ---------------
 * The first version of these jobs split each line with a regular expression:
 *
 *     line.split(",(?=(?:[^\"]*\"[^\"]*\")*[^\"]*$)", -1)
 *
 * Being fair to that regex: on a *well-formed* RFC 4180 line it does produce
 * the right NUMBER of fields. (After a comma that sits inside a quoted field,
 * the rest of the line always holds an odd number of quotes -- one closing
 * quote plus an even number from the remaining quoted fields -- so the
 * look-ahead fails and the comma is correctly not treated as a separator.)
 * Because these two jobs only read column 5 (popularity) and column 20
 * (track_genre), and neither is ever quoted, the old code was not in fact
 * producing wrong per-genre numbers.
 *
 * It was still the wrong tool, for two concrete reasons:
 *
 *   1. It does not unquote. "Earth, Wind & Fire" comes back WITH its quotes
 *      still attached, and "Say ""Hello"" Again" keeps its doubled quotes.
 *      Any future use of a quoted column -- artists, album_name, track_name --
 *      would silently get corrupted values. Hive and R do read those columns.
 *
 *   2. It breaks on a stray unbalanced quote (a track name holding a single
 *      " that the exporter failed to double). The look-ahead then matches in
 *      the wrong places, the row comes out with too few fields and is dropped
 *      without anyone noticing.
 *
 * This parser unquotes correctly and, like Python's csv module and OpenCSV,
 * treats a quote that appears in the MIDDLE of an unquoted field as ordinary
 * data rather than as the start of a quoted region. That makes the stray-quote
 * row parse the way a human would read it instead of being thrown away.
 *
 * WHAT IT HANDLES
 *   a,b,c                  -> [a] [b] [c]
 *   a,"b,c",d              -> [a] [b,c] [d]
 *   a,"say ""hi""",b       -> [a] [say "hi"] [b]
 *   a,it's 6" tall,b       -> [a] [it's 6" tall] [b]     (stray quote kept)
 *   a,,c                   -> [a] [] [c]                 (empty field kept)
 *   a,b,                   -> [a] [b] []                 (trailing field kept)
 *
 * WHAT IT DOES NOT HANDLE
 *   A quoted field containing a real newline. Hadoop's TextInputFormat splits
 *   such a record across two lines before any parser sees it, so no line-based
 *   parser can recover it. The Spotify dataset has no such rows; a short row
 *   that resulted from one would be counted as MALFORMED_FIELD_COUNT.
 */
public final class CsvLineParser {

    private CsvLineParser() {
        // utility class, never instantiated
    }

    /** Splits one CSV line into its unquoted fields. Never returns null. */
    public static String[] parse(String line) {
        if (line == null) {
            return new String[0];
        }

        List<String> fields = new ArrayList<String>(24);
        StringBuilder field = new StringBuilder();
        boolean inQuotes    = false;   // we are inside a "..." region
        boolean fieldBegun  = false;   // this field already has content

        for (int i = 0; i < line.length(); i++) {
            char c = line.charAt(i);

            if (inQuotes) {
                if (c == '"') {
                    if (i + 1 < line.length() && line.charAt(i + 1) == '"') {
                        field.append('"');   // doubled quote -> one literal quote
                        i++;                 // consume the second quote
                    } else {
                        inQuotes = false;    // closing quote
                    }
                } else {
                    field.append(c);
                }
            } else if (c == ',') {
                fields.add(field.toString());
                field.setLength(0);
                fieldBegun = false;
            } else if (c == '"' && !fieldBegun) {
                inQuotes   = true;           // opening quote of a quoted field
                fieldBegun = true;
            } else {
                field.append(c);             // includes a stray mid-field quote
                fieldBegun = true;
            }
        }
        fields.add(field.toString());        // the field after the last comma

        return fields.toArray(new String[0]);
    }

    /**
     * Reads one field and trims it. Returns "" when the index does not exist,
     * so callers never have to guard against ArrayIndexOutOfBoundsException.
     */
    public static String field(String[] fields, int index) {
        if (fields == null || index < 0 || index >= fields.length) {
            return "";
        }
        String value = fields[index];
        return value == null ? "" : value.trim();
    }
}
