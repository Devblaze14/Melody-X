# Project Guide & Viva Preparation
### Music Trends & Hit Song Analytics — HDFS + MapReduce + Hive + R

Read this top to bottom once. It explains what the project does, why every design
choice was made, and what to say when you are challenged on it.

---

## Part 1 — The project in one minute

> We analyse the Spotify Tracks Dataset: 114,000 tracks across 114 genres, each with
> a popularity score from 0 to 100 and audio features such as danceability, energy,
> valence and tempo. We define a **hit** as popularity ≥ 70. We store the data in
> HDFS, run two Java MapReduce jobs for per-genre aggregates, use Hive to clean and
> de-duplicate the data and answer eight analytical questions including a join, and
> use R to produce six charts. The question we answer is: **what kinds of songs —
> which genres, moods, lengths and sounds — are associated with popularity?**

**If you are asked only one thing, know this:** the dataset has **one row per
(song, genre) pair**, not one row per song. Almost every design decision in the
project follows from that single fact.

---

## Part 2 — The four layers and why each is there

| Layer | What it does | Why it is justified |
|---|---|---|
| **HDFS** | Stores `dataset.csv` + the lookup table | Splits the file into blocks so the jobs below can read it in parallel |
| **MapReduce** | 2 hand-written Java jobs | Shows the raw programming model: explicit mapper, combiner, reducer, key/value types |
| **Hive** | Typing, cleaning, de-dup, 1 join, 8 queries | Shows the declarative layer: the same class of work in SQL, far less code |
| **R** | 6 ggplot2 charts | Turns the aggregates into findings a human can read |

**"Why both MapReduce and Hive? Isn't that redundant?"**
That contrast *is* a finding. Job 2 and Query 1 answer the same question — average
popularity per genre. Job 2 is ~170 lines of Java where we control parsing, the key
and value types, and whether a combiner is safe. Query 1 is 8 lines of SQL. Hive
compiles that SQL into the same kind of distributed job. The lesson is that Hive
trades fine-grained control for enormous productivity, and that you need to
understand MapReduce to reason about what Hive is doing underneath.

---

## Part 3 — Walkthrough of the data flow

### 3.1 Into HDFS

```
data/dataset.csv       -> /user/$USER/music/raw/dataset.csv
data/genre_family.csv  -> /user/$USER/music/lookup/genre_family.csv
```

Two separate folders on purpose: a Hive external table points at a **folder**, so
each table needs its own directory or it would try to read the other's file.

### 3.2 MapReduce Job 1 — `GenreHitCount`

**Question:** how many hit songs does each genre have?

```
map:     one CSV line -> (track_genre, 1)   but only if popularity >= 70
combine: (genre, [1,1,1...]) -> (genre, partial_sum)     <- same class as reducer
reduce:  (genre, [partial sums]) -> (genre, total)
output:  genre <TAB> hit_count
```

Key/value types: `Mapper<LongWritable, Text, Text, IntWritable>` — input key is the
byte offset of the line, input value is the line, output is (genre, 1).

### 3.3 MapReduce Job 2 — `GenreAvgPopularity`

**Question:** what is the average popularity of each genre?

```
map:     one CSV line -> (track_genre, popularity)
         NO combiner
reduce:  (genre, [all popularity values]) -> genre <TAB> count <TAB> average
```

The reducer's output type is `Text` (two tab-separated fields) while its input value
type is `IntWritable`, which is why both pairs are declared with
`setMapOutputKeyClass`/`setMapOutputValueClass` and `setOutputKeyClass`/`setOutputValueClass`.

### 3.4 Hive

```
spotify_raw    EXTERNAL TEXTFILE + OpenCSVSerde, every column STRING,
               skip.header.line.count = 1
     |
songs_typed    VIEW: CAST once to INT/DOUBLE. A failed CAST gives NULL,
               which is how bad values are detected
     |
songs_clean    ORC table: rules R1-R7 applied, is_hit and duration_min added,
               ONE row per (track_id, track_genre)
     |
songs_unique   ORC table: ONE row per track_id
```

Then queries `01`–`08`. Query 2 is the JOIN; Query 7 is the one with the interesting
NULL handling; Query 8 needs an extra de-duplication (explained below).

### 3.5 R

`r/00_common.R` loads `data/dataset.csv` and re-applies rules R1–R7 **exactly as
Hive does**, then each `R-n` script builds one chart. The R scripts read the CSV, not
Hive's tables, so the charts can be produced on a laptop with no Hadoop — useful if
the cluster is not up during your demo.

---

## Part 4 — The two grains (the single most important idea)

Because one row is one (song, genre) pair:

| Table | Grain | Used for | Why |
|---|---|---|---|
| `songs_clean` | one row per (song, genre) | Queries 1, 2; charts 1, 4 | A genre question *should* count a song in each genre it belongs to |
| `songs_unique` | one row per song | Queries 3–8; charts 2, 3, 5, 6 | Counting one song five times would corrupt artist counts, feature averages and the histogram |

**"Which is correct?"** Neither on its own — it depends on the question. Asking
"what share of rock songs are hits?" needs the song present in rock. Asking "what do
hits sound like?" must not weight a five-genre song five times. Using the wrong grain
is the classic error in this dataset, and the project names the grain in the comment
of every query.

---

## Part 5 — Combiners: the question you will be asked

**"Why does Job 1 have a combiner and Job 2 not?"**

A combiner is a mini-reducer Hadoop may run on the map side to cut network traffic.
Hadoop may call it **zero, once, or several times** — so it is only safe if three
things hold:

1. the operation is **associative and commutative** (grouping doesn't matter);
2. its **input and output types are identical**, because its output is fed onward;
3. it is **safe to re-apply** to its own output.

**Job 1 (sum):** all three hold. A sum of partial sums is the total.
`Text, IntWritable → Text, IntWritable`. So `SumReducer` is set as both combiner and
reducer.

**Job 2 (average):** both 1 and 2 fail. `avg(avg(a,b), avg(c))` ≠ `avg(a,b,c)` unless
the groups are equal in size, and the reducer emits `Text`, not `IntWritable`.

> **Be precise here — a sloppy answer loses marks.** It is *wrong* to say "an average
> cannot be combined". It can: carry a **(sum, count) pair** through the combiner and
> divide once in the final reducer. We deliberately kept the simple no-combiner
> version so the contrast with Job 1 is clear. Say exactly that and you have answered
> better than the question expected.

---

## Part 6 — Data quality: the rules and why each exists

| Rule | Check | Why |
|---|---|---|
| R1 | `track_name` present | A nameless row cannot be a song |
| R2 | `track_id` present | Without it we cannot de-duplicate |
| R3 | `track_genre` present | Would create an empty-named genre bucket |
| R4 | `popularity` numeric **and 0–100** | Spotify defines the scale; anything else is corrupt |
| R5 | `duration_ms` > 0 | A zero-length track is not a real recording |
| R6 | `is_hit = popularity >= 70` | The project's definition, in one place |
| R7 | one row per (track_id, track_genre) | The CSV repeats some rows verbatim; without this they were counted twice |

**Determinism.** `songs_clean` and `songs_unique` are built with
`ROW_NUMBER() OVER (PARTITION BY ... ORDER BY ...)` where the ORDER BY always ends in
a unique tie-breaker:

```sql
-- songs_clean
ORDER BY popularity DESC, track_name ASC, artists ASC
-- songs_unique
ORDER BY popularity DESC, track_genre ASC
```

**"Why do the tie-breakers matter?"** Without them, when the same song appears twice
with the *same* popularity, Hive is free to keep either row. The genre and audio
features stored for that song could then **change between two runs of the identical
script**, so your report would not be reproducible. With the tie-breakers the result
is the same every time. The R scripts use the same ordering.

### Why MapReduce and Hive counts differ (expect this question)

| | MapReduce | Hive / R |
|---|---|---|
| Rules applied | R3, R4 only | R1–R7 |
| Duplicate rows | **counted** | **removed** (R7) |

The MapReduce jobs only ever read `popularity` and `track_genre`, so they cannot and
need not check `track_name` or `duration_ms`. Hive does the full clean. So **Hive's
per-genre numbers are slightly lower than MapReduce's, and that is correct
behaviour.** Both sides report their numbers:

- MapReduce prints a `MusicProject` counter group: `RECORDS_ACCEPTED`,
  `MALFORMED_FIELD_COUNT`, `MISSING_GENRE`, `UNPARSEABLE_POPULARITY`,
  `POPULARITY_OUT_OF_RANGE`, `HEADER_LINES_SKIPPED`, `HIT_RECORDS`.
- `00_setup.hql` prints raw rows, rows failing a cleaning rule, rows in each table,
  distinct songs, unmapped genres and rows with a missing audio feature.

Put those two screenshots side by side and you can account for every row.

---

## Part 7 — Tricky implementation details worth knowing

### 7.1 CSV parsing

Artist and song names contain commas (`"Earth, Wind & Fire"`) and sometimes quotes
(`"Say ""Hello"" Again"` — RFC 4180 escapes a quote by doubling it). A plain
`split(",")` would break such rows.

`mapreduce/CsvLineParser.java` is a small character-by-character state machine. Be
honest about what it fixed:

- On a **well-formed** line, the previous regex actually produced the right *number*
  of fields, and since the jobs only read `popularity` (col 5) and `track_genre`
  (col 20) — neither ever quoted — **the old per-genre numbers were not wrong.**
- What the regex did do wrong: it never **unquoted**. `"Earth, Wind & Fire"` came back
  with its quotes attached. Any use of a quoted column (artists, album_name,
  track_name) would silently get corrupted values — and Hive and R do read those.
- It also broke on a **stray unbalanced quote**, producing too few fields so the row
  was dropped unnoticed. The parser treats a quote in the middle of an unquoted field
  as ordinary data, the same as Python's `csv` module and OpenCSV.

### 7.2 Header handling

The header is the line at **byte offset 0**, which is why the mapper checks
`key.get() == 0`. It additionally confirms the line *looks* like a header, so a real
data row is never discarded if the file has no header.

**"Doesn't that break with multiple splits?"** No — only the split starting at offset
0 sees offset 0. This was tested: the same input run as 1 split and as 5 splits gave
byte-identical output, with `HEADER_LINES_SKIPPED = 1` both times.

### 7.3 OpenCSVSerde settings

```sql
WITH SERDEPROPERTIES ("separatorChar"=",", "quoteChar"="\"", "escapeChar"="\"")
```

`escapeChar` is a **double quote**, not a backslash. The file is RFC 4180, which
escapes quotes by doubling them. Declaring the backslash as escape character made
OpenCSV swallow any genuine backslash in a song title.

OpenCSVSerde also reads **every column as STRING**, which is exactly why
`songs_typed` exists to cast them.

### 7.4 The NULL bug in the mood query

The original Query 7 was:

```sql
CASE WHEN energy >= 0.5 AND valence >= 0.5 THEN 'Happy and Energetic'
     WHEN energy >= 0.5 AND valence <  0.5 THEN 'Angry and Intense'
     WHEN energy <  0.5 AND valence >= 0.5 THEN 'Peaceful and Positive'
     ELSE 'Sad and Calm' END
```

In SQL, `NULL >= 0.5` is NULL, not false — so **every row with a missing energy or
valence fell through to the `ELSE` and was reported as "Sad and Calm"**, inflating
that bucket. A missing feature is not a mood. The fixed version adds an explicit
first branch for NULL and gives those rows their own labelled bucket. R-6 drops them
and prints how many it dropped. If the bucket shows zero songs, nothing was affected
— and being able to *state* that is the point.

### 7.5 Why Query 8 needs a second de-duplication

`track_id` identifies a **recording**, not a song. A single release and an album
release of the same song have different `track_id`s, so `songs_unique` keeps both.
For a "top 10 songs" list that means the same song could occupy several of the ten
places. Query 8 therefore groups by `(lower(track_name), lower(main_artist))` and
takes `MAX(popularity)`, and reports `versions_in_dataset`. This grouping is used
**only** in Query 8 — the per-song statistics elsewhere stay on the `track_id` grain,
which is the grain Spotify's audio features are measured on.

### 7.6 Division by zero

Every percentage is `100.0 * SUM(is_hit) / COUNT(*)` evaluated **inside a GROUP BY**,
where `COUNT(*)` is at least 1 by construction. So no guard is needed, and this was
verified rather than assumed.

### 7.7 Why ORC for the two derived tables

`songs_clean` and `songs_unique` are `STORED AS ORC`: columnar, compressed, with
per-stripe statistics. The eight queries each touch a few columns of the same table,
so column pruning makes them noticeably faster than re-reading a text file. The
external `spotify_raw` stays TEXTFILE because that is the format the source data
arrives in.

### 7.8 ToolRunner

Both drivers implement `Tool` and launch via `ToolRunner`. That is the standard
Hadoop idiom and it lets you change configuration from the command line without
recompiling:

```bash
hadoop jar music.jar GenreHitCount -D mapreduce.job.reduces=2 IN OUT
```

Without it, `-D ...` would be passed to `main()` as an ordinary argument and rejected.
Both jobs also validate their argument count and print a usage message (exit code 2).

---

## Part 8 — What each query and chart actually tells you

| # | Query | What the output means |
|---|---|---|
| 1 | Top genres by avg popularity | Which genres are listened to most on average; compare against Job 2 |
| 2 | Hit rate by family **(JOIN)** | Whether broad families differ in their chance of producing a hit |
| 3 | Top hit artists | Who has the most hits; reports hit-only average *and* whole-catalogue average separately |
| 4 | Hit vs non-hit features | Whether hits are measurably louder / more danceable / happier |
| 5 | Explicit vs clean | Whether explicit lyrics are associated with higher popularity |
| 6 | Hit rate by duration | Whether a length band is associated with more hits |
| 7 | Hit rate by mood | Which energy × valence quadrant produces hits most often |
| 8 | Top 10 songs | The most popular individual songs, re-releases collapsed |

| Chart | Reads | Shows |
|---|---|---|
| 1 | `songs_clean` grain | Top 10 genres, labelled bars |
| 2 | `songs_unique` grain | Hit vs non-hit on six 0–1 features, side by side |
| 3 | `songs_unique` grain | Popularity histogram, dashed line at 70, % in the hit zone |
| 4 | `songs_clean` + join | Hit rate per family with hits/total on each bar |
| 5 | `songs_unique` grain | Correlation heatmap, rows ordered by correlation with popularity |
| 6 | `songs_unique`, hits only | Energy vs valence scatter with the share of hits per quadrant |

**Interpreting Chart 5 honestly:** audio features correlate with popularity only
weakly. The right conclusion is *"no single audio feature predicts popularity; the
relationship is weak and this is association, not causation"* — not *"loudness causes
hits"*. Saying so shows judgement.

---

## Part 9 — Rapid-fire viva questions

**What is HDFS and why use it?**
A distributed file system that splits a file into large blocks across machines and
replicates them. It gives fault tolerance and lets many nodes read different parts of
one file at once.

**Why Hadoop for a dataset this size?**
Honest answer: at this size you would not need it, and you should say so rather than
pretend otherwise. But the project still demonstrates real distributed processing,
because what creates parallelism is the number of **blocks**, not the number of
gigabytes. We upload the file with a block size chosen from its actual size rather than the 128 MB default,
so the dataset is stored as **3 HDFS blocks and processed by 3 mappers running in
parallel** — `run.sh` measures the file and picks the block size to achieve that,
whichever dataset you chose. Show it:

```bash
hdfs fsck /user/$USER/music/raw/dataset.csv     # Total blocks (validated): 3
```
```
INFO mapreduce.JobSubmitter: number of splits:3
```

Nothing in the mappers or reducers assumes the data fits in memory, so the identical
code runs on 176 GB — Hadoop would simply hand it more blocks and more mappers.

**Follow-up you should expect: "so why not just use a bigger dataset?"**
You can, and on an 8 GB VM the million-track file is the better choice. The point to
make is that the two things are independent: dataset size decides how long the job
takes, block size decides how many mappers run. Picking a bigger file does not by
itself prove you understand distributed processing — being able to explain why your
file is in 3 blocks and therefore 3 mappers does.

**And: "how did you size the VM?"**
8 GB total. The guest OS and the five Hadoop daemons take roughly 2 GB, so YARN is
configured with 5 GB of container memory, 1 GB per container and an 820 MB heap
inside each. The heap is deliberately below the container size, because the JVM's
non-heap overhead would otherwise push the container past its limit and YARN would
kill it.

**What is a mapper / reducer?**
The mapper processes one record and emits (key, value) pairs. Hadoop shuffles and
sorts so all pairs with the same key reach one reducer. The reducer sees a key and
all its values, and emits the aggregate.

**What is the shuffle?**
The sort-and-transfer phase between map and reduce that groups values by key. It is
the expensive part, which is why a combiner (Job 1) helps.

**Why one reducer?**
`setNumReduceTasks(1)` guarantees exactly one `part-r-00000`, which keeps the README's
read-back commands simple. With 114 genres the reduce side is tiny. On a real cluster
you would raise it — and with `ToolRunner` you can, with `-D mapreduce.job.reduces=N`.

**External vs managed Hive table?**
`DROP TABLE` on an **external** table removes only the metadata, leaving the HDFS
files. On a **managed** table it deletes the data too. `spotify_raw` and
`genre_family` are external so re-running `00_setup.hql` can never destroy the
uploaded source data. `songs_clean` and `songs_unique` are managed — they are derived
and meant to be rebuilt.

**Where is the JOIN and what type?**
Query 2 (and chart R-4): a `LEFT JOIN` from `songs_clean` to `genre_family` on genre.
LEFT, not INNER, plus `COALESCE(..., 'Other')`, so a genre missing from the lookup is
reported rather than silently dropped. `00_setup.hql` prints how many genres land in
`Other`.

**What is a window function and where do you use one?**
A function computed over a partition of rows without collapsing them. We use
`ROW_NUMBER() OVER (PARTITION BY ... ORDER BY ...)` and keep `rn = 1` — the standard
way to pick one row per group — to build both de-duplicated tables.

**How would you change the hit threshold?**
Three places, which must stay in step: `HIT_LIMIT` in `GenreHitCount.java`, the
`>= 70` in `00_setup.hql`, and `HIT_MIN` in `r/00_common.R`. That duplication is a
known weakness; the honest answer is that it should be a single configuration value.

**What was wrong with the project before the audit?**
In order of seriousness: Query 7 mislabelled rows with missing features as "Sad and
Calm"; de-duplication was non-deterministic so results were not reproducible;
duplicate rows within one genre were double-counted; the R scripts applied no
cleaning at all, so R and Hive described different row sets; and R compared popularity
as **text** whenever one bad value made `read.csv` type the column as character, which
would have made `"8" >= "70"` true. Then a set of robustness fixes: proper CSV
parsing, `ToolRunner`, argument validation, counters, `cor(use=)`, `na.rm`, and
removing the destructive `sed -i` from the setup instructions.

**What happens if the CSV is not the one you expect?**
The driver reads the header and finds the popularity and genre columns by name, so
a differently ordered file still works. If the names are unrecognisable, the job
does not abort — it falls back to this dataset's known layout (21 columns,
popularity 5, genre 20) and raises a `SCHEMA_FALLBACK_USED` counter so the
assumption is visible in the output. The design choice is: never fail silently, and
never fail a demo either. The R side behaves the same way.

**What would you do next with more time?**
One configuration file for the hit threshold; partition `songs_clean` by genre;
express the hit definition as a Hive UDF so Java, Hive and R share it; and add a
statistical test (or a simple logistic regression) so the feature comparison in
Query 4 carries a significance measure instead of just means.

---

## Part 9b — Numbers you should see (so you can spot a bad run)

Measured on the included 114,000-row dataset. If your run differs a lot, something
went wrong — these are reproducible, not decoration.

| Figure | Value | Where |
|---|---|---|
| Rows in the CSV | 114,000 (+ header) | `wc -l data/dataset.csv` |
| MapReduce `RECORDS_ACCEPTED` | 114,000 | job counters |
| MapReduce `HIT_RECORDS` | 5,472 | Job 1 counters |
| Genres | 114, exactly 1,000 tracks each | Job 2 output |
| Rows failing cleaning rules R1–R5 | 1 | `00_setup.hql` checks |
| **Duplicate (track_id, genre) rows removed by R7** | **450** | `00_setup.hql` checks |
| Rows in `songs_clean` | 113,549 | `00_setup.hql` checks |
| Distinct songs / rows in `songs_unique` | 89,740 | `00_setup.hql` checks |
| Cross-genre copies collapsed | 23,809 | 113,549 − 89,740 |
| Hits among distinct songs | 3,128 (3.5%) | chart 3 |

**Two of these are worth pointing at.**

*450 duplicate rows.* The raw CSV really does repeat 450 rows inside a single genre.
Before the de-duplication rule those songs were counted twice in every per-genre
figure. This is not a hypothetical bug — it is 450 real rows in the file you used.

*23,809 cross-genre copies.* That is the gap between "rows" and "songs", and it is
why the project keeps two tables. Using `songs_clean` for an artist count or a
feature average would have inflated it by more than a quarter.

**Why MapReduce says 114,000 but Hive says 113,549.** MapReduce only reads
`popularity` and `track_genre`, so it applies only rules R3 and R4 and does not
de-duplicate. Hive applies all seven rules. 114,000 − 1 (failed a rule) − 450
(duplicates) = 113,549. Being able to say that sentence is the point of the counters.

## Part 10 — Demo checklist

*(For the commands to type on the day, see **DEMO.md**.)* (do this before you present)

1. [ ] Hadoop VM booted; project folder present in the VM's home directory
2. [ ] `data/dataset.csv` present — `wc -l` shows 114001
3. [ ] `start-dfs.sh && start-yarn.sh && jps` → 5 processes
4. [ ] Data uploaded; `hdfs dfs -ls /user/$USER/music/raw` shows the file
5. [ ] `music.jar` exported from Eclipse (all **three** classes — verify with `jar -tf music.jar`); both jobs run; counters screenshotted
6. [ ] `http://localhost:8088` shows both jobs **SUCCEEDED**
7. [ ] `hive --hivevar musicdir=/user/$USER/music -f 00_setup.hql` → quality checks screenshotted
8. [ ] All 8 queries run into `hive_results.txt`
9. [ ] All 6 charts regenerated as PNGs
10. [ ] You can point at MapReduce's `RECORDS_ACCEPTED` and Hive's `rows in songs_clean`
       and explain the difference in one sentence

**Safety net:** the R charts need no Hadoop. If the VM misbehaves during the demo,
you can still produce all six charts from `data/dataset.csv` alone — on the VM or on
the Windows host with RStudio.

**If you are asked why the JAR has three classes:** `CsvLineParser` is a shared
helper used by both jobs, so it must be exported alongside them. Leaving it out is
the most common cause of a job dying with `ClassNotFoundException` on the cluster
even though it compiled perfectly in Eclipse.
