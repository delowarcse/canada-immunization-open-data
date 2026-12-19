#!/usr/bin/env bash
# Build the Oracle schema end to end with SQL*Plus.
#
# Run where SQL*Plus can reach the database and the database can read the
# repository (CI runs it inside the gvenzl/oracle-free container with the
# repository mounted at /workspace). Release metadata comes from
# data/raw/manifest.json; CI extracts it with jq and passes it in:
#
#   ORACLE_PASSWORD=... APP_PASSWORD=... REPO_DIR=/workspace \
#   CNICS_SHA=... CNICS_REL=... FLU_SHA=... FLU_REL=... CNDSS_SHA=... oracle/build.sh
set -euo pipefail

CONNECT="${ORACLE_CONNECT:-localhost:1521/FREEPDB1}"
SYS_PW="${ORACLE_PASSWORD:?set ORACLE_PASSWORD (SYS password)}"
APP_PW="${APP_PASSWORD:?set APP_PASSWORD (application schema password)}"
REPO="${REPO_DIR:-/workspace}"
OUT="${REPO}/outputs/oracle"
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

run() {  # user, password, script, args...
  local user="$1" pw="$2" script="$3"; shift 3
  echo "== ${script} (as ${user})"
  if [[ "$user" == "sys" ]]; then
    sqlplus -s -l "sys/${pw}@//${CONNECT} as sysdba" "@${script}" "$@"
  else
    sqlplus -s -l "${user}/${pw}@//${CONNECT}" "@${script}" "$@"
  fi
}

mkdir -p "$OUT" "${REPO}/data/oracle_log"

run sys "$SYS_PW" 00_setup.sql "$APP_PW" "$REPO"
run cio "$APP_PW" 01_tables.sql
run cio "$APP_PW" 02_pkg_cio_stats.sql
run cio "$APP_PW" 03_pkg_cio_load.sql
run cio "$APP_PW" 04_views.sql
run cio "$APP_PW" 05_pkg_cio_quality.sql
run cio "$APP_PW" 06_security.sql
run cio "$APP_PW" 07_run.sql "$CNICS_SHA" "$CNICS_REL" "$FLU_SHA" "$FLU_REL" "$CNDSS_SHA"
run cio "$APP_PW" 08_tests.sql "$CNICS_SHA" "$CNICS_REL"
run cio "$APP_PW" 09_export.sql "$OUT"
run cio_reporter "$APP_PW" 10_reporter_check.sql "$OUT"
echo "== Oracle build complete; extracts in ${OUT}"
