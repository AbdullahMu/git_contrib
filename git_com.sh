#!/usr/bin/env bash
# git_com.sh — append backdated commits for every day from the day after
# the last commit through today. Each day gets a uniformly random number
# of commits in [0, 1024]. If the last commit is already on today, do
# nothing. Uses git fast-import for speed. Each commit writes a unique
# blob so the tree actually changes (empty commits do not count toward
# the GitHub contribution graph).

set -euo pipefail
cd "$(dirname "$0")"

BRANCH=$(git symbolic-ref --short HEAD)
NAME=$(git config user.name 2>/dev/null || echo "Decorator")
EMAIL=$(git config user.email 2>/dev/null || echo "decorator@example.com")

LAST_COMMIT_DATE=$(git log -1 --format=%cI | cut -dT -f1)
TODAY=$(date +%Y-%m-%d)

if [[ "$LAST_COMMIT_DATE" == "$TODAY" ]]; then
  echo "last commit is already on $TODAY — nothing to do"
  exit 0
fi

START_EPOCH=$(TZ=UTC date -j -v+1d -f "%Y-%m-%d %H:%M:%S" "$LAST_COMMIT_DATE 12:00:00" +%s)
END_EPOCH=$(TZ=UTC date -j -f "%Y-%m-%d %H:%M:%S" "$TODAY 12:00:00" +%s)
DAYS=$(( (END_EPOCH - START_EPOCH) / 86400 + 1 ))

HEAD_SHA=$(git rev-parse HEAD)
TMP_REF="refs/heads/__gitcom_tmp"

echo "branch:           $BRANCH"
echo "last commit day:  $LAST_COMMIT_DATE"
echo "today:            $TODAY"
echo "days to fill:     $DAYS"

awk -v start="$START_EPOCH" -v end="$END_EPOCH" \
    -v name="$NAME" -v email="$EMAIL" \
    -v seed="$HEAD_SHA" -v ref="$TMP_REF" '
BEGIN {
  srand()
  msg = "auto commit backup point"
  msg_len = length(msg)
  mark = 0
  prev_commit = 0
  used_seed = 0
  for (t = start; t <= end; t += 86400) {
    n = int(rand() * 1025)   # uniform integer in [0, 1024]
    for (i = 1; i <= n; i++) {
      content = sprintf("%d-%d", t, i)
      content_len = length(content)
      blob_mark = ++mark
      printf "blob\n"
      printf "mark :%d\n", blob_mark
      printf "data %d\n%s\n", content_len, content

      commit_mark = ++mark
      printf "commit %s\n", ref
      printf "mark :%d\n", commit_mark
      printf "author %s <%s> %d +0000\n", name, email, t
      printf "committer %s <%s> %d +0000\n", name, email, t
      printf "data %d\n%s\n", msg_len, msg
      if (!used_seed) {
        printf "from %s\n", seed
        used_seed = 1
      } else {
        printf "from :%d\n", prev_commit
      }
      printf "M 100644 :%d dummy_comms.txt\n", blob_mark
      printf "\n"
      prev_commit = commit_mark
    }
  }
  print "done"
}' | git -c core.fsync=none -c gc.auto=0 fast-import --done --quiet

if ! git rev-parse --verify --quiet "$TMP_REF" >/dev/null; then
  echo "all days rolled 0 commits — nothing appended"
  exit 0
fi

NEW_TIP=$(git rev-parse "$TMP_REF")
git update-ref "refs/heads/$BRANCH" "$NEW_TIP" "$HEAD_SHA"
git update-ref -d "$TMP_REF"
git checkout -f "$BRANCH" >/dev/null

added=$(git rev-list --count "$HEAD_SHA..HEAD")
echo
echo "appended $added commits over $DAYS days"
git push -u origin "$BRANCH"
