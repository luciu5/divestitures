# Environment of the divestitures project; sourced by code/run_all.sh (and usable interactively: `source code/env.sh`).
# Every variable can be overridden from the calling environment.
DIV_REPO=${DIV_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
BRANCH_ENTRY=${BRANCH_ENTRY:-$(cd "$DIV_REPO/.." && pwd)/branch_entry}   # the sibling branch_entry checkout
SDID=${SDID:-$BRANCH_ENTRY/code/sdid}

SDID_TAG=${SDID_TAG:-div_20261221}
SDID_DATA=${SDID_DATA:-$DIV_REPO/data/sdid}
SDID_CACHE=${SDID_CACHE:-$SDID_DATA/cache}
SDID_OUTPUT=${SDID_OUTPUT:-$DIV_REPO/output/sdid}
SDID_DISTANCES=${SDID_DISTANCES:-$DIV_REPO/data/nber/sf12010countydistancemiles.csv}
SDID_DIVESTITURES=${SDID_DIVESTITURES:-$DIV_REPO/data/divestitures_board_order.parquet}
SDID_DB_NAME=${SDID_DB_NAME:-fsr}
SDID_DB_HOST=${SDID_DB_HOST:-${PGHOST:-$(sed -n 's/^PGHOST=//p' "$HOME/.Renviron" 2>/dev/null | tail -n 1)}}   # host from PGHOST or ~/.Renviron, not kept in the repo

# extended window: panel from 1994 (burn-in), data years 1995-2025, events T = 1997-2022 (merger years 1998-2023)
SDID_PANEL_START=${SDID_PANEL_START:-1994}
SDID_PANEL_END=${SDID_PANEL_END:-2025}
SDID_EVENT_YEARS=${SDID_EVENT_YEARS:-1997:2022}
SDID_SOD_TABLE=${SDID_SOD_TABLE:-public.sod_with_branch_id}
SDID_THRIFTS=${SDID_THRIFTS:-exclude}

# divestiture timing: post (default, branch_entry's rule: year_post, the first SOD year showing the new owner; units without it are
# left out) or sale (year_post, else the SOD year of the documented transfer, else pre_year + 1; a sensitivity check)
DIV_YEAR=${DIV_YEAR:-post}

# synthdid 0.0.9 lives in branch_entry's library
R_LIBS=$BRANCH_ENTRY/output/.rlib${R_LIBS:+:$R_LIBS}
R_USER_CACHE_DIR=${R_USER_CACHE_DIR:-$DIV_REPO/output/.cache}
# one BLAS / OpenMP thread, always (as branch_entry's run_all.sh): the estimation step forks workers, and an OpenMP thread pool
# started in the parent (data.table, fixest) deadlocks them; the login shell exports OMP_NUM_THREADS=4, so do not inherit it
OMP_NUM_THREADS=1; MKL_NUM_THREADS=1; OPENBLAS_NUM_THREADS=1

export DIV_REPO BRANCH_ENTRY SDID SDID_TAG SDID_DATA SDID_CACHE SDID_OUTPUT SDID_DISTANCES SDID_DIVESTITURES SDID_DB_NAME SDID_DB_HOST \
       SDID_PANEL_START SDID_PANEL_END SDID_EVENT_YEARS SDID_SOD_TABLE SDID_THRIFTS DIV_YEAR R_LIBS R_USER_CACHE_DIR \
       OMP_NUM_THREADS MKL_NUM_THREADS OPENBLAS_NUM_THREADS
