#!/usr/bin/env bash
# Integration tests through the real CLI. SSH and SCP are simulated locally;
# tar, file replacement, exit codes, and the interactive menu are real.
set -euo pipefail

SCRIPT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/BackupAutomation/backup_manager.sh}"
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
export REAL_TAR="$(command -v tar)"
export PATH="$WORK/bin:$PATH"
export TAR_MODE=ok REMOTE_MODE=ok
mkdir -p "$WORK/bin" "$WORK/app/source" "$WORK/remote's backups"
cp "$SCRIPT" "$WORK/app/backup_manager.sh"
APP="$WORK/app"
REMOTE="$WORK/remote's backups"
LOCAL_ARCHIVE="$APP/backups/latest_backup.tar.gz"
REMOTE_ARCHIVE="$REMOTE/latest_backup.tar.gz"
printf 'REMOTE_USER="test"\nREMOTE_IP="127.0.0.1"\nREMOTE_DIR="%s"\nSOURCE_DIR="%s"\n' "$REMOTE" "$APP/source" > "$APP/config.env"

cat > "$WORK/bin/tar" <<'SH'
#!/usr/bin/env bash
if [[ "$1" == "-czf" && "$TAR_MODE" != ok ]]; then
    printf 'partial archive' > "$2"
    [[ "$TAR_MODE" == corrupt ]] && exit 0
    exit 2
fi
exec "$REAL_TAR" "$@"
SH

cat > "$WORK/bin/ssh" <<'SH'
#!/usr/bin/env bash
[[ "$REMOTE_MODE" == offline ]] && exit 255
while [[ "$1" == -o ]]; do shift 2; done
shift # simulated host
exec bash -c "$1"
SH

cat > "$WORK/bin/scp" <<'SH'
#!/usr/bin/env bash
while [[ "$1" == -* ]]; do
    if [[ "$1" == -o ]]; then shift 2; else shift; fi
done
source=$1
dest=${2#*:}
case "$REMOTE_MODE" in
    interrupted) printf 'partial transfer' > "$dest"; exit 1 ;;
    corrupt) printf 'corrupt archive' > "$dest"; exit 0 ;;
    *) cp -- "$source" "$dest" ;;
esac
SH

chmod +x "$WORK/bin/"*

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
run() { bash "$APP/backup_manager.sh" --auto; }
expect_failure() { if run; then fail "expected nonzero exit status"; fi; }
assert_content() {
    local got
    got=$("$REAL_TAR" -xOzf "$1" source/data.txt) || fail "invalid archive: $1"
    [[ "$got" == "$2" ]] || fail "expected '$2', got '$got' in $1"
}
assert_no_staging() {
    local extra
    extra=$(find "$APP/backups" "$REMOTE" -name '.latest_backup.tar.gz.*' -print)
    [[ -z "$extra" ]] || fail "temporary archive remained: $extra"
}

printf 'v1' > "$APP/source/data.txt"
run
assert_content "$LOCAL_ARCHIVE" v1
assert_content "$REMOTE_ARCHIVE" v1
assert_no_staging
pass "initial local and remote backups are readable (remote path has spaces and an apostrophe)"

printf 'v2' > "$APP/source/data.txt"
TAR_MODE=partial
expect_failure
assert_content "$LOCAL_ARCHIVE" v1
assert_content "$REMOTE_ARCHIVE" v1
assert_no_staging
grep -q 'FAILED: Local backup' "$APP/backup.log" || fail "local failure not logged"
pass "failed compression preserves both previous archives and returns failure"

TAR_MODE=corrupt
expect_failure
assert_content "$LOCAL_ARCHIVE" v1
assert_content "$REMOTE_ARCHIVE" v1
assert_no_staging
pass "archive verification rejects a corrupt archive even when compression exits zero"

TAR_MODE=ok
REMOTE_MODE=interrupted
expect_failure
assert_content "$LOCAL_ARCHIVE" v2
assert_content "$REMOTE_ARCHIVE" v1
assert_no_staging
pass "interrupted SCP preserves previous remote backup"

printf 'v3' > "$APP/source/data.txt"
REMOTE_MODE=corrupt
expect_failure
assert_content "$LOCAL_ARCHIVE" v3
assert_content "$REMOTE_ARCHIVE" v1
assert_no_staging
pass "remote validation rejects a corrupt upload even when SCP exits zero"

printf 'v4' > "$APP/source/data.txt"
REMOTE_MODE=offline
expect_failure
assert_content "$LOCAL_ARCHIVE" v4
assert_content "$REMOTE_ARCHIVE" v1
assert_no_staging
pass "offline remote does not destroy its earlier backup; latest local backup remains usable"

REMOTE_MODE=ok
run
assert_content "$LOCAL_ARCHIVE" v4
assert_content "$REMOTE_ARCHIVE" v4
assert_no_staging
pass "successful retry replaces both copies"

mv "$APP/source" "$APP/source-unavailable"
expect_failure
assert_content "$LOCAL_ARCHIVE" v4
assert_content "$REMOTE_ARCHIVE" v4
assert_no_staging
mv "$APP/source-unavailable" "$APP/source"
pass "missing source returns failure without changing either archive"

# Exercise the interactive menu, not only the cron entry point.
printf 'v5' > "$APP/source/data.txt"
printf '1\n\n5\n' | TERM=xterm bash "$APP/backup_manager.sh" > "$WORK/menu.out"
assert_content "$LOCAL_ARCHIVE" v5
assert_content "$REMOTE_ARCHIVE" v5
assert_no_staging
grep -q '\[DONE\]' "$WORK/menu.out" || fail "interactive success not shown"
pass "interactive Backup Now menu successfully updates both archives"

printf 'v6' > "$APP/source/data.txt"
TAR_MODE=partial
printf '1\n\n5\n' | TERM=xterm bash "$APP/backup_manager.sh" > "$WORK/menu.out"
assert_content "$LOCAL_ARCHIVE" v5
assert_content "$REMOTE_ARCHIVE" v5
assert_no_staging
grep -q '\[FAILED\]' "$WORK/menu.out" || fail "interactive failure not shown"
pass "interactive Backup Now menu reports failure and preserves both archives"

# Start a fresh install: failed creation must not leave a published partial file.
rm -- "$LOCAL_ARCHIVE"
expect_failure
[[ ! -e "$LOCAL_ARCHIVE" ]] || fail "first failed backup published an invalid archive"
assert_content "$REMOTE_ARCHIVE" v5
assert_no_staging
pass "first-run failure leaves no invalid local archive"

TAR_MODE=ok
sed -i 's/^REMOTE_IP=.*/REMOTE_IP=""/' "$APP/config.env"
run
assert_content "$LOCAL_ARCHIVE" v6
assert_content "$REMOTE_ARCHIVE" v5
assert_no_staging
pass "local-only configuration returns success without contacting remote"

printf '\nAll 12 backup reliability tests passed.\n'
