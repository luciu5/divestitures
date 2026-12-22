# =============================================================================
# spec.R
#
# The divestiture fits. Everything is branch_entry's specification (code/sdid/R/spec.R: the donor rule, the window, at least
# 5 donors, equal event weights, the solver cap, and its two cuts, ΔHHI >= 100 and true entry at h = 0, 1), except the
# deviations of this project:
#   - the treated events: branch_entry drops overlap events with a board-ordered divestiture at h = 0, 1; here they are kept
#     and are the treated group of interest;
#   - reference group 1 (mergers without a divestiture) in two designs:
#       A_all        all overlap events against branch_entry's donors (no merger at T..T+2, reference group 2), with the
#                    divested / not-divested cut: its difference of group means is the divestiture's mitigation;
#       B_refmerger  divested events only; donors are the treated counties of the non-divested events with the same T
#                    (code/02_refmerger_stack.R), so the ATT is the divested merger's effect relative to a merger without one;
#   - the window (code/env.sh: panel from 1994, T = 1997-2022).
# Sourced after branch_entry's R/fits.R (SPEC, SPLITS, GROUPS); this file is part of every fit's cache key.
# DIV_MATCHED_ONLY=1 drops the divested events whose divestiture is not linked to an order of the event's own parties
# (divested_events.parquet, div_matched) from every variant.
# =============================================================================
DIV_EXPR <- quote(cty_event_divestitures + F1cty_event_divestitures > 0)   # the complement of branch_entry's treated filter

DIV_SPLIT <- list(div = list(group = "divested", formula = ~ divested, term = "divestedTRUE",
                             labels = c("FALSE" = "No divestiture", "TRUE" = "Board-ordered divestiture"),
                             stat = c("FALSE" = "no divestiture", "TRUE" = "divestiture"), by = "board-ordered divestiture at h = 0, 1"))

# divested_events.parquet (02), read through DuckDB: arrow's thread pool, once started in this process, deadlocks the forked
# workers of the estimation step (par_map), so 10_fit.R does not use arrow
read_div_events <- function(cols = "*") {
  con <- duck_connect(); on.exit(DBI::dbDisconnect(con, shutdown = TRUE))
  setDT(DBI::dbGetQuery(con, sprintf("SELECT %s FROM read_parquet('%s')", paste(cols, collapse = ", "), din("divested_events.parquet"))))
}

# events left out of every variant (DIV_MATCHED_ONLY=1): the unmatched divested events, as literal ids so the cache key sees them
div_excluded <- function() {
  if (Sys.getenv("DIV_MATCHED_ONLY", unset = "0") != "1") return(integer())
  ev <- read_div_events()
  sort(ev[divested == TRUE & !div_matched, cty_event_id])
}

div_variants <- function(excl = div_excluded()) {
  ex <- if (length(excl)) bquote(!(cty_event_id %in% .(excl)))
  list(
    A_all       = list(stack = FILES$stack, treated_filter = ex, groups = c(list(divested = DIV_EXPR), GROUPS), cuts = c(DIV_SPLIT, SPLITS),
                       label = "all overlap events, branch_entry donors; divested vs not, and branch_entry's cuts"),
    B_refmerger = list(stack = din("stack_refmerger.parquet"), treated_filter = ex, groups = GROUPS, cuts = SPLITS,
                       label = "divested events, donors = non-divested merger counties of the same T; branch_entry's cuts"))
}
