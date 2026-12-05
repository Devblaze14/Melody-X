#!/usr/bin/env bash
# ===========================================================================
#  run.sh - run the whole project, or just one part of it.
#
#  FIRST RUN and EVERY RUN AFTER are the same single command:
#
#      ./run.sh
#
#  The script is idempotent: it recreates HDFS folders only if missing,
#  re-uploads the data with -f, and deletes old MapReduce output folders
#  before re-running. So you never hit "Output directory already exists".
#
#  Run one stage only:
#      ./run.sh hdfs     upload the data to HDFS
#      ./run.sh build    compile the Java and build music.jar
#      ./run.sh mr       run the two MapReduce jobs
#      ./run.sh hive     run the Hive setup + the 8 queries
#      ./run.sh r        produce the 6 R charts
#      ./run.sh nor      everything EXCEPT R  <- use this on the HDP sandbox,
#                        which has no R; run the charts in RStudio on Windows
#
#  Run this INSIDE the VM / sandbox.
#
#  ON THE HORTONWORKS HDP 2.6.5 SANDBOX: use  ./run.sh nor
#  The sandbox has no R installed, so the chart stage would fail. Produce the
#  charts in RStudio on your Windows host instead - they need no Hadoop.
# ===========================================================================
set -u

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"

HDFS_BASE="/user/${USER}/music"

# How many HDFS blocks we want the dataset split into.
#
# WHY THIS IS NOT JUST THE 128 MB DEFAULT: what creates parallelism in MapReduce
# is the number of BLOCKS, not the number of gigabytes. A 20 MB dataset sits in a
# single 128 MB block, so Hadoop would run exactly ONE mapper and the job would
# demonstrate no parallel processing at all.
#
# Rather than hard-code a block size for one dataset, the script measures the
# file and picks a block size that yields roughly this many blocks. So a 20 MB
# file and a 176 MB file both end up running ~3 mappers in parallel, and you can
# swap datasets without touching anything.
#
# Set TARGET_BLOCKS=0 to just use the cluster default block size.
TARGET_BLOCKS=3

DATASET="$PROJECT_DIR/data/dataset.csv"
LOOKUP="$PROJECT_DIR/data/genre_family.csv"
CHARTS="$PROJECT_DIR/charts"

RED=$'\033[31m'; GRN=$'\033[32m'; YEL=$'\033[33m'; BLD=$'\033[1m'; OFF=$'\033[0m'
step() { printf "\n%s==> %s%s\n" "$BLD" "$*" "$OFF"; }
ok()   { printf "    %s* %s%s\n" "$GRN" "$*" "$OFF"; }
warn() { printf "    %s! %s%s\n" "$YEL" "$*" "$OFF"; }
die()  { printf "\n%sERROR: %s%s\n\n" "$RED" "$*" "$OFF" >&2; exit 1; }

# ---------------------------------------------------------------- checks
check_dataset() {
  [ -f "$DATASET" ] || die "data/dataset.csv is missing.
    Download the dataset (see README section 3), rename it to dataset.csv,
    and put it in:  $PROJECT_DIR/data/"
  local n; n=$(wc -l < "$DATASET")
  ok "dataset.csv found ($n lines)"
}

need() { command -v "$1" >/dev/null 2>&1 || die "'$1' is not on your PATH. $2"; }

# ---------------------------------------------------------------- stages
stage_hdfs() {
  step "1/4  Uploading data to HDFS"
  need hdfs "Start the Hadoop VM and make sure \$HADOOP_HOME/bin is on PATH."
  check_dataset
  [ -f "$LOOKUP" ] || die "data/genre_family.csv is missing from the project."

  # On the HDP sandbox, services are managed by Ambari, not by start-dfs.sh.
  # Just check HDFS answers; if it does not, the fix is in Ambari.
  if ! hdfs dfs -ls / >/dev/null 2>&1; then
    die "HDFS is not responding.
    On the HDP sandbox: open Ambari at http://localhost:8080 and make sure
    HDFS, YARN, MapReduce2 and Hive are started (green tick).
    On a plain Hadoop VM: run  start-dfs.sh && start-yarn.sh"
  fi
  ok "HDFS is responding"

  hdfs dfs -mkdir -p "$HDFS_BASE/raw" "$HDFS_BASE/lookup" || die "could not create HDFS folders"
  if [ "$TARGET_BLOCKS" -gt 0 ] 2>/dev/null; then
    local sz blk mb
    sz=$(wc -c < "$DATASET")
    blk=$(( (sz + TARGET_BLOCKS - 1) / TARGET_BLOCKS ))
    blk=$(( ((blk + 1048575) / 1048576) * 1048576 ))      # round up to whole MB
    [ "$blk" -lt 1048576 ]   && blk=1048576               # HDFS minimum, 1 MB
    [ "$blk" -gt 134217728 ] && blk=134217728             # no point above 128 MB
    mb=$(( blk / 1048576 ))
    ok "using a ${mb} MB block size to target ~${TARGET_BLOCKS} blocks"
    hdfs dfs -D "dfs.blocksize=$blk" -put -f "$DATASET" "$HDFS_BASE/raw/" \
      || die "upload of dataset.csv failed"
  else
    hdfs dfs -put -f "$DATASET" "$HDFS_BASE/raw/" || die "upload of dataset.csv failed"
  fi
  hdfs dfs -put -f "$LOOKUP"  "$HDFS_BASE/lookup/" || die "upload of genre_family.csv failed"
  ok "uploaded to $HDFS_BASE"
  hdfs dfs -ls -h "$HDFS_BASE/raw" | grep -v '^Found' || true

  # Report the block count - this is the number of mappers the jobs will use.
  local blocks
  blocks=$(hdfs fsck "$HDFS_BASE/raw/dataset.csv" 2>/dev/null \
           | grep -o 'Total blocks (validated):[[:space:]]*[0-9]*' | grep -o '[0-9]*$')
  if [ -n "${blocks:-}" ]; then
    ok "stored as $blocks HDFS block(s) -> the MapReduce jobs will run $blocks mapper(s)"
  fi
}

stage_build() {
  step "2/4  Building music.jar"
  need hadoop "Start the Hadoop VM and make sure \$HADOOP_HOME/bin is on PATH."
  need javac  "You have only the Java runtime. Install a JDK: sudo apt install default-jdk"
  cd "$PROJECT_DIR/mapreduce"
  rm -rf classes music.jar; mkdir -p classes
  javac -classpath "$(hadoop classpath)" -d classes \
        CsvLineParser.java HeaderSchema.java GenreHitCount.java GenreAvgPopularity.java \
    || die "compilation failed (see the messages above)"
  jar -cf music.jar -C classes . || die "jar creation failed"
  ok "music.jar built ($(jar -tf music.jar | grep -c '\.class$') classes)"
  cd "$PROJECT_DIR"
}

stage_mr() {
  step "3/4  Running the two MapReduce jobs"
  need hadoop "Start the Hadoop VM first."
  [ -f "$PROJECT_DIR/mapreduce/music.jar" ] || stage_build
  cd "$PROJECT_DIR/mapreduce"

  # Deleting first is what makes a re-run a single command.
  hdfs dfs -rm -r -f "$HDFS_BASE/out/genre_hits" "$HDFS_BASE/out/genre_avg" >/dev/null 2>&1

  hadoop jar music.jar GenreHitCount      "$HDFS_BASE/raw" "$HDFS_BASE/out/genre_hits" \
    || die "GenreHitCount failed. If it says MRAppMaster not found, see README section 11."
  ok "Job 1 (GenreHitCount) finished"
  hadoop jar music.jar GenreAvgPopularity "$HDFS_BASE/raw" "$HDFS_BASE/out/genre_avg" \
    || die "GenreAvgPopularity failed."
  ok "Job 2 (GenreAvgPopularity) finished"

  printf "\n    %sTop 10 genres by hit count%s\n" "$BLD" "$OFF"
  hdfs dfs -cat "$HDFS_BASE/out/genre_hits/part-r-00000" | sort -t$'\t' -k2 -nr | head -10 | sed 's/^/      /'
  printf "\n    %sTop 10 genres by average popularity%s\n" "$BLD" "$OFF"
  hdfs dfs -cat "$HDFS_BASE/out/genre_avg/part-r-00000"  | sort -t$'\t' -k3 -nr | head -10 | sed 's/^/      /'
  cd "$PROJECT_DIR"
}

stage_hive() {
  step "4a/4  Running Hive"
  need hive "Install Hive in the VM and put \$HIVE_HOME/bin on PATH."
  # Run Hive from the PROJECT ROOT, not from hive/.
  # Hive keeps its Derby metastore in whatever folder it is launched from, so
  # launching it here means the tables stay visible to a plain
  #     hive -f hive/02_hit_rate_by_family.hql
  # typed from the project root later. That removes a "cd hive" step from the
  # live demo, and removes the classic "Table not found" trap that comes from
  # starting Hive in a different directory than the one that created the tables.
  cd "$PROJECT_DIR"
  hive --hivevar musicdir="$HDFS_BASE" -f hive/00_setup.hql \
    || die "00_setup.hql failed. If it mentions the metastore, run once: schematool -dbType derby -initSchema"
  ok "tables created and data-quality checks printed"
  : > "$PROJECT_DIR/hive_results.txt"
  for f in hive/0[1-8]_*.hql; do
    echo "=== $(basename "$f")" | tee -a "$PROJECT_DIR/hive_results.txt"
    hive -f "$f" 2>/dev/null | tee -a "$PROJECT_DIR/hive_results.txt"
  done
  ok "all 8 queries written to hive_results.txt"
  cd "$PROJECT_DIR"
}

stage_r() {
  step "4b/4  Building the R charts"
  need Rscript "Install R: sudo apt install r-base r-cran-dplyr r-cran-ggplot2 r-cran-tidyr"
  check_dataset
  mkdir -p "$CHARTS"; cd "$CHARTS"
  local failed=0
  for f in "$PROJECT_DIR"/r/R-*.R; do
    printf "    %s ... " "$(basename "$f")"
    if Rscript "$f" >/dev/null 2>"$CHARTS/.err"; then echo "ok"
    else echo "FAILED"; sed 's/^/        /' "$CHARTS/.err"; failed=1; fi
  done
  rm -f "$CHARTS/.err"
  [ "$failed" -eq 0 ] || die "at least one R script failed (messages above)"
  ok "charts in $CHARTS"
  ls -1 "$CHARTS"/*.png | sed 's/^/      /'
  cd "$PROJECT_DIR"
}

# ---------------------------------------------------------------- main
case "${1:-all}" in
  hdfs)  stage_hdfs ;;
  build) stage_build ;;
  mr)    stage_mr ;;
  hive)  stage_hive ;;
  r)     stage_r ;;
  nor)   stage_hdfs; stage_build; stage_mr; stage_hive ;;   # everything except R
  all)
    # Run every stage, and DO NOT stop at the first failure. During a demo a
    # broken Hive install should not cost you the charts as well. Each stage is
    # run in a subshell so a 'die' inside it ends that stage only; the summary
    # at the end says exactly what worked and what did not.
    FAILED=""
    for st in hdfs build mr hive r; do
      if ( "stage_$st" ); then :; else FAILED="$FAILED $st"; warn "stage '$st' failed - carrying on with the rest"; fi
    done

    printf "\n%s================ SUMMARY ================%s\n" "$BLD" "$OFF"
    for st in hdfs build mr hive r; do
      case " $FAILED " in
        *" $st "*) printf "  %s[FAILED]%s %s\n" "$RED" "$OFF" "$st" ;;
        *)         printf "  %s[ ok   ]%s %s\n" "$GRN" "$OFF" "$st" ;;
      esac
    done
    echo
    if [ -z "$FAILED" ]; then
      printf "%s%sEverything finished.%s\n" "$BLD" "$GRN" "$OFF"
    else
      printf "%sThese stages failed:%s%s\n" "$YEL" "$FAILED" "$OFF"
      printf "Re-run just one with:  ./run.sh <stage>\n"
    fi
    printf "  MapReduce output : hdfs dfs -ls %s/out\n" "$HDFS_BASE"
    printf "  Hive results     : hive_results.txt\n"
    printf "  Charts           : charts/\n\n"
    [ -z "$FAILED" ] || exit 1
    ;;
  *)     echo "Usage: ./run.sh [all|nor|hdfs|build|mr|hive|r]"
         echo "  nor = everything except R (use this on the HDP sandbox)"; exit 2 ;;
esac
