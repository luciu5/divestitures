#!/bin/bash
# The divestitures pipeline, in order. Logs go to $SDID_OUTPUT/$SDID_TAG/logs/<step>.log.
#
#   code/run_all.sh                         every step
#   code/run_all.sh divestitures data       selected steps (names below, in pipeline order)
#   code/run_all.sh -s "<prefix>" data      run the R steps of `data` through a command prefix, e.g. a slurm srun
#
# Steps: divestitures  code/01_divestitures.R (board-order divestitures from fsrdb -> data/*.parquet; needs the database)
#        data          branch_entry's sdid/run_all.sh panel bank typology stack outcomes profile events (needs the database in 01-04)
#        refmerger     code/02_refmerger_stack.R (design-B donors, treated flag, validation)
#        branches      code/20_branch_panel.R (branch x year panel from fsrdb's SOD -> data/branches/branch_panel.parquet; needs the database)
#        fit           code/10_fit.R
#        branch_events code/21_branch_events.R
#        branch_fit    code/22_branch_fit.R
#        packet        code/30_packet.R (LaTeX/PDF results packet in output/packet/<tag>/ from the result files only; needs pdflatex)
# Settings: code/env.sh (SDID_TAG, DIV_YEAR, the sample window, paths).
set -eo pipefail
DIV_REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$DIV_REPO/code/env.sh"
PREFIX=""
if [ "$1" = "-s" ]; then PREFIX=$2; shift 2; fi
declare -A SCRIPT=([divestitures]=01_divestitures.R [refmerger]=02_refmerger_stack.R [branches]=20_branch_panel.R [fit]=10_fit.R
             [branch_events]=21_branch_events.R [branch_fit]=22_branch_fit.R [packet]=30_packet.R)
ORDER=(divestitures data refmerger branches fit branch_events branch_fit packet)
STEPS=("$@"); [ ${#STEPS[@]} -gt 0 ] || STEPS=("${ORDER[@]}")
for s in "${STEPS[@]}"; do [[ " ${ORDER[*]} " == *" $s "* ]] || { echo "unknown step: $s (steps: ${ORDER[*]})" >&2; exit 1; }; done
LOGS=$SDID_OUTPUT/$SDID_TAG/logs
mkdir -p "$LOGS"
for s in "${ORDER[@]}"; do
  [[ " ${STEPS[*]} " == *" $s "* ]] || continue
  echo "[$s] $(date +%T)"
  t0=$SECONDS
  if [ "$s" = data ]; then
    # branch_entry's run_all.sh writes its own per-step logs to $SDID_OUTPUT/$SDID_TAG/logs/ (and the checks to $SDID_DATA/$SDID_TAG/logs/)
    bash "$SDID/run_all.sh" ${PREFIX:+-s "$PREFIX"} panel bank typology stack outcomes profile events > "$LOGS/data.log" 2>&1 \
      || { echo "[$s] FAILED; see $LOGS/data.log and the step logs in $LOGS" >&2; exit 1; }
  else
    f=$DIV_REPO/code/${SCRIPT[$s]}
    [ -f "$f" ] || { echo "[$s] FAILED: $f does not exist yet" >&2; exit 1; }
    $PREFIX Rscript "$f" > "$LOGS/$s.log" 2>&1 || { echo "[$s] FAILED; see $LOGS/$s.log" >&2; exit 1; }
  fi
  echo "[$s] done in $((SECONDS - t0))s"
done
echo "done $(date +%T)"
