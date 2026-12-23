# =============================================================================
# 30_packet.R
#
# The results packet (LaTeX source and PDF) of a build, assembled from the result files of 10_fit.R and 22_branch_fit.R and the
# build logs (no estimation; baseline SEs only). Modelled on branch_entry's sdid/run/30_packet.R and reusing its helpers
# (config.R, R/fits.R's outcome registry). Needs pdflatex.
#   source code/env.sh; Rscript code/30_packet.R
# Output in output/packet/<tag>/: packet.tex, packet.pdf, tables/, figures/, SOURCES.csv
# Not included: branch_entry's "controls" tables and covariate waterfalls (they condition on merger characteristics incl.
# concentration, which this project does not do).
# =============================================================================
SDID <- Sys.getenv("SDID"); DIV_REPO <- Sys.getenv("DIV_REPO")
if (!nzchar(SDID) || !nzchar(DIV_REPO)) stop("source code/env.sh first")
source(file.path(SDID, "config.R")); source(file.path(SDID, "R", "fits.R"))     # fits.R: the outcome registry (no fitting happens)
suppressMessages(library(ggplot2))
PK <- file.path(DIV_REPO, "output", "packet", TAG)
for (d in c("tables", "figures")) dir.create(file.path(PK, d), showWarnings = FALSE, recursive = TRUE)
unlink(list.files(file.path(PK, c("tables", "figures")), full.names = TRUE))
OA <- file.path(DIV_REPO, "output", "sdid", TAG, "A_all"); OB <- file.path(DIV_REPO, "output", "sdid", TAG, "B_refmerger")
OBR <- file.path(DIV_REPO, "output", "branches", TAG); DLOG <- din("logs")
rel <- function(p) sub(paste0("^", DIV_REPO, "/"), "", p)

src <- list(); body <- character()
reg <- function(kind, name, source) { if (paste0(kind, "/", name) %in% vapply(src, `[`, "", 1)) stop("duplicate ", name); src[[length(src) + 1]] <<- c(paste0(kind, "/", name), source); paste0(kind, "/", name) }
fig <- function(name, path, cap, w = "0.78") {          # an existing png, copied into the packet
  if (!file.exists(path)) stop("missing: ", path)
  f <- reg("figures", name, rel(path)); stopifnot(file.copy(path, file.path(PK, f), overwrite = TRUE))
  body <<- c(body, "\\begin{figure}[H]", "\\centering", sprintf("\\includegraphics[width=%s\\textwidth]{%s}", w, f), sprintf("\\caption{%s}", cap), "\\end{figure}")
}
fig_gen <- function(p, name, source, cap, w = "0.78", height = 5) {     # a figure drawn here from result files
  f <- reg("figures", name, source); save_png(p, file.path(PK, f), height = height)
  body <<- c(body, "\\begin{figure}[H]", "\\centering", sprintf("\\includegraphics[width=%s\\textwidth]{%s}", w, f), sprintf("\\caption{%s}", cap), "\\end{figure}")
}
tab <- function(name, lines, source) { f <- reg("tables", name, source); writeLines(lines, file.path(PK, f)); body <<- c(body, sprintf("\\input{%s}", f)) }
txt <- function(...) body <<- c(body, ...)
cp <- function() body <<- c(body, "\\clearpage")
rd <- function(path) { if (!file.exists(path)) stop("missing: ", path); fread(path) }

# ---- inputs -----------------------------------------------------------------------------------------------------------------
attA <- rd(file.path(OA, "att_table.csv")); attB <- rd(file.path(OB, "att_table.csv"))
pathB <- rd(file.path(OB, "paths.csv")); preA <- rd(file.path(OA, "pretests.csv")); preB <- rd(file.path(OB, "pretests.csv"))
smpA <- rd(file.path(OA, "sample.csv")); effA <- rd(file.path(OA, "event_effects.csv"))
bm <- rd(file.path(OBR, "matched", "att_table.csv")); br <- rd(file.path(OBR, "retained", "att_table.csv"))
bmp <- rd(file.path(OBR, "matched", "pretests.csv")); brp <- rd(file.path(OBR, "retained", "pretests.csv"))
snap <- jsonlite::fromJSON(file.path(DIV_REPO, "data", "divestitures_snapshot.json"))
log02 <- readLines(file.path(DLOG, "02_refmerger.txt")); log21 <- readLines(file.path(DIV_REPO, "data", "branches", "21_branch_events.txt"))
log04 <- readLines(file.path(DLOG, "04_stack.txt"))
stopifnot(setequal(attA$outcome, OUTCOMES$name), setequal(attB$outcome, OUTCOMES$name))

TOP <- "ATT (all events)"; S_NO <- "Mean, no divestiture"; S_DV <- "Mean, divestiture"; S_DF <- "Difference, divestiture minus no divestiture"
g1 <- function(d, oc, ct, st) { x <- d[outcome == oc & cut == ct & statistic == st]; stopifnot(nrow(x) == 1L); x }
digs <- function(oc) if (oc == "hhi") 1L else 4L
cell <- function(x, oc) sprintf("%s%s (%s)", fmt(x$estimate, digs(oc)), if (nzchar(stars(x$p_base))) sprintf("$^{%s}$", stars(x$p_base)) else "", fmt(x$se_base, digs(oc)))
c1 <- function(x, oc) sprintf("%s%s", fmt(x$estimate, digs(oc)), if (nzchar(stars(x$p_base))) sprintf("$^{%s}$", stars(x$p_base)) else "")
c2 <- function(x, oc) sprintf("(%s)", fmt(x$se_base, digs(oc)))
pf <- function(p) if (length(p) != 1L || is.na(p)) "n/a" else sprintf("%.3f", p)
nA <- c(all = g1(attA, "hhi", "div", TOP)$n_events, no = g1(attA, "hhi", "div", S_NO)$n_events, dv = g1(attA, "hhi", "div", S_DV)$n_events)
nB <- g1(attB, "hhi", "dhhi", TOP)$n_events
stopifnot(nA[["no"]] + nA[["dv"]] == nA[["all"]])

# groups: the outcomes of branch_entry's packet sections 2-5 (event-study lists), every outcome of the registry once
cap_bank <- c(n_entrants_true = "True entrants per county-year", n_strong_dpbcost_bp = "Strong entrants per county-year (vs the strongest merging party)",
  n_exit_true = "True exits per county-year", n_exit_strong = "Strong exits per county-year (vs the strongest merging party)",
  n_entry_acq = "Entries by acquisition per county-year", n_exit_acq = "Exits by acquisition per county-year (h = 0 includes the merger's own target)",
  n_churn_true = "True churn (true entries + true exits) per county-year", net_entry_true = "Net true entry (true entries $-$ true exits) per county-year",
  log_rate_avg = "Log mean deposit rate", log_rate_dw = "Log deposit-weighted rate",
  log_rate_rivals_avg = "Log of the rivals' mean deposit rate (banks other than the merging parties and their successors)", log_rate_rivals_dw = "Log of the rivals' deposit-weighted rate",
  log_inside_share = "Log inside share", log_dep_income = "Log of county deposits / personal income (equal to log inside share up to a county constant)", log_deposits_cty = "Log county deposits",
  hhi = "HHI", Nbanks = "Number of banks", log_branches_cty = "Log total branches in the county",
  logdist_hq_avg = "Mean log distance to the bank's headquarters", out_mkt_hq_avg = "Share of banks with an out-of-market headquarters",
  logn_markets_avg = "Mean log markets per bank", log_branches_per_bank = "Log branches per bank", log_deposits_per_bank = "Log deposits per bank",
  trust_avg = "Share of banks offering trust services", log_dpst_per_branch_avg = "Log of mean deposits per branch", log_nie_per_dpst_avg = "Log of mean non-interest expense per deposit",
  log_inc_per_dpst_avg = "Log of mean income per deposit", log_dpst_margin_avg = "Log of mean deposit margin")
capof <- function(oc) if (!is.na(cap_bank[oc])) cap_bank[[oc]] else sprintf("%s (probability per county-year)", OUTCOMES[name == oc, label])
GROUPS_ <- list(
  entry = list(title = "Entry, exit and acquisition activity", intro = NULL,
               oc = c("n_entrants_true", "any_entry_true", "n_strong_dpbcost_bp", "any_strong_dpbcost_bp", "n_exit_true", "any_exit_true", "n_exit_strong", "any_exit_strong",
                      "n_entry_acq", "any_entry_acq", "n_exit_acq", "any_exit_acq", "n_churn_true", "any_churn_true", "net_entry_true")),
  price = list(title = "Deposit rates and quantities", intro = NULL,
               oc = c("log_rate_avg", "log_rate_dw", "log_rate_rivals_avg", "log_rate_rivals_dw", "log_inside_share", "log_dep_income", "log_deposits_cty")),
  struct = list(title = "Market structure", intro = NULL, oc = c("hhi", "Nbanks", "log_branches_cty")),
  chars = list(title = "Characteristics and productivity of the banks serving the market",
               intro = "County averages over the banks present, so the effects combine changes within banks and changes in which banks serve the market.",
               oc = c("logdist_hq_avg", "out_mkt_hq_avg", "logn_markets_avg", "log_branches_per_bank", "log_deposits_per_bank", "trust_avg",
                      "log_dpst_per_branch_avg", "log_nie_per_dpst_avg", "log_inc_per_dpst_avg", "log_dpst_margin_avg")))
stopifnot(setequal(unlist(lapply(GROUPS_, `[[`, "oc")), OUTCOMES$name), !anyDuplicated(unlist(lapply(GROUPS_, `[[`, "oc"))))
lab <- function(oc) OUTCOMES[name == oc, label]
NOTE_SE <- "Average effect over $h = 0,\\ldots,3$; SE clustered by event (the stacked regression's baseline SE) in parentheses. $^{*}p<0.10$, $^{**}p<0.05$, $^{***}p<0.01$."

# ---- tables ----------------------------------------------------------------------------------------------------------------
summary_table <- function() {
  rows <- character()
  for (gn in names(GROUPS_)) {
    rows <- c(rows, sprintf("\\multicolumn{5}{l}{\\textit{%s}} \\\\", GROUPS_[[gn]]$title))
    for (oc in GROUPS_[[gn]]$oc)
      rows <- c(rows, sprintf("\\quad %s & %s \\\\", lab(oc), paste(cell(g1(attA, oc, "div", S_NO), oc), cell(g1(attA, oc, "div", S_DV), oc), cell(g1(attA, oc, "div", S_DF), oc), cell(g1(attB, oc, "dhhi", TOP), oc), sep = " & ")))
    rows <- c(rows, "\\addlinespace[2pt]")
  }
  c("\\begin{table}[H]", "\\centering", "\\begin{threeparttable}", "\\caption{Question (a): effects of mergers with and without a board-ordered divestiture (stacked SDID)}",
    "\\scriptsize", "\\setlength{\\tabcolsep}{3pt}", "\\begin{tabular}{lrrrr}", "\\toprule",
    " & \\multicolumn{3}{c}{Design A: all events, branch\\_entry donors} & Design B: divested events, \\\\",
    " & No divestiture & Divestiture & Difference & non-divested mergers as donors \\\\",
    " & mean & mean & (div.\\ $-$ no div.) & ATT \\\\", "\\midrule", rows, "\\bottomrule",
    sprintf("\\multicolumn{5}{l}{Events: design A %d (no divestiture %d, divestiture %d); design B %d.} \\\\", nA[["all"]], nA[["no"]], nA[["dv"]], nB), "\\end{tabular}",
    "\\begin{tablenotes}[flushleft]", "\\scriptsize", paste0("\\item \\textit{Notes:} ", NOTE_SE, " Design A: group means and their difference among all overlap events, against branch\\_entry's donors; design B: the effect on divested events relative to non-divested merger counties of the same $T$."),
    "\\end{tablenotes}", "\\end{threeparttable}", "\\end{table}")
}
group_table <- function(gn) {
  g <- GROUPS_[[gn]]; rows <- character()
  pa <- function(oc, lv) pf(preA[outcome == oc & cut == "div" & level == lv, p_value]); pb <- function(oc, lv) pf(preB[outcome == oc & cut == "dhhi" & level == lv, p_value])
  for (oc in g$oc) {
    x <- list(g1(attA, oc, "div", S_NO), g1(attA, oc, "div", S_DV), g1(attA, oc, "div", S_DF), g1(attB, oc, "dhhi", TOP))
    p <- c(pa(oc, "FALSE"), pa(oc, "TRUE"), pb(oc, "FALSE"), pb(oc, "TRUE"))
    rows <- c(rows, sprintf("%s & %s & %s \\\\", lab(oc), paste(vapply(x, c1, "", oc = oc), collapse = " & "), paste(p, collapse = " & ")),
              sprintf(" & %s & \\multicolumn{4}{c}{} \\\\[2pt]", paste(vapply(x, c2, "", oc = oc), collapse = " & ")))
  }
  c("\\begin{table}[H]", "\\centering", "\\begin{threeparttable}", sprintf("\\caption{%s: estimates and pre-trend tests}", g$title), "\\scriptsize", "\\setlength{\\tabcolsep}{3pt}",
    "\\begin{tabular}{lrrrrcccc}", "\\toprule",
    " & \\multicolumn{3}{c}{Design A} & Design B & \\multicolumn{2}{c}{Pre-trend $p$, design A} & \\multicolumn{2}{c}{Pre-trend $p$, design B} \\\\",
    "\\cmidrule(lr){2-4} \\cmidrule(lr){6-7} \\cmidrule(lr){8-9}",
    " & No div. & Div. & Difference & ATT & No div. & Div. & $\\Delta$HHI$<$100 & $\\Delta$HHI$\\geq$100 \\\\", "\\midrule", rows, "\\bottomrule", "\\end{tabular}",
    "\\begin{tablenotes}[flushleft]", "\\scriptsize",
    paste0("\\item \\textit{Notes:} ", NOTE_SE, " Design A columns: mean effect without / with a divestiture and their difference. Pre-trend $p$: $F$-test that the pre-period coefficients ($h=-3,-2$ relative to $h=-1$) are jointly zero, by group of events. Design B has no all-events pre-test in the files; its tests are by $\\Delta$HHI$<$100 / $\\geq$100 among the divested events."),
    "\\end{tablenotes}", "\\end{threeparttable}", "\\end{table}")
}
cuts_table <- function(ocs) {
  rows <- character()
  for (oc in ocs) for (ct in c("dhhi", "entry")) {
    st <- if (ct == "dhhi") c("Mean, dHHI < 100", "Mean, dHHI >= 100", "Difference, dHHI >= 100 minus dHHI < 100") else c("Mean, no entry", "Mean, entry", "Difference, entry minus no entry")
    xa <- lapply(st, function(s) attA[outcome == oc & cut == ct & statistic == s]); xb <- lapply(st, function(s) attB[outcome == oc & cut == ct & statistic == s])
    if (any(vapply(c(xa, xb), nrow, 1L) != 1L)) { stat <- unique(attA[outcome == oc & cut == ct, statistic]); stop("statistic names: ", paste(stat, collapse = " | ")) }
    rows <- c(rows, sprintf("%s & %s & %s \\\\", if (ct == "dhhi") lab(oc) else "", if (ct == "dhhi") "$\\Delta$HHI" else "True entry", paste(vapply(c(xa, xb), c1, "", oc = oc), collapse = " & ")),
              sprintf(" & & %s \\\\[2pt]", paste(vapply(c(xa, xb), c2, "", oc = oc), collapse = " & ")))
  }
  c("\\begin{table}[H]", "\\centering", "\\begin{threeparttable}", "\\caption{branch\\_entry's cuts: group means and differences}", "\\scriptsize", "\\setlength{\\tabcolsep}{3pt}",
    "\\begin{tabular}{llrrrrrr}", "\\toprule", " & & \\multicolumn{3}{c}{Design A (all events)} & \\multicolumn{3}{c}{Design B (divested events)} \\\\", "\\cmidrule(lr){3-5} \\cmidrule(lr){6-8}",
    " & Cut & Low / no entry & High / entry & Difference & Low / no entry & High / entry & Difference \\\\", "\\midrule", rows, "\\bottomrule", "\\end{tabular}",
    "\\begin{tablenotes}[flushleft]", "\\scriptsize",
    paste0("\\item \\textit{Notes:} ", NOTE_SE, " Cuts: $\\Delta$HHI $\\geq$ 100 (high) vs $<$ 100 (low); true entry at $h=0,1$ vs none. Difference = high (entry) minus low (no entry). The entry cut is measured after the merger."),
    "\\end{tablenotes}", "\\end{threeparttable}", "\\end{table}")
}

# ---- figures ---------------------------------------------------------------------------------------------------------------
pairfigs <- function(items) for (i in seq_along(items)) { it <- items[[i]]; it$f(); if (i %% 2 == 0 || i == length(items)) cp() }
figsA <- function(oc, sfx, cap) list(f = function() fig(sprintf("A_%s_%s.png", oc, sfx), file.path(OA, "figures", sprintf("%s_%s.png", oc, sfx)), cap))
figsB <- function(oc) list(f = function() {
  d <- pathB[outcome == oc & cut == "dhhi" & level == "all", .(series = factor("Divested merger vs non-divested merger"), event_time, estimate, se = se_base)]
  stopifnot(nrow(d) > 0)
  O <- OUTCOMES[name == oc]
  p <- plot_paths(d, setNames(OKABE_ITO[["blue"]], levels(d$series)), sprintf("Effect of mergers on %s, design B", O$title), YLAB[[O$unit]],
                  sprintf("Events: %d. Bars: 95%% CIs, stacked regression clustered by event; h = -1 is the reference year.", nB))
  fig_gen(p, sprintf("B_%s_all.png", oc), paste0(rel(file.path(OB, "paths.csv")), " (cut dhhi, level all), drawn here"), paste0(capof(oc), ": design B, divested vs non-divested mergers"))
})

# ---- front matter inputs ----------------------------------------------------------------------------------------------------
num <- function(re, lines, i = 1L) { m <- regmatches(lines, regexec(re, lines)); m <- m[lengths(m) > 0]; stopifnot(length(m) >= 1); as.integer(gsub(",", "", m[[1]][i + 1L])) }
L <- list(ev = num("^events: ([0-9]+),", log02), div_ev = num("divested \\(h = 0, 1\\) ([0-9]+);", log02), nondiv = num("non-divested ([0-9]+),", log02),
          unit = num("with a unit found at h = 0, 1 in the units file ([0-9]+);", log02), matched = num("matched to an order of the event's parties ([0-9]+)", log02),
          cy = num("divestiture county-years with year in the h = 0, 1 range of the event years: ([0-9]+),", log02), cy_on = num("on an overlap event of the stack ([0-9]+)", log02),
          cy_all = num("divestiture county-years: ([0-9]+)", log04))
L$cy_pct <- regmatches(log02, regexec("on an overlap event of the stack [0-9]+ \\(([0-9]+%)", log02)) |> (\(m) m[lengths(m) > 0][[1]][2])()
surv_line <- grep("^divested branches open at h = 0 / 3 / 5 / 10", log21, value = TRUE); stopifnot(length(surv_line) == 1)
sv <- regmatches(surv_line, gregexpr("[0-9]+ of [0-9]+", surv_line))[[1]]; stopifnot(length(sv) == 4)
n21 <- function(re) num(re, log21)
B_ev <- nrow(arrow::read_parquet(file.path(DIV_REPO, "data", "branches", "events.parquet"), col_select = "event_id"))   # after every drop of 21
B_pre <- n21("owned by a party at h = -1: ([0-9]+)"); B_same <- n21("same top-holder at h = 0 as at h = -1: ([0-9]+)")
B_resold <- n21("later sales dropped \\(within 3 years of the earlier one\\): ([0-9]+)"); B_units <- n21("divested units: ([0-9]+);"); B_u2 <- n21("with branch_id and year_post: ([0-9]+);"); B_u3 <- n21("year_post >= 1998: ([0-9]+)"); B_cells <- n21("comparison 1: ([0-9]+) cells"); B_cdiv <- n21("cells \\(order x county x year_post\\) with ([0-9]+) divested branches")
snap_md5 <- c(snap$outputs$divestitures_board_order$md5_sorted, snap$outputs$divested_units$md5_sorted)

# =============================================================================================================================
# body
# =============================================================================================================================
txt("\\section{Summary of question (a)}",
    "Mean effect of a merger on every outcome for events with and without a board-ordered divestiture (design A), and the effect on divested events relative to non-divested mergers (design B).")
tab("summary_a.tex", summary_table(), paste(rel(file.path(OA, "att_table.csv")), rel(file.path(OB, "att_table.csv")), sep = "; ")); cp()

sec <- 1L
for (gn in names(GROUPS_)) {
  g <- GROUPS_[[gn]]; sec <- sec + 1L
  txt(sprintf("\\section{%s}", g$title), g$intro, "\\subsection{Event studies by board-ordered divestiture}")
  pairfigs(lapply(g$oc, function(oc) figsA(oc, "divested", paste0(capof(oc), ", by board-ordered divestiture"))))
  txt("\\subsection{Design B: divested mergers vs non-divested mergers}")
  pairfigs(lapply(g$oc, figsB))
  txt("\\subsection{Estimates and pre-trend tests}")
  tab(sprintf("group_%s.tex", gn), group_table(gn), paste(rel(file.path(OA, "att_table.csv")), rel(file.path(OB, "att_table.csv")), rel(file.path(OA, "pretests.csv")), rel(file.path(OB, "pretests.csv")), sep = "; ")); cp()
}

# ---- 6. branch_entry's cuts ---------------------------------------------------------------------------------------------------
CUTOC <- c("hhi", "Nbanks", "log_rate_avg", "log_inside_share", "n_entrants_true")
txt("\\section{Branch\\_entry's cuts}",
    "Appendix-like: the events split by branch\\_entry's two cuts, $\\Delta$HHI $\\geq$ 100 vs $<$ 100 and true entry at $h = 0, 1$ vs none, for design A (all events) and, in the table, design B. The $\\Delta$HHI cut is only partly informative about divestitures here: this project does not compare divested and non-divested mergers at equal concentration.")
tab("cuts.tex", cuts_table(CUTOC), paste(rel(file.path(OA, "att_table.csv")), rel(file.path(OB, "att_table.csv")), sep = "; ")); cp()
pairfigs(unlist(lapply(CUTOC, function(oc) list(figsA(oc, "high_dhhi", paste0(capof(oc), ", by merger-induced change in HHI (design A)")),
                                                 figsA(oc, "entry", paste0(capof(oc), ", by true entry (design A)")))), recursive = FALSE))

# ---- 7. sample and divestitures -----------------------------------------------------------------------------------------------------
txt("\\section{Sample and divestitures}")
dve <- arrow::read_parquet(din("divested_events.parquet"), col_select = c("cty_event_id", "T", "hhi_delta"))
eh <- merge(effA[outcome == "hhi", .(cty_event_id, divested)], as.data.table(dve), by = "cty_event_id"); stopifnot(nrow(eh) == nA[["all"]])
PER <- list("1997--2001" = 1997:2001, "2002--2006" = 2002:2006, "2007--2011" = 2007:2011, "2012--2016" = 2012:2016, "2017--2022" = 2017:2022)
wmed <- function(x, w) { o <- order(x); x <- x[o]; w <- w[o]; x[which(cumsum(w) >= sum(w) / 2)[1]] }
prow <- function(yrs, nm) { r <- character()
  for (dv in c(FALSE, TRUE)) { e <- eh[T %in% yrs & divested == dv]; s <- smpA[T %in% yrs & divested == dv]; stopifnot(nrow(e) == sum(s$events))
    r <- c(r, sprintf("%s & %s & %d & %s & %s", if (dv) "" else nm, if (dv) "Divestiture" else "No divestiture", nrow(e), if (nrow(e)) sprintf("%.0f", median(e$hhi_delta)) else "--",
                      if (nrow(s)) sprintf("%.0f", wmed(s$median_donors, s$events)) else "--")) }
  paste0(r, " \\\\") }
tab("sample_periods.tex", c("\\begin{table}[H]", "\\centering", "\\begin{threeparttable}", "\\caption{Events by period of the pre-merger year $T$ and board-ordered divestiture (design A)}", "\\footnotesize",
  "\\begin{tabular}{llrrr}", "\\toprule", "Period of $T$ & Group & Events & Median $\\Delta$HHI & Median donors \\\\", "\\midrule",
  unlist(lapply(names(PER), function(nm) c(prow(PER[[nm]], nm), "\\addlinespace[2pt]"))),
  "\\midrule", sprintf("All & & %d & %.0f & %.0f \\\\", nrow(eh), median(eh$hhi_delta), wmed(smpA$median_donors, smpA$events)), "\\bottomrule", "\\end{tabular}",
  "\\begin{tablenotes}[flushleft]", "\\scriptsize",
  paste0("\\item \\textit{Notes:} Fitted events of design A (", nA[["all"]], "; the divested events whose post window runs past the panel are dropped). Median $\\Delta$HHI is exact (from the event file); median donors is the event-weighted median of the medians of the ($T$ $\\times$ cut) cells in the sample file, so approximate for periods spanning several cells. Divested: a board-ordered divestiture at $h = 0, 1$."),
  "\\end{tablenotes}", "\\end{threeparttable}", "\\end{table}"), paste(rel(file.path(OA, "sample.csv")), rel(file.path(OA, "event_effects.csv")), rel(din("divested_events.parquet")), sep = "; "))
tab("linkage.tex", c("\\begin{table}[H]", "\\centering", "\\begin{threeparttable}", "\\caption{Linkage of board-ordered divestitures to merger events}", "\\footnotesize",
  "\\begin{tabular}{lr}", "\\toprule", "Item & Count \\\\", "\\midrule",
  sprintf("Overlap events in the stack (T = 1997--2022) & %d \\\\", L$ev), sprintf("Divested events (divestiture at $h = 0, 1$) & %d \\\\", L$div_ev),
  sprintf("\\quad with a divested unit found at $h = 0, 1$ & %d \\\\", L$unit), sprintf("\\quad matched to an order of the event's own parties & %d (%.0f\\%%) \\\\", L$matched, 100 * L$matched / L$div_ev),
  sprintf("Non-divested events & %d \\\\", L$nondiv), "\\midrule",
  sprintf("Divestiture county-years in the data & %d \\\\", L$cy_all), sprintf("\\quad in the $h = 0, 1$ range of the event years & %d \\\\", L$cy),
  sprintf("\\quad landing on an overlap event of the stack & %d (%s\\%%) \\\\", L$cy_on, sub("%", "", L$cy_pct)), "\\bottomrule", "\\end{tabular}",
  "\\begin{tablenotes}[flushleft]", "\\scriptsize", "\\item \\textit{Notes:} From the build logs (02\\_refmerger, 04\\_stack). Divestiture county-years that do not land on an event have no stack event with that year at $h = 0, 1$ (no SOD overlap of the parties, or the event fails the stack's no-merger-at-$T-1$-and-$T+1$ rule).",
  "\\end{tablenotes}", "\\end{threeparttable}", "\\end{table}"), paste(rel(file.path(DLOG, "02_refmerger.txt")), rel(file.path(DLOG, "04_stack.txt")), sep = "; ")); cp()
txt("Histograms of the event-level effects $\\hat\\tau_e$ (h = 0 to 3) of design A, winsorized at the 0.5th and 99.5th percentiles; solid lines: group means.")
HO <- c(hhi = "the HHI", Nbanks = "the number of banks", log_rate_avg = "the log mean deposit rate", log_inside_share = "the log inside share")
HU <- c(hhi = "HHI points", Nbanks = "banks", log_rate_avg = "log points", log_inside_share = "log points")
COL2 <- c(OKABE_ITO[["vermillion"]], OKABE_ITO[["blue"]]); k <- 0
for (oc in names(HO)) {
  ev <- effA[outcome == oc]; lim <- quantile(ev$tau, c(0.005, 0.995), names = FALSE); ev[, tau_w := pmin(pmax(tau, lim[1]), lim[2])]
  lv <- c("No divestiture", "Board-ordered divestiture"); d <- copy(ev)[, grp := factor(fifelse(divested, lv[2], lv[1]), levels = lv)]
  mm <- d[, .(n = .N, mean = mean(tau), mean_w = mean(tau_w)), keyby = grp]; cols <- setNames(COL2, lv)
  lb <- setNames(sprintf("%s (%d events, mean %.3f)", mm$grp, mm$n, mm$mean), as.character(mm$grp))
  p <- ggplot(d, aes(tau_w, fill = grp, color = grp)) + geom_vline(xintercept = 0, color = INK$baseline, linewidth = 0.5) +
    geom_histogram(aes(y = after_stat(density)), bins = 45, position = "identity", alpha = 0.4, linewidth = 0.25) +
    geom_vline(data = mm, aes(xintercept = mean_w, color = grp), linewidth = 0.8, show.legend = FALSE) +
    scale_fill_manual(values = cols, labels = lb, name = NULL) + scale_color_manual(values = cols, labels = lb, name = NULL) +
    labs(title = paste(strwrap(sprintf("Event-level SDID effects on %s, by board-ordered divestiture", HO[[oc]]), 70), collapse = "\n"),
         x = sprintf("Event-level SDID effect, average over h = 0 to 3 (%s)", HU[[oc]]), y = "Density",
         caption = paste(strwrap(sprintf("Each observation is one merger event's SDID point estimate (%d events); density within each group; solid vertical lines: group means. Winsorized at the 0.5th and 99.5th percentiles (%.3f, %.3f); none dropped.", nrow(ev), lim[1], lim[2]), 150), collapse = "\n")) +
    theme_minimal(base_size = 11) +
    theme(plot.background = element_rect(fill = INK$surface, color = NA), panel.grid.minor = element_blank(), panel.grid.major.x = element_blank(),
          plot.title = element_text(face = "bold"), plot.caption = element_text(color = INK$muted, hjust = 0, size = 7.5), plot.title.position = "plot", plot.caption.position = "plot",
          legend.position = "bottom", legend.direction = "vertical")
  fig_gen(p, sprintf("hist_%s_divested.png", oc), rel(file.path(OA, "event_effects.csv")), sprintf("%s, by board-ordered divestiture", cap_bank[[oc]]), height = 5.4)
  k <- k + 1L; if (k %% 2 == 0) cp()
}
cp()

# ---- 8. question (b) ------------------------------------------------------------------------------------------------------------------
txt("\\section{Question (b): divested branches after the sale}",
    sprintf("Divested branches (events: %d branch $\\times$ year of the sale; log deposits: survivors only) against retained branches of the same orders (comparison 1) and matched untouched branches (comparison 2). Horizons $H = 3, 5, 10$; the effect is the average over $h = 0,\\ldots,H$.", B_ev))
bcell <- function(x, d = 3) sprintf("%s%s (%s)", fmt(x$estimate, d), if (nzchar(stars(x$p_base))) sprintf("$^{%s}$", stars(x$p_base)) else "", fmt(x$se_base, d))
brow <- list()
for (oc in c("open", "log_dep")) for (hh in c(3L, 5L, 10L)) {
  r <- br[outcome == oc & H == hh]; m <- bm[outcome == oc & H == hh]; stopifnot(nrow(r) == 1, nrow(m) == 1)
  pr <- brp[outcome == oc & H == hh, p_value]; pm <- bmp[outcome == oc & H == hh, p_value]
  brow[[length(brow) + 1]] <- sprintf("%s & %d & %s & %d & %d & %d & %s & %s & %d & %d & %s \\\\", if (hh == 3L) c(open = "Open (survival)", log_dep = "Log deposits")[[oc]] else "", hh,
    bcell(r), r$n_divested, r$n_retained, r$n_cells, pf(pr), bcell(m), m$n_events, m$n_donors_median, pf(pm))
}
brow <- unlist(brow); rows_b <- c(brow[1:3], "\\addlinespace", brow[4:6])
tab("branches.tex", c("\\begin{table}[H]", "\\centering", "\\begin{threeparttable}", "\\caption{Question (b): divested branches vs retained and vs matched untouched branches}", "\\scriptsize", "\\setlength{\\tabcolsep}{2.5pt}",
  "\\begin{tabular}{lrlrrrcrrrc}", "\\toprule", " & & \\multicolumn{5}{c}{Comparison 1: retained branches} & \\multicolumn{4}{c}{Comparison 2: matched untouched} \\\\", "\\cmidrule(lr){3-7} \\cmidrule(lr){8-11}",
  "Outcome & $H$ & ATT (SE) & Divested & Retained & Cells & Pre $p$ & ATT (SE) & Events & Donors & Pre $p$ \\\\", "\\midrule", rows_b, "\\bottomrule", "\\end{tabular}",
  "\\begin{tablenotes}[flushleft]", "\\scriptsize",
  "\\item \\textit{Notes:} Average effect over $h = 0,\\ldots,H$ (probability points for survival, log points for deposits); SE two-way clustered by order and branch in parentheses; $^{*}p<0.10$, $^{**}p<0.05$, $^{***}p<0.01$. Retained: stacked event-study regression (cell $\\times$ branch and cell $\\times$ year fixed effects); counts are divested and retained branches and cells (order $\\times$ county $\\times$ year of sale). Matched: stacked SDID; counts are events and the median number of donor branches. Pre $p$: test that the pre-period coefficients ($h=-3,-2$) are jointly zero. For survival the pre-test is n/a: every unit is open in $h=-3,\\ldots,-1$ by construction, so the test is not informative. For survival the matched SDID weights are flat (an equal-weight difference-in-differences over the matched donor pool).",
  "\\end{tablenotes}", "\\end{threeparttable}", "\\end{table}"),
  paste(rel(file.path(OBR, "retained", "att_table.csv")), rel(file.path(OBR, "matched", "att_table.csv")), rel(file.path(OBR, "retained", "pretests.csv")), rel(file.path(OBR, "matched", "pretests.csv")), sep = "; "))
txt(sprintf("Raw survival (from the event build): of the divested branches observed up to the panel end, open at $h = 0 / 3 / 5 / 10$: %s.", paste(sub(" of ", " of ", sv), collapse = " / ")))
cp()
OL <- c(open = "Open (survival)", log_dep = "Log branch deposits"); items <- list()
for (cmp in c("matched", "retained")) for (oc in c("open", "log_dep")) for (H in c(3L, 5L, 10L)) local({ cmp <- cmp; oc <- oc; H <- H
  items[[length(items) + 1]] <<- list(f = function() fig(sprintf("b_%s_%s_h%d.png", cmp, oc, H), file.path(OBR, cmp, "figures", sprintf("%s_h%d.png", oc, H)),
                                                          sprintf("%s, divested vs %s branches, $h = 0,\\ldots,%d$", OL[[oc]], c(matched = "matched untouched", retained = "retained")[[cmp]], H))) })
txt("\\subsection{Divested vs matched untouched branches}"); pairfigs(items[1:6]); txt("\\subsection{Divested vs retained branches}"); pairfigs(items[7:12])

# ---- write and compile ----------------------------------------------------------------------------------------------------------------------
S <- as.data.frame(do.call(rbind, src), stringsAsFactors = FALSE); names(S) <- c("packet_file", "source"); write.csv(S, file.path(PK, "SOURCES.csv"), row.names = FALSE)
tex <- c("\\documentclass[11pt]{article}", "\\usepackage[margin=0.8in]{geometry}", "\\usepackage{booktabs}", "\\usepackage{threeparttable}", "\\usepackage{graphicx}",
  "\\usepackage{float}", "\\usepackage{amsmath}", "\\usepackage[hidelinks]{hyperref}", "\\setlength{\\parskip}{4pt}", "\\setlength{\\parindent}{0pt}",
  "\\title{Board-ordered divestitures: results packet}", sprintf("\\date{%s (build %s)}", format(Sys.Date(), "%B %e, %Y"), gsub("_", "\\\\_", TAG)), "\\author{}",
  "\\begin{document}", "\\maketitle", "\\paragraph{Common definitions.}", "\\begin{itemize}",
  sprintf("\\item \\textbf{Question (a): sample and estimator.} Overlap merger events with pre-merger year $T$ = 1997--2022 (panel 1995--2025), estimated with branch\\_entry's stacked synthetic difference-in-differences ($h = -3,\\ldots,3$, $h = -1$ the reference year). The treated group of interest is the events with a board-ordered divestiture at $h = 0, 1$ (timing: the first SOD year showing the new owner). Design A uses all events against branch\\_entry's donors (no overlap merger at $T..T+2$, at least 100 miles away, the 100 largest $|\\Delta$HHI gaps) and compares divested with non-divested events; design B uses the non-divested merger counties of the same $T$ as donors for the divested events. Events: design A %d (no divestiture %d, divestiture %d); design B %d.", nA[["all"]], nA[["no"]], nA[["dv"]], nB),
  "\\item \\textbf{Effects and standard errors.} Average effect over $h = 0,\\ldots,3$ (equal event weights). Baseline SE: the stacked regression clustered by event; bars in the event studies are 95\\% confidence intervals from the same SE. Pre-trend $p$-values are $F$-tests that the pre-period coefficients are jointly zero.",
  sprintf("\\item \\textbf{Question (b): divested branches.} An event is a divested branch (fsrdb tracking id) $\\times$ year of the sale, for sales in 1998 or later; outcomes are survival (open) and log deposits (survivors only), at horizons 3, 5 and 10 years. Comparison 1: retained branches of the same orders (stacked event-study regression, cell $\\times$ branch and cell $\\times$ year fixed effects); comparison 2: matched untouched branches (SDID). SEs of question (b) are two-way clustered by order and branch. Counts: %d divested units, %d with a tracking id and sale year, %d sold in 1998 or later; %d open in $h=-3,\\ldots,-1$ and owned by a party of the order at $h=-1$; %d events kept after dropping %d with the same owner at $h = 0$ and %d later re-sales within three years of an earlier sale; the retained comparison has %d divested branches in %d cells.", B_units, B_u2, B_u3, B_pre, B_ev, B_same, B_resold, B_cdiv, B_cells),
  sprintf("\\item \\textbf{Data note.} Divestiture data snapshot built %s (md5 of the sorted divestiture file %s, of the divested units %s). The divestiture source is still being cleaned, so counts and results are provisional.", snap$built, snap_md5[1], snap_md5[2]),
  "\\item \\textbf{Not included.} branch\\_entry's ``controls'' tables and covariate waterfalls are left out: they condition on merger characteristics, including concentration, which this project does not do.",
  "\\end{itemize}", "\\tableofcontents", "\\clearpage", body, "\\end{document}")
writeLines(tex, file.path(PK, "packet.tex"))
r <- latex_pdf(PK)
cat(sprintf("%s; overfull hboxes > 10pt: %d; overfull vboxes: %d\n", r$pages, length(r$hbox), length(r$vbox))); if (length(r$hbox)) print(r$hbox)
