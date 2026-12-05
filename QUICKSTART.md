# Quick Start

> **Presenting this to an examiner?** Use [DEMO.md](DEMO.md) — the 13 commands to
> type live, with what to say at each one.

If you have never run a Hadoop project, read this page and nothing else.
`README.md` has the full detail; `VIVA_GUIDE.md` explains how it all works.

---

## What you need

| | |
|---|---|
| A Hadoop VM | Linux VM (VirtualBox/VMware) with Hadoop + Hive working |
| The dataset | Already included — `data/dataset.csv` |
| R | Inside the VM, **or** R + RStudio on Windows (the charts need no Hadoop) |

---

## Step 1 — Nothing to download

The dataset is already in `data/dataset.csv` — the 114,000-row
[Spotify Tracks Dataset](https://www.kaggle.com/datasets/maharshipandya/-spotify-tracks-dataset)
(CC0, ~19 MB). Just check it survived the copy to the VM:

```bash
wc -l data/dataset.csv      # expect 114001
```

If it is missing or you want to swap in a different file, download it from the link
above and save it as `data/dataset.csv`.

> **It is hard to break.** The jobs read the column positions from the CSV header, and
> if that fails for any reason they fall back to this dataset's known layout and keep
> running rather than stopping. The R scripts do the same. You will see a
> `SCHEMA_FALLBACK_USED` counter if the fallback was used.

## Step 2 — Run everything

Inside the VM, from the project folder:

```bash
./run.sh
```

That one command does all of it: starts Hadoop if it is not running, uploads the
data to HDFS, compiles the Java, builds `music.jar`, runs both MapReduce jobs, runs
the Hive setup and all 8 queries, and produces the 6 R charts.

If the file is not executable yet:

```bash
chmod +x run.sh
```

---

## Step 3 — Running it again

**The same single command.** `./run.sh` is safe to re-run as often as you like — it
re-uploads the data and deletes old MapReduce output folders for you, so you never
see *"Output directory already exists"*.

Only need one part?

```bash
./run.sh hdfs     # just upload the data
./run.sh build    # just compile + build music.jar
./run.sh mr       # just the two MapReduce jobs
./run.sh hive     # just the Hive setup + 8 queries
./run.sh r        # just the 6 charts  (works with no Hadoop at all)
```

---

## What you get

| Where | What |
|---|---|
| `hdfs dfs -ls /user/$USER/music/out` | Two MapReduce outputs |
| `hive_results.txt` | All 8 Hive query results |
| `charts/` | `chart1_...png` to `chart6_...png` |

---

## Using Eclipse instead of `./run.sh build`

If your course requires exporting the JAR from Eclipse, see **README section 7,
Step 5, Option A**. Three things decide whether it works:

1. All **four** `.java` files go in the **default package** (straight under `src`,
   no package folder).
2. Hadoop JARs on the build path, from `common/`, `common/lib/`, `mapreduce/`, `hdfs/`.
3. **Java Compiler compliance level set to the VM's Java version** — otherwise the
   job fails at runtime with `UnsupportedClassVersionError`.

Export with **Export → Java → JAR file** (not *Runnable JAR*), save it as
`mapreduce/music.jar`, then check it:

```bash
jar -tf mapreduce/music.jar | grep -c '\.class$'      # expect 8
```

Then run `./run.sh mr` — it uses the JAR you exported.

---

## If something breaks

| Message | Fix |
|---|---|
| `data/dataset.csv is missing` | The file did not copy across to the VM — re-copy it, or download it again (Step 1) |
| `CSV schema FALLBACK in use` | Harmless if you are using the included dataset. If you swapped the file, check its header names |
| `Output directory already exists` | You ran `hadoop jar` by hand; use `./run.sh mr` instead, it cleans up first |
| `Could not find or load main class ...MRAppMaster` | Your VM's `mapred-site.xml` is missing three `*.env` properties — README section 11 |
| `UnsupportedClassVersionError` | Eclipse compiled for a newer Java than the VM — README Step 5, Option A, point 4 |
| Hive `Table not found` | Run Hive from the project root (not from inside `hive/`), or use `./run.sh hive` |
| `there is no package called 'dplyr'` | `sudo apt install r-cran-dplyr r-cran-ggplot2 r-cran-tidyr` |
| Job sits at `ACCEPTED` and never starts | YARN memory is not configured for a VM. Apply README section 6.4 |
| `running beyond virtual memory limits` | Set `yarn.nodemanager.vmem-check-enabled` to `false` — README section 6.4 |
| Container `killed by YARN for exceeding memory limits` | Your `-Xmx` is too close to the container size; use ~80% — README section 6.4 |

The complete table is in **README section 11**.
