# =============================================================================
# 10_fit.R
#
# The divestiture fits (code/spec.R): for each variant and each outcome of branch_entry's registry (R/fits.R), SDID weights
# fit on the outcome itself (cached by content, as in branch_entry), then the ATT, the group means and their difference for
# the variant's cuts, the event-time paths and the pre-period tests, each with the baseline SE (stacked regression clustered
# by event) and the county-clustered event-level SE. Estimation reuses branch_entry's estimate_cut().
#   source code/env.sh; Rscript code/10_fit.R          (compute node: code/run_all.sh -s "srun ..." fit)
#   SDID_OUTCOMES="hhi Nbanks" for a subset; DIV_VARIANTS="A_all B_refmerger" for a subset; SDID_REFIT=1; DIV_MATCHED_ONLY=1
# Outputs in <output>/<tag>/<variant>[_matched]/: att_table.csv, paths.csv, pretests.csv, event_effects.csv (tau_e with the
#   group), sample.csv (fitted events by T and group, donors), figures/<outcome>[_<cut>].png, SUMMARY.md; and
#   <output>/<tag>/divestitures_snapshot.json (the divestiture data the build used)
# =============================================================================
SDID <- Sys.getenv("SDID"); DIV_REPO <- Sys.getenv("DIV_REPO")
if (!nzchar(SDID) || !nzchar(DIV_REPO)) stop("source code/env.sh first")
source(file.path(SDID, "config.R")); source(file.path(SDID, "R", "fits.R"))
suppressMessages(library(duckdb))
SPEC_FILE <- file.path(DIV_REPO, "code", "spec.R"); source(SPEC_FILE)
FIT_CODE <- c(FIT_CODE, SPEC_FILE)                                   # the variants are part of the cache key
stopifnot(file.exists(FILES$stack), file.exists(FILES$cty_outcomes))
snap <- file.path(DIV_REPO, "data", "divestitures_snapshot.json")
if (file.exists(snap)) file.copy(snap, file.path(dout(), "divestitures_snapshot.json"), overwrite = TRUE) else warning("no divestiture snapshot: ", snap)

# divested_events.parquet (02) must describe the current stack: cty_event_id is a rank over the build's events, so a stale file
# would exclude or label the wrong events
local({
  con <- duck_connect(); on.exit(dbDisconnect(con, shutdown = TRUE))
  s <- setDT(dbGetQuery(con, sprintf("SELECT cty_event_id, event_key, cty_event_divestitures + F1cty_event_divestitures > 0 AS divested
                                      FROM read_parquet('%s') WHERE treated AND year = merger_year - 1", FILES$stack)))
  e <- read_div_events(c("cty_event_id", "event_key", "divested"))
  if (!isTRUE(all.equal(s[order(cty_event_id)], e[order(cty_event_id)], check.attributes = FALSE)))
    stop("divested_events.parquet does not match the stack: rerun code/run_all.sh refmerger")
})
excl <- div_excluded(); VARIANTS <- div_variants(excl)
sel <- strsplit(Sys.getenv("DIV_VARIANTS", unset = ""), "[ ,]+")[[1]]
if (length(sel)) { stopifnot(all(sel %in% names(VARIANTS))); VARIANTS <- VARIANTS[sel] }
osel <- strsplit(Sys.getenv("SDID_OUTCOMES", unset = ""), "[ ,]+")[[1]]
O <- if (length(osel)) OUTCOMES[name %in% osel] else OUTCOMES
stopifnot(nrow(O) > 0)
suffix <- if (length(excl)) "_matched" else ""
if (length(excl)) message(sprintf("DIV_MATCHED_ONLY: %d unmatched divested events left out", length(excl)))

# one variant x outcome: the weights (cached; the name keeps the variants' cache files apart)
fit_variant <- function(name, v, refit = Sys.getenv("SDID_REFIT", unset = "0") == "1") {
  stack_path <- v$stack; out_path <- FILES$cty_outcomes; tf <- v$treated_filter; gr <- v$groups
  stopifnot(file.exists(stack_path))
  sdid_cached_fit(paste0(vn, suffix, "__", name), sdid_stack_weights(
    stack_path, match_var_path = out_path,
    outcome = name, weight_outcome = name,
    treated_filter = !!tf, donor_filter = !!SPEC$donor_filter, group_by_treated = !!gr, event_weight = NULL,
    pre_years = SPEC$pre_years, post_years = SPEC$post_years, require_full_post = TRUE,
    min_donors = SPEC$min_donors, drop_small_events = TRUE, synthdid_args = list(max.iter = SPEC$max_iter),
    engine = "cpp", mc_cores = CORES),
    cache_dir = CACHE_DIR, files = FIT_CODE, refit = refit)
}

# ATT and path without groups (variant B), both SEs, in estimate_cut()'s layout
estimate_att <- function(fit) {
  e <- lapply(SE_TYPES, function(s) sdid_quiet_post(sdid_stack_estimate(fit, cluster = s$cluster, inference = s$inference, groups = FALSE, verbose = FALSE)))
  b <- e$base; ie <- e$cty$inference$estimates[se_type == "event_cluster"]
  list(att = cbind(b$att[, .(statistic = "ATT (all events)", estimate, se_base = se, p_base = p_value, n_events)],
                   ie[section == "att", .(se_cty = se, p_cty = p_value)]),
       paths = merge(b$path[, .(level = "all", event_time, estimate, se_base = se)],
                     ie[section == "path", .(level = "all", event_time, se_cty = se)], by = c("level", "event_time"), sort = FALSE),
       pretest = b$pretest)
}

for (vn in names(VARIANTS)) {
  v <- VARIANTS[[vn]]; OUT <- dout(paste0(vn, suffix))
  message(sprintf("== %s: %s", vn, v$label))
  fits <- setNames(lapply(O$name, fit_variant, v = v), O$name)
  # a cut needs both of its levels among the fitted events (e.g. few divested mergers have ΔHHI < 100); otherwise it is skipped
  okev <- fits[[1]]$events[status == "ok"]
  keep <- vapply(v$cuts, function(sp) uniqueN(okev[[sp$group]]) == 2L && min(table(okev[[sp$group]])) >= 2L, TRUE)
  for (cn in names(v$cuts)[!keep]) message(sprintf("%s: cut %s skipped, levels among fitted events: %s", vn, cn,
                                                    paste(names(table(okev[[v$cuts[[cn]]$group]])), table(okev[[v$cuts[[cn]]$group]]), collapse = ", ")))
  cuts <- if (any(keep)) v$cuts[keep] else list(att = NULL)
  res <- par_map(O$name, function(nm) lapply(cuts, function(sp) if (is.null(sp)) estimate_att(fits[[nm]]) else estimate_cut(fits[[nm]], sp)), CORES)
  names(res) <- O$name
  tag <- function(nm, cn, d) cbind(data.table(outcome = nm, cut = cn), d)
  grab <- function(part) rbindlist(lapply(O$name, function(nm) rbindlist(lapply(names(cuts), function(cn) tag(nm, cn, res[[nm]][[cn]][[part]])), fill = TRUE)), fill = TRUE)
  att <- grab("att"); att[O, label := i.label, on = .(outcome = name)]; setcolorder(att, c("outcome", "label", "cut"))
  fwrite(att, file.path(OUT, "att_table.csv")); fwrite(grab("paths"), file.path(OUT, "paths.csv")); fwrite(grab("pretest"), file.path(OUT, "pretests.csv"))
  gcol <- if (length(v$groups)) names(v$groups) else character()
  fwrite(rbindlist(lapply(O$name, function(nm) cbind(outcome = nm, fits[[nm]]$events[status == "ok", c("cty_event_id", "tau", gcol), with = FALSE]))),
         file.path(OUT, "event_effects.csv"))
  # sample: the first outcome's fitted events by T and group, and their donor counts
  key <- read_div_events(c("cty_event_id", "\"T\"", "hhi_delta", "div_matched"))
  ev <- key[copy(fits[[1]]$events), on = "cty_event_id"]
  smp <- ev[status == "ok", .(events = .N, median_donors = as.numeric(median(n_donors_balanced)), median_dhhi = as.numeric(median(hhi_delta)),
                              matched = sum(div_matched, na.rm = TRUE)), keyby = c("T", gcol)]
  fwrite(smp, file.path(OUT, "sample.csv"))
  fwrite(ev[, .N, by = status][order(-N)], file.path(OUT, "event_status.csv"))
  # figures
  for (nm in O$name) for (cn in names(cuts)) {
    sp <- cuts[[cn]]; r <- res[[nm]][[cn]]
    if (is.null(sp)) {
      d <- r$paths[, .(series = factor("Divested merger vs non-divested merger"), event_time, estimate, se = se_base)]
      cols <- setNames(OKABE_ITO[["blue"]], levels(d$series)); by <- ""; cap <- sprintf("Events: %d.", r$att$n_events[1])
    } else {
      d <- r$paths[level != "all", .(series = factor(sp$labels[level], levels = sp$labels), event_time, estimate, se = se_base)]
      cols <- setNames(c(OKABE_ITO[["vermillion"]], OKABE_ITO[["blue"]]), sp$labels); by <- paste(", by", sp$by)
      cap <- sprintf("Events: %s %d, %s %d.", sp$labels[["FALSE"]], r$n[["FALSE"]], sp$labels[["TRUE"]], r$n[["TRUE"]])
    }
    p <- plot_paths(d, cols, sprintf("Effect of mergers on %s%s", O[name == nm, title], by), YLAB[[O[name == nm, unit]]],
                    paste(cap, "Bars: 95% CIs, stacked regression clustered by event; h = -1 is the reference year."))
    save_png(p, file.path(OUT, "figures", sprintf("%s%s.png", nm, if (is.null(sp)) "" else paste0("_", sp$group))))
  }
  # summary
  md <- c(sprintf("# Divestiture SDID, build %s, variant %s%s", TAG, vn, suffix), "", v$label, "",
          "Average effect over h = 0..3; cells: estimate, stars from the baseline SE / county-clustered SE, (baseline SE).", "")
  for (cn in names(cuts)) {
    w <- att[cut == cn, .(label, statistic, cell = sprintf("%.4f%s/%s (%.4f)", estimate, stars(p_base), stars(p_cty), se_base))]
    if (!is.null(cuts[[cn]])) w[, statistic := factor(statistic, levels = split_stats(cuts[[cn]]))]
    md <- c(md, sprintf("## %s", if (is.null(cuts[[cn]])) "ATT" else paste("Events split by", cuts[[cn]]$by)), "",
            capture.output(print(knitr::kable(dcast(w, label ~ statistic, value.var = "cell")[match(O$label, label)], format = "pipe"))), "")
  }
  writeLines(md, file.path(OUT, "SUMMARY.md"))
  message("Wrote ", OUT)
}
