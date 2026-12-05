# Music Trends & Hit Song Analytics

**Big Data course project — Hadoop HDFS + MapReduce (Java) + Apache Hive + R**

> **Environment:** Hortonworks Sandbox **HDP 2.6.5** in VirtualBox on Windows, 8192 MB / 4 CPUs.
> **New to Hadoop?** Read [QUICKSTART.md](QUICKSTART.md) — the short version.
> **Presenting live?** Use [DEMO.md](DEMO.md) — the commands to type, in order.

Analysis of a Spotify tracks dataset to find which
genres, moods, song lengths and audio characteristics are associated with popular
songs. A song is defined as a **HIT** when its Spotify popularity score is **70 or
more**.

---

## 1. Objectives

1. Store a multi-column CSV dataset in HDFS and process it with distributed jobs.
2. Use **Java MapReduce** for two aggregations, one of which (a sum) can safely use
   a combiner and one of which (an average) deliberately cannot.
3. Use **Hive** to clean and de-duplicate the data, join it to a lookup table, and
   answer eight analytical questions in SQL.
4. Use **R (ggplot2)** to visualise the findings, applying the same cleaning rules
   as Hive so the two sides agree.

## 2. Technology stack

| Layer | Tool | Role in this project |
|---|---|---|
| Storage | Hadoop HDFS 2.7.3 | Holds `dataset.csv` and the genre lookup table |
| Processing 1 | Hadoop MapReduce 2.7.3 (Java 8) | 2 jobs: hit songs per genre, average popularity per genre |
| Processing 2 | Apache Hive 1.2.1 (HQL) | Typing, cleaning, de-duplication, 1 join, 8 analytical queries |
| Visualisation | R + ggplot2, dplyr, tidyr | 6 charts |

No Spark, Kafka, streaming or machine learning is used; the project stays inside
the Hadoop ecosystem the course covers.

## 3. Dataset

The project reads the **CSV header** to find the columns it needs, so more than one
Kaggle dataset will work without any code change.

**This project uses the [Spotify Tracks Dataset](https://www.kaggle.com/datasets/maharshipandya/-spotify-tracks-dataset)
by Maharshi Pandya** — 114,000 rows, 114 genres, 21 columns, ~19 MB, licensed CC0.
A copy is already in `data/dataset.csv`, so the project runs as soon as you unzip it.

| | |
|---|---|
| Rows | 114,000 (+ 1 header) |
| Genres | 114, exactly 1,000 tracks each |
| Columns | 21 |
| Size | ~19 MB |
| Licence | CC0 (public domain) |

If you ever need to replace it, download it again from the link above and save it as
`data/dataset.csv`.

**Optional, if you want a larger run:** the
[Spotify_1Million_Tracks](https://www.kaggle.com/datasets/amitanshjoshi/spotify-1million-tracks)
dataset (~1,000,000 rows, ~176 MB) also works on an 8 GB VM. Check its header first
(`head -1 dataset.csv`) — it must name a popularity column and a genre column. Hive
queries on it take a few minutes each. The 114,000-row file is the tested one.

### The project will not fall over on a column-name problem

Column positions are read from the CSV header at run time, so the jobs are not tied
to one exact file. Accepted names:

| Needed | Accepted names |
|---|---|
| Popularity | `popularity`, `track_popularity`, `song_popularity` |
| Genre | `track_genre`, `genre`, `playlist_genre`, `genres` |

**And if detection fails anyway, the job does not stop.** It falls back to this
dataset's known layout — 21 columns, popularity at column 5, `track_genre` at
column 20 — and carries on. You will see:

```
CSV schema FALLBACK in use: 21 columns, popularity = column 5, genre = column 20
```

plus a `SCHEMA_FALLBACK_USED` counter in the job output. So a demo never dies on a
header problem, but you can always tell from the counters whether the layout was
read or assumed. The R scripts do the same thing: they rename known alternative
column names, fill a missing optional column with NA, and only stop if there is no
popularity or genre column at all.

### Parallelism does not come from file size

What creates parallel mappers is the number of **blocks**, not gigabytes. `run.sh`
measures your dataset and picks a block size that splits it into about **3 blocks**,
so the jobs run 3 mappers in parallel whichever dataset you use:

| Dataset | Block size chosen | Blocks → mappers |
|---|---|---|
| 19 MB (this one) | 7 MB | 3 |
| 176 MB | 59 MB | 3 |

Show it in the viva:

```bash
hdfs fsck /user/$USER/music/raw/dataset.csv        # Total blocks (validated): 3
```
```
INFO mapreduce.JobSubmitter: number of splits:3
```

A note on other Kaggle results: several mid-sized "Spotify" datasets (50,000–85,000
tracks) are **synthetic**, generated rather than collected. Avoid those for an
academic submission.

Whichever you pick: rename it to exactly `dataset.csv` and put it in `data/`.

### Which columns are required

Only two, found by name in the header (case and spacing are ignored):

| Needed | Accepted names |
|---|---|
| Popularity | `popularity`, `track_popularity`, `song_popularity` |
| Genre | `track_genre`, `genre`, `playlist_genre`, `genres` |

If neither is found, the job stops before doing any work and prints what it looked
for alongside your actual header. To support another name, add it to
`POPULARITY_NAMES` or `GENRE_NAMES` in `mapreduce/HeaderSchema.java`.

The R scripts address columns **by name** too, so they adapt the same way. The one
place a column layout is written down explicitly is the Hive table definition in
`hive/00_setup.hql` — if you change dataset, that `CREATE EXTERNAL TABLE` block is
the only thing you must edit by hand.

`data/genre_family.csv` is a small lookup table written for this project, mapping
each genre to one of 11 broader families. It gives Hive a genuine JOIN. Genres not
in it are reported as `Other` rather than dropped, so a different dataset still
works — it just puts more genres in `Other`.

### Reference layout (maharshipandya, 114k)

Columns (0-indexed, as the Java jobs reference them):

```
0  (unnamed row index)   7  explicit          14 acousticness
1  track_id              8  danceability      15 instrumentalness
2  artists               9  energy            16 liveness
3  album_name           10  key               17 valence
4  track_name           11  loudness          18 tempo
5  popularity           12  mode              19 time_signature
6  duration_ms          13  speechiness       20 track_genre
```

Two properties of this dataset drive most of the design:

- **One row is one (song, genre) pair.** A song filed under several genres appears
  several times, so `track_id` is **not** unique.
- A small number of rows are repeated verbatim, have a non-numeric `popularity`,
  an empty `track_name` or a zero `duration_ms`.

`data/genre_family.csv` is a small lookup table written for this project. It maps
each of the 114 genres to one of 11 broader families and exists to give Hive a
genuine JOIN.

## 4. Architecture and data flow

```
            data/dataset.csv            data/genre_family.csv
                   |                             |
                   |  hdfs dfs -put              |  hdfs dfs -put
                   v                             v
        /music/raw/dataset.csv        /music/lookup/genre_family.csv
                   |                             |
      +------------+-------------+               |
      |                          |               |
      v                          v               |
  MapReduce Job 1           MapReduce Job 2      |
  GenreHitCount             GenreAvgPopularity   |
  (map -> combine -> sum)   (map -> avg, no      |
      |                      combiner)           |
      v                          v               |
  /music/out/genre_hits    /music/out/genre_avg  |
                                                 |
                   Hive external table spotify_raw <-+
                                 |
                       songs_typed  (view: CAST once)
                                 |
                       songs_clean  (ORC: cleaned, 1 row per song+genre)
                                 |
                       songs_unique (ORC: 1 row per song)
                                 |
                   8 analytical queries (01..08)
                                 |
                                 v
             R scripts read data/dataset.csv directly and
             re-apply the SAME cleaning rules -> 6 PNG charts
```

Note the R scripts read the CSV directly rather than Hive's tables. That keeps the
visualisation layer runnable on a laptop with no Hadoop, which is why `r/00_common.R`
re-implements the Hive cleaning rules exactly.

## 5. Directory structure

```
Music-Project/
  QUICKSTART.md                   one-page guide - start here
  DEMO.md                         commands to type during the showcase
  README.md                       this file
  VIVA_GUIDE.md                   full end-to-end explanation + viva Q&A
  run.sh                          runs the whole project with one command
  data/
    genre_family.csv              genre -> family lookup (116 rows)
    dataset.csv                   the 114,000-row dataset, included
  mapreduce/
    CsvLineParser.java            RFC 4180 CSV parser shared by both jobs
    HeaderSchema.java             finds the needed columns from the CSV header
    GenreHitCount.java            Job 1: hit songs per genre (uses a combiner)
    GenreAvgPopularity.java       Job 2: average popularity per genre (no combiner)
  hive/
    00_setup.hql                  database, 4 tables, cleaning, data-quality checks
    01_top_genres.hql             ... 08_top_songs.hql   the 8 analytical queries
  charts/
    chart1..6_*.png               the six charts, already generated from data/dataset.csv
  r/
    00_common.R                   shared loading + cleaning (sourced by all charts)
    R-1-top-genres.R              ... R-6-mood-map.R      the 6 charts
```

---

## 6. Setup — Hortonworks Sandbox HDP 2.6.5 on Windows

This project was written for the **Hortonworks Data Platform (HDP) 2.6.5 Sandbox**
running in VirtualBox on a Windows host.

| | |
|---|---|
| VM base memory | **8192 MB** |
| Processors | **4** |
| Hadoop | 2.7.3 (ships with HDP 2.6.5) |
| Hive | 1.2.1 (ships with HDP 2.6.5) |
| Java | 8 (ships with HDP 2.6.5) |

**Where each part runs:**

| Part | Runs | Why |
|---|---|---|
| HDFS, MapReduce, Hive | **Inside the sandbox** | That is the cluster |
| Eclipse (optional) | **On Windows** | The sandbox has no desktop |
| R charts | **On Windows, in RStudio** | R is not installed in the sandbox, and installing it there is slow and painful. The R scripts read the CSV directly, so they need no Hadoop |

> **Do not edit `yarn-site.xml` or `mapred-site.xml` by hand on HDP.** Ambari owns
> those files and overwrites them when a service restarts. The sandbox is already
> tuned for 8192 MB. If you ever need to change a setting, do it in
> **Ambari → the service → Configs**, then restart that service from Ambari.

---

### 6.1 Start the sandbox

1. In VirtualBox select the HDP appliance → **Settings → System** and confirm
   **Base Memory 8192 MB** and **Processors 4**.
2. **Start** the VM. It takes **5–10 minutes** to boot. Wait until the console shows
   a screen pointing you at `http://localhost:8888`. Services keep starting for a
   few minutes after that.
3. Open `http://localhost:8080` in your Windows browser — that is **Ambari**. Log in
   with **`admin` / `admin`**.

   If that fails, open the web shell (6.2) and run:
   ```
   ambari-admin-password-reset
   ```

4. In Ambari, confirm **HDFS, YARN, MapReduce2 and Hive** all show a green tick. If
   one is stopped, use **Service Actions → Start** and wait for green.

### 6.2 Get a terminal inside the sandbox

Easiest is the browser shell — no setup, works straight away:

> **<http://localhost:4200>**

Log in as **`root`**, password **`hadoop`**. **The first login forces a password
change** — pick something you will remember, you need it for `scp`.

Or, from Windows PowerShell:

```
ssh root@localhost -p 2222
```

Everything in Section 7 is typed in this terminal unless it says otherwise.

### 6.3 Install R on Windows (for the charts)

1. **R**: <https://cran.r-project.org/bin/windows/base/>
2. **RStudio Desktop**: <https://posit.co/download/rstudio-desktop/>
3. Open RStudio and run once in the Console:
   ```
   install.packages(c("dplyr","ggplot2","tidyr"))
   ```

---

## 7. Running the project, step by step

### Step 1 — Copy the project into the sandbox

Unzip `Music-Project.zip` on Windows. Then in **PowerShell**, from the folder that
*contains* the `Music-Project` folder:

```
scp -P 2222 -r Music-Project root@localhost:/root/
```

Enter the password you set in 6.2. This copies the code **and** the dataset
(`data/dataset.csv`, 19 MB) together.

Back in the sandbox terminal:

```
cd /root/Music-Project
ls
wc -l data/dataset.csv
```

You should see the folders, and **114001**.

> **`scp` not recognised?** Use **Ambari → grid icon (top right) → Files View →
> /user/root → Upload** instead. You would have to upload file by file, so getting
> `scp` working is worth the effort.

### Step 2 — Create the HDFS folders and upload the data

```
hdfs dfs -mkdir -p /user/root/music/raw
hdfs dfs -mkdir -p /user/root/music/lookup
```

Upload with an 8 MB block size, so the file is stored as 3 blocks and the jobs run
3 mappers in parallel:

```
hdfs dfs -D dfs.blocksize=8388608 -put -f data/dataset.csv /user/root/music/raw/
hdfs dfs -put -f data/genre_family.csv /user/root/music/lookup/
```

Check it:

```
hdfs dfs -ls -h /user/root/music/raw
hdfs fsck /user/root/music/raw/dataset.csv
```

Look for **`Total blocks (validated): 3`**. *(Screenshot this.)*

> **`Permission denied`?** You are `root`, but HDFS's superuser is `hdfs`. Once:
> ```
> sudo -u hdfs hdfs dfs -mkdir -p /user/root
> sudo -u hdfs hdfs dfs -chown root:root /user/root
> ```

### Step 3 — Build `music.jar`

#### Option A — compile inside the sandbox (recommended, one command)

```
cd /root/Music-Project/mapreduce
mkdir -p classes
javac -classpath "$(hadoop classpath)" -d classes CsvLineParser.java HeaderSchema.java GenreHitCount.java GenreAvgPopularity.java
jar -cf music.jar -C classes .
jar -tf music.jar | grep -c class
cd /root/Music-Project
```

The last command must print **8** — four source files plus the inner mapper and
reducer classes. Done; skip to Step 4.

#### Option B — export the JAR from Eclipse on Windows

Use this if your course requires showing Eclipse.

**B1 — Get the Hadoop JARs onto Windows.** Eclipse needs them to compile. Download
`hadoop-2.7.3.tar.gz` from
<https://archive.apache.org/dist/hadoop/common/hadoop-2.7.3/> and extract it to, say,
`C:\hadoop-2.7.3`. It must be **2.7.3**, to match the sandbox.

**B2 — Create the project.** Eclipse → **File → New → Java Project** → name
`MusicProject` → **Finish**. If asked about `module-info.java`, choose **Don't Create**.

**B3 — Put the four Java files in.** There are exactly four, and all four are needed:

| Paste the contents of | Into a class named |
|---|---|
| `mapreduce\CsvLineParser.java` | `CsvLineParser` |
| `mapreduce\HeaderSchema.java` | `HeaderSchema` |
| `mapreduce\GenreHitCount.java` | `GenreHitCount` |
| `mapreduce\GenreAvgPopularity.java` | `GenreAvgPopularity` |

**Fastest way (do this):** right-click the project's **`src`** folder → **Import →
General → File System → Next** → **Browse** to the `mapreduce` folder → tick the
four `.java` files → **Finish**.

**By hand, if you prefer:** right-click **`src`** → **New → Class** → type the name
from the right column (no `.java`) → **leave the Package box EMPTY** → **Finish**.
Open the matching file from the ZIP in Notepad, Ctrl+A, Ctrl+C, then in Eclipse
Ctrl+A, Ctrl+V over everything it generated. Ctrl+S. Repeat for all four.

> **The Package box must stay empty.** These files have no `package` line, and the
> run commands use plain class names. If Eclipse puts them in a package you would
> have to run `hadoop jar music.jar com.example.GenreHitCount` instead.

**B4 — Add the Hadoop JARs.** Right-click the project → **Build Path → Configure
Build Path → Libraries** tab → select **Classpath** → **Add External JARs**, and add
every `.jar` from these four folders:

```
C:\hadoop-2.7.3\share\hadoop\common
C:\hadoop-2.7.3\share\hadoop\common\lib
C:\hadoop-2.7.3\share\hadoop\mapreduce
C:\hadoop-2.7.3\share\hadoop\hdfs
```

**Apply and Close.** The red error markers disappear.

**B5 — Compile for Java 8.** Right-click the project → **Properties → Java Compiler**
→ tick **Enable project specific settings** → **Compiler compliance level = 1.8**.

> The sandbox runs Java 8. Compile for anything newer and the job dies at runtime
> with `UnsupportedClassVersionError`, even though Eclipse showed no errors.

**B6 — Export.** Right-click the project → **Export → Java → JAR file → Next**.
- Tick the **`src`** folder (all four classes).
- **JAR file:** `C:\Users\YourName\Desktop\music.jar`
- **Finish.**

> Choose **JAR file**, *not* **Runnable JAR file**. A runnable JAR needs one single
> main class; this project has two entry points you pick on the command line.

**B7 — Copy it in.** In PowerShell:

```
scp -P 2222 C:\Users\YourName\Desktop\music.jar root@localhost:/root/Music-Project/mapreduce/
```

Verify, in the sandbox terminal:

```
jar -tf /root/Music-Project/mapreduce/music.jar | grep -c class
```

Must print **8**. Less than that means a file was missed in B3, and the job will die
with `ClassNotFoundException: CsvLineParser` or `HeaderSchema`.

### Step 4 — Run the two MapReduce jobs

```
cd /root/Music-Project
hadoop jar mapreduce/music.jar GenreHitCount      music/raw music/out/genre_hits
hadoop jar mapreduce/music.jar GenreAvgPopularity music/raw music/out/genre_avg
```

`music/raw` is an HDFS path — HDFS reads it relative to `/user/root`.

Four lines worth screenshotting as they scroll past:

```
CSV schema detected: 21 columns, popularity = column 5, genre = column 20
INFO mapreduce.JobSubmitter: number of splits:3
Combine input records=5472   ->   Combine output records=91
RECORDS_ACCEPTED=114000      HIT_RECORDS=5472
```

Read the answers:

```
hdfs dfs -cat music/out/genre_hits/part-r-00000 | sort -k2 -nr | head -10
hdfs dfs -cat music/out/genre_avg/part-r-00000  | sort -k3 -nr | head -10
```

Screenshot both jobs as **SUCCEEDED** in the YARN UI at `http://localhost:8088`.

> **Re-running a job?** Hadoop refuses to overwrite an output folder. Delete first:
> `hdfs dfs -rm -r -f music/out/genre_hits`

### Step 5 — Run Hive

Run Hive from the **project root**, never from inside `hive/`. Hive keeps its
metastore in whatever folder you launch it from, and starting it somewhere else
later is exactly what produces `Table not found`.

```
cd /root/Music-Project
hive --hivevar musicdir=/user/root/music -f hive/00_setup.hql
```

Takes 2–4 minutes and finishes by printing the data-quality checks.
*(Screenshot them.)* Then the eight queries:

```
for f in hive/0[1-8]_*.hql; do echo "=== $f"; hive -f "$f"; done | tee hive_results.txt
```

Expect 1–3 minutes each — Hive 1.2.1 launches a MapReduce job per query.
`hive_results.txt` collects all eight result tables for your report.

### Step 6 — Make the charts in R (on Windows)

The R scripts need no Hadoop, so run them on Windows where RStudio is.

1. Open RStudio.
2. **Session → Set Working Directory → Choose Directory** → pick the
   `Music-Project` folder you unzipped on Windows.
3. Open `r\R-1-top-genres.R` and click **Source**. Repeat for `R-2` through `R-6`.

Six PNGs appear in that folder. Each script prints its cleaning summary first, so
you can confirm it read 114,000 rows.

> `charts/` in the ZIP already holds all six, generated from this dataset — a
> safety net if RStudio misbehaves on the day.

## 8. Expected outputs

| Produced by | Output |
|---|---|
| Step 4 | `dataset.csv` and `genre_family.csv` visible in HDFS |
| Step 5 | `part-r-00000` in `out/genre_hits` (genre, hit count) and `out/genre_avg` (genre, song count, average) |
| Step 6 | `music` database with `spotify_raw`, `genre_family`, `songs_clean`, `songs_unique`; `hive_results.txt` holding all 8 result tables |
| Step 7 | `chart1_...png` to `chart6_...png` |

The six PNGs in `charts/` were generated from the included `data/dataset.csv` and
are reproducible with `./run.sh r`. The **cluster** screenshots (`jps`, the job
counters, the YARN web UI at `http://localhost:8088`) can only come from your own
VM — take those yourself on the day.

**No result figures are quoted in this README.** They depend on the dataset version
you download, and inventing them would be worse than leaving them out. Fill them in
from your own run.

## 9. Data-quality rules (identical in Hive and R)

Rules R1–R7, applied by `hive/00_setup.hql` and by `r/00_common.R`:

| Rule | Meaning |
|---|---|
| R1 | `track_name` must be present |
| R2 | `track_id` must be present (needed to de-duplicate) |
| R3 | `track_genre` must be present |
| R4 | `popularity` must be a number in 0–100 |
| R5 | `duration_ms` must be a number greater than 0 |
| R6 | `is_hit = 1` when `popularity >= 70` |
| R7 | one row per `(track_id, track_genre)` |

Two grains are then used deliberately:

- **`songs_clean`** — one row per `(song, genre)`. Used for genre questions, so a
  song in three genres counts in all three.
- **`songs_unique`** — one row per `track_id`, keeping the most popular copy and, on
  a tie, the alphabetically first genre. Used for every other question so no song is
  counted twice.

The MapReduce jobs work on the **raw rows** and apply only R3/R4 (they never need
`track_name` or `duration_ms`). So MapReduce row counts are slightly higher than
Hive's, and `00_setup.hql` prints exactly how many rows account for the difference.
That is expected, not a bug — see `VIVA_GUIDE.md`.

## 10. Limitations

1. **`popularity` is a snapshot.** It reflects Spotify's score at collection time,
   not all-time chart success.
2. **The hit threshold of 70 is a choice.** It is defined in three places that must
   be changed together: `HIT_LIMIT` in `GenreHitCount.java`, the `>= 70` in
   `00_setup.hql`, and `HIT_MIN` in `r/00_common.R`.
3. **Correlation is not causation.** Chart 5 and Query 4 show association only.
4. **"Main artist" ignores collaborators.** Query 3 credits only the first name in
   the semicolon-separated `artists` field.
5. **`track_id` identifies a recording, not a song.** A single and an album release
   of the same song are two rows. Only Query 8 collapses them.
6. **The dataset is small for Hadoop (~20 MB).** It demonstrates the techniques; the
   same code runs unchanged on far larger inputs because HDFS splits the file and
   the jobs process the splits in parallel.
7. **A quoted field containing a real newline would break the MapReduce jobs**,
   because `TextInputFormat` splits records on newlines before any parser sees them.
   This dataset has no such rows, and such a row would be reported as
   `MALFORMED_FIELD_COUNT` rather than silently miscounted.
8. **Hive genre figures exclude verbatim duplicate rows (R7); MapReduce includes
   them.** Both are reported so the gap is explainable.

## 11. Troubleshooting

### Sandbox

| Problem | Fix |
|---|---|
| Ambari `admin`/`admin` rejected | Web shell as root → `ambari-admin-password-reset` |
| A service is red/stopped in Ambari | **Service Actions → Start**. If it will not start, the VM is short of memory — close other Windows apps and restart the VM |
| `http://localhost:4200` does not load | The sandbox is still booting. Wait, then retry. Otherwise `ssh root@localhost -p 2222` |
| Forgotten the root password you set | Reset it from the VirtualBox console window (log in there as root) |
| Everything is extremely slow | Expected on a sandbox. Confirm 8192 MB and 4 CPUs in VirtualBox **Settings → System**, and close Eclipse and browsers while jobs run |

### HDFS

| Problem | Fix |
|---|---|
| `Permission denied: user=root ... inode="/user"` | `sudo -u hdfs hdfs dfs -mkdir -p /user/root && sudo -u hdfs hdfs dfs -chown root:root /user/root` |
| `Name node is in safe mode` | `hdfs dfsadmin -safemode leave` |
| `No such file or directory` on a `put` | You are in the wrong folder. `cd /root/Music-Project` first |
| `fsck` shows 1 block, not 3 | The `-D dfs.blocksize=8388608` was omitted. Re-run the upload command in Step 2 |

### MapReduce

| Problem | Fix |
|---|---|
| `Output directory ... already exists` | `hdfs dfs -rm -r -f music/out/genre_hits` (or `genre_avg`) and run again |
| `UnsupportedClassVersionError` | Eclipse compiled for a newer Java than the sandbox's 8. Step 3, Option B, **B5** |
| `ClassNotFoundException: CsvLineParser` or `HeaderSchema` | Not all four classes are in the JAR. Check with `jar -tf mapreduce/music.jar \| grep -c class` — it must be 8 |
| `Could not find or load main class GenreHitCount` | Eclipse put the classes in a package. Re-do B3 with the Package box empty, or run `hadoop jar music.jar <package>.GenreHitCount` |
| Job stuck at `ACCEPTED` forever | YARN has no free memory. Close Eclipse/browsers, then restart YARN from Ambari |
| `CSV schema FALLBACK in use` in the output | Harmless with the included dataset — the job used the known layout and the results are correct. Only investigate if you swapped the CSV |

### Hive

| Problem | Fix |
|---|---|
| `Table not found` | Hive was started from a different folder than the one that created the tables. Always run it from `/root/Music-Project` |
| `Path does not exist` on the LOCATION | `--hivevar musicdir=/user/root/music` was omitted, or Step 2 did not run |
| `FAILED: ... OpenCSVSerde` | Add the SerDe jar for the session: `hive --auxpath /usr/hdp/current/hive-client/lib/hive-serde.jar --hivevar musicdir=/user/root/music -f hive/00_setup.hql` |
| An `ORC` error on `CREATE TABLE` | Rare on Hive 1.2.1, but if it happens just delete the two `STORED AS ORC` lines in `hive/00_setup.hql` and re-run. The tables then store as plain text and everything still works, a little slower |
| A query returns 0 rows | `00_setup.hql` did not finish. Re-run it and read its output |

### R (on Windows)

| Problem | Fix |
|---|---|
| `there is no package called 'dplyr'` | In RStudio: `install.packages(c("dplyr","ggplot2","tidyr"))` |
| `Could not find 'dataset.csv'` | The error lists every path it tried. Set the working directory to the `Music-Project` folder (**Session → Set Working Directory**) |
| Charts look wrong or empty | Check the cleaning summary the script prints — it should report 114,000 raw rows |

## 12. Project sheet

| Field | Value |
|---|---|
| Project title | Music Trends & Hit Song Analytics Using Hadoop MapReduce and Hive |
| Big Data tools | Hadoop HDFS, Hadoop MapReduce (Java), Apache Hive |
| Visualisation tool | R (ggplot2) |

For the complete end-to-end explanation, the reasoning behind every design choice,
and viva questions with answers, see **`VIVA_GUIDE.md`**.
