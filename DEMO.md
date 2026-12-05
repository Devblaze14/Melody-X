# Demo Card — 5 commands

Everything runs from one folder, with short relative paths. Nothing to memorise
beyond these five lines.

```bash
cd /root/Music-Project
```

Do that once when you sit down. Then:

---

### 1 · The cluster is running

```bash
jps
```

Expect **NameNode, DataNode, SecondaryNameNode, ResourceManager, NodeManager**.

> "NameNode and DataNode are HDFS storage. ResourceManager and NodeManager are
> YARN, which schedules the jobs."

---

### 2 · Run a MapReduce job

```bash
hadoop jar mapreduce/music.jar GenreHitCount music/raw music/out/demo
```

> `music/raw` is an HDFS path, not a local one — HDFS reads it relative to my
> home directory, `/user/<me>/music/raw`.

**Point at four lines as they scroll past:**

| Line | Say |
|---|---|
| `CSV schema detected: 21 columns, popularity = column 5, genre = column 20` | "It reads the header to find the columns, so it isn't hardcoded to one file." |
| `number of splits:3` | "Three blocks, so three mappers running in parallel." |
| `Combine input records=5472` → `Combine output records=91` | "The combiner collapsing 5,472 records to 91 before the network transfer." |
| `RECORDS_ACCEPTED=114000`, `HIT_RECORDS=5472` | "My own counters — 114,000 rows read, 5,472 hits." |

---

### 3 · Show the answer

```bash
hdfs dfs -cat music/out/demo/part-r-00000 | sort -k2 -nr | head
```

Expect **pop 317, dance 245, electro 241** at the top.

---

### 4 · Hive

```bash
hive -f hive/02_hit_rate_by_family.hql
```

> "This is the JOIN — the 114 genres joined to a lookup table that groups them
> into 11 families. A LEFT JOIN with COALESCE, so a genre missing from the lookup
> shows as 'Other' instead of disappearing."

---

### 5 · R visualisation — **on Windows, not in the sandbox**

In RStudio, with the working directory set to the `Music-Project` folder, open
`r\R-4-hit-rate-by-family.R` and click **Source**.

Produces `chart4_hit_rate_by_family.png` — the same question as command 4, drawn.

> "The R script applies exactly the same cleaning rules as Hive, so the chart and
> the query agree."

---

---

# Before the demo (the morning of)

Two commands. Do these and nothing you type live can fail badly.

Follow README Steps 1-5 once (upload, build the jar, run both jobs, run Hive).
Then clear the folder the demo will write to:

```bash
hdfs dfs -rm -r -f music/out/demo
```

That second command matters: it clears the output folder command 2 writes to — **Hadoop refuses to overwrite an existing output
folder**, so if you skip this, command 2 fails.

If you want to run the demo twice, type that second command again in between.

---

# If something fails live

| What died | Do this |
|---|---|
| Command 2 (MapReduce) | `hdfs dfs -cat music/out/genre_hits/part-r-00000 \| sort -k2 -nr \| head` — the morning run's output is still there |
| Command 4 (Hive) | `cat hive_results.txt` — all 8 query results, saved this morning |
| Command 5 (R) | `ls charts/` — all 6 charts already exist |
| Everything Hadoop | Go straight to `charts/`. The R layer needs no Hadoop at all |

---

# Four numbers worth memorising

| Number | What it is |
|---|---|
| **114,000** | rows MapReduce accepts |
| **113,549** | rows in Hive's `songs_clean` (1 failed a cleaning rule, **450 were duplicates**) |
| **89,740** | distinct songs (23,809 rows were the same song under another genre) |
| **3,128** | of those are hits — 3.5% |

**"Why does MapReduce say 114,000 but Hive say 113,549?"**

> "MapReduce only reads popularity and genre, so it applies two of the seven
> cleaning rules and doesn't de-duplicate. Hive applies all seven.
> 114,000 − 1 − 450 = 113,549."

**"Why does Job 1 have a combiner and Job 2 not?"**

> "Job 1 sums, and a sum of partial sums is the total, so its reducer can double as
> a combiner. Job 2 averages, and an average of averages isn't the overall average.
> You *can* combine an average, but only by carrying a sum-and-count pair — we kept
> the simple version so the contrast is clear."

---

*Longer walkthroughs: `VIVA_GUIDE.md`. Full setup: `README.md`.*
