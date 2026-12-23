# =============================================================================
# 22_branch_fit.R
#
# Question (b): how divested branches do after the sale, for two outcomes (open: survival; log_dep: log deposits, the intensive
# margin among branches open throughout the window) and three horizons (h = 0..3, 0..5, 0..10), from 21_branch_events.R.
#   source code/env.sh; Rscript code/22_branch_fit.R            (compute node: code/run_all.sh -s "srun ..." branch_fit)
#   retained  stacked event-study regression on stack_retained (fixest): y ~ sum_k D_k | cell x branch + cell x year, D_k =
#             1[h = k] x divested for k in -3..H except -1; cells (order x county x year_post) with h = 0..H inside the panel;
#             ATT = the mean of D_0..D_H (delta-method SE, t with the clusters' df); pretest = D_-3 = D_-2 = 0.
#   matched   branch_entry's stacked SDID (sdid_stack_weights, weights fit on the outcome, at least 5 donors, full post window,
#             equal event weights, the solver cap of R/spec.R) on stack_matched, whose donors are already the branch-level
#             donor rule of 21; ATT, paths and pretest from sdid_stack_estimate().
# SEs: baseline two-way clustered by order and branch (a donor or control branch serves events of several orders); robustness
#   clustered by year_post. open: every unit is open in h = -3..-1, so its pretests are NA and its SDID weights are flat (an
#   equal-weight DiD over the donor pool).
# log_dep: units open with positive deposits in every year of h = -3..H (survivors); a branch that closes leaves the fit.
# Every read goes through DuckDB and OMP_NUM_THREADS is 1 (env.sh): the SDID weights fork workers.
# Outputs: output/branches/<tag>/{retained,matched}/att_table.csv, paths.csv, pretests.csv, figures/<outcome>_h<H>.png, SUMMARY.md
# =============================================================================
SDID <- Sys.getenv("SDID"); DIV_REPO <- Sys.getenv("DIV_REPO"); if (!nzchar(SDID) || !nzchar(DIV_REPO)) stop("source code/env.sh first")
source(file.path(SDID, "config.R"))
for (f in c("sdid_event.R", "sdid_stack_weights.R", "sdid_stack_inference.R", "sdid_stack_estimate.R", "spec.R")) source(file.path(SDID, "R", f))
Sys.setenv(SDID_CPP_FILE = file.path(SDID, "R", "sdid_fw.cpp"))
suppressMessages({library(duckdb); library(fixest)})
FIT_CODE <- c(file.path(SDID, "R", c("sdid_event.R", "sdid_stack_weights.R", "sdid_fw.cpp")), file.path(DIV_REPO, "code", "22_branch_fit.R"))
BDIR <- file.path(DIV_REPO, "data", "branches"); OUT <- file.path(DIV_REPO, "output", "branches", TAG)
HORIZONS <- c(3L, 5L, 10L); PRE <- -3:-1
OUTS <- list(open = list(label = "Open (survival)", ylab = "Probability points"), log_dep = list(label = "Log branch deposits", ylab = "Log points"))
odir <- function(...) { d <- file.path(OUT, ...); dir.create(d, recursive = TRUE, showWarnings = FALSE); d }
duck_read <- function(path, where = NULL) {
  con <- duck_connect(); on.exit(dbDisconnect(con, shutdown = TRUE))
  setDT(dbGetQuery(con, sprintf("SELECT * FROM read_parquet('%s')%s", path, if (is.null(where)) "" else paste(" WHERE", where))))
}
YMAX <- local({ con <- duck_connect(); on.exit(dbDisconnect(con, shutdown = TRUE))
  as.integer(dbGetQuery(con, sprintf("SELECT max(year) AS y FROM read_parquet('%s')", file.path(BDIR, "stack_matched.parquet")))$y) })   # the panel end
# survivors for log_dep: units open in every year of h = -3..H
survivors <- function(d, H) d[(year - merger_year) %between% c(-3L, H), .(ok = all(open == 1L) & .N == H + 4L), by = .(cty_event_id, fips)][ok == TRUE, .(cty_event_id, fips)]

# ---- matched: SDID --------------------------------------------------------------------------------------------------------
sm_path <- file.path(BDIR, "stack_matched.parquet")
ev <- duck_read(file.path(BDIR, "events.parquet"))
edata <- ev[, .(cty_event_id = event_id, order_cl = order_key, ypost_cl = year_post)]
# SEs: baseline two-way by order and branch (a donor branch serves several events, of several orders, in its year); robustness by
# year_post. open is 1 in every pre year by construction, so its pre-period tests are not informative (NA) and its SDID weights
# are flat (an equal-weight DiD over the donor pool)
SE_B <- list(base = ~order_cl + fips, year = ~ypost_cl)
na_pretest <- function(nm, x) if (nm == "open") x[, `:=`(stat_F = NA_real_, p_value = NA_real_)][] else x
sm_ll <- duck_read(sm_path)
res_m <- list()
for (nm in names(OUTS)) for (H in HORIZONS) {
  st <- sm_ll[(year - merger_year) %between% c(-3L, H)]
  if (nm == "log_dep") st <- st[survivors(st, H), on = .(cty_event_id, fips)]
  st <- st[, c("cty_event_id", "fips", "year", "merger_year", "treated", nm), with = FALSE]
  fit <- sdid_cached_fit(sprintf("branch_matched_%s_h%d", nm, H), sdid_stack_weights(
    st, outcome = nm, weight_outcome = nm, pre_years = PRE, post_years = 0:H, require_full_post = TRUE,
    min_donors = SPEC$min_donors, drop_small_events = TRUE, synthdid_args = list(max.iter = SPEC$max_iter), engine = "cpp", mc_cores = CORES),
    cache_dir = CACHE_DIR, files = FIT_CODE)
  est <- lapply(SE_B, function(cl) sdid_quiet_post(sdid_stack_estimate(fit, cluster = cl, event_data = edata, verbose = FALSE)))
  b <- est$base
  res_m[[paste(nm, H)]] <- list(
    att = cbind(data.table(outcome = nm, H = H), b$att[, .(estimate, se_base = se, p_base = p_value, n_events)],
                est$year$att[, .(se_year = se, p_year = p_value)],
                n_donors_median = as.numeric(fit$events[status == "ok", median(n_donors_balanced)])),
    paths = cbind(data.table(outcome = nm, H = H), merge(b$path[, .(event_time, estimate, se_base = se)], est$year$path[, .(event_time, se_year = se)], by = "event_time")),
    pretest = na_pretest(nm, cbind(data.table(outcome = nm, H = H), b$pretest)),
    status = cbind(data.table(outcome = nm, H = H), fit$events[, .N, by = status]))
  message(sprintf("matched %s h0..%d: ATT %.4f (SE %.4f), %d events", nm, H, b$att$estimate, b$att$se, b$att$n_events))
}
rm(sm_ll); gc(verbose = FALSE)

# ---- retained: stacked event-study regression -----------------------------------------------------------------------------
sr <- duck_read(file.path(BDIR, "stack_retained.parquet"))
res_r <- list()
for (nm in names(OUTS)) for (H in HORIZONS) {
  d <- sr[(year - merger_year) %between% c(-3L, H) & merger_year + H <= YMAX]
  if (nm == "log_dep") d <- d[survivors(d, H), on = .(cty_event_id, fips)]
  d[, h := year - merger_year]
  ks <- setdiff(-3:H, -1L); dn <- sprintf("D_%s", sub("-", "m", ks))
  for (i in seq_along(ks)) set(d, j = dn[i], value = as.numeric(d$h == ks[i] & d$treated))
  # cells need a divested and a retained branch
  keep <- d[, .(nt = uniqueN(fips[treated]), nc = uniqueN(fips[!treated])), by = cty_event_id][nt > 0 & nc > 0, cty_event_id]
  d <- d[cty_event_id %in% keep]
  # baseline: two-way by order and branch (a control branch can sit in cells of several orders); robustness: by year_post
  m <- feols(as.formula(sprintf("%s ~ %s | cty_event_id^fips + cty_event_id^year", nm, paste(dn, collapse = " + "))), data = d, cluster = ~order_key + fips)
  my <- summary(m, cluster = ~merger_year)
  b <- coef(m); post <- dn[ks >= 0]; w <- setNames(rep(0, length(b)), names(b)); w[post] <- 1 / length(post)
  att <- sum(w * b)
  dm <- function(mm) { V <- vcov(mm); se <- sqrt(drop(t(w) %*% V %*% w)); list(se = se, p = 2 * pt(-abs(att / se), df = fixest::degrees_freedom(mm, "t")), sd = sqrt(diag(V))[dn]) }
  r0 <- dm(m); ry <- dm(my)
  wt <- wald(m, keep = "^D_m", print = FALSE)
  res_r[[paste(nm, H)]] <- list(
    att = data.table(outcome = nm, H = H, estimate = att, se_base = r0$se, p_base = r0$p, se_year = ry$se, p_year = ry$p,
                     n_cells = uniqueN(d$cty_event_id), n_divested = d[treated == TRUE, uniqueN(paste(cty_event_id, fips))],
                     n_retained = d[treated == FALSE, uniqueN(paste(cty_event_id, fips))], n_orders = uniqueN(d$order_key)),
    paths = data.table(outcome = nm, H = H, event_time = c(ks, -1L), estimate = c(b[dn], 0), se_base = c(r0$sd, 0), se_year = c(ry$sd, 0))[order(event_time)],
    pretest = na_pretest(nm, data.table(outcome = nm, H = H, test = "D_-3 = D_-2 = 0", stat_F = wt$stat, p_value = wt$p)))
  message(sprintf("retained %s h0..%d: ATT %.4f (SE %.4f), %d cells", nm, H, att, r0$se, uniqueN(d$cty_event_id)))
}

# ---- outputs --------------------------------------------------------------------------------------------------------------
write_set <- function(res, dir, title, se_cols) {
  D <- odir(dir); grab <- function(p) rbindlist(lapply(res, `[[`, p), fill = TRUE)
  att <- grab("att"); fwrite(att, file.path(D, "att_table.csv")); fwrite(grab("paths"), file.path(D, "paths.csv")); fwrite(grab("pretest"), file.path(D, "pretests.csv"))
  if (!is.null(res[[1]]$status)) fwrite(grab("status"), file.path(D, "event_status.csv"))
  for (nm in names(OUTS)) for (H in HORIZONS) {
    p <- res[[paste(nm, H)]]$paths
    pd <- p[, .(series = factor(title), event_time, estimate, se = se_base)]
    g <- plot_paths(pd, setNames(OKABE_ITO[["blue"]], title), sprintf("%s, divested branches, h = 0..%d", OUTS[[nm]]$label, H), OUTS[[nm]]$ylab,
                    "Bars: 95% CIs, SEs clustered by order and branch; h = -1 (the last year with the seller) is the reference year.")
    save_png(g, file.path(odir(dir, "figures"), sprintf("%s_h%d.png", nm, H)))
  }
  md <- c(sprintf("# Divested branches, build %s: %s", TAG, title), "",
          "Average effect over h = 0..H; estimate, stars from the baseline SE (two-way clustered by order and branch) / the SE clustered by year_post, (baseline SE).",
          "open: every unit is open in h = -3..-1, so its pre-period tests are not informative (NA)", if (dir == "matched") " and its SDID weights are flat (an equal-weight DiD over the donor pool)", ".", "",
          capture.output(print(knitr::kable(att[, .(outcome, H, cell = sprintf("%.4f%s/%s (%.4f)", estimate, stars(p_base), stars(p_year), se_base),
                                                    n = if ("n_events" %in% names(att)) n_events else n_divested)], format = "pipe"))))
  writeLines(md, file.path(D, "SUMMARY.md"))
}
write_set(res_m, "matched", "Divested vs matched untouched branches")
write_set(res_r, "retained", "Divested vs retained branches")
message("Wrote ", OUT)
