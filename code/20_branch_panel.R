# =============================================================================
# 20_branch_panel.R: branch x year panel from fsrdb's SOD with branch ids (read only)
#
# Reads   public.sod_with_branch_id   (SOD with fsrdb's branch tracking id, 1994-2025)
#         call_report.june_topholds   (NIC June ultimate parent by (year, rssdid); the plain table, thrifts kept)
#         branch_entry's helpers: $SDID/config.R (db_connect, say, write_log, thrift_flag_sql) and R/geo.R
#         (harmonize_branches, ct_zip_map; reads xwalks.ct_zip_county)
# Writes  data/branches/branch_panel.parquet: one row per (branch_id, year), years 1994-2025, states + DC.
#           branch_id (chr), year, uninumbr, rssdid, tophold (int; June NIC parent, SOD's tophold where June is missing),
#           fips (int; harmonized county), deposits (dbl, $M, depsumbr / 1e3, uncapped; NULL depsumbr rows dropped),
#           thrift (lgl; charter-year is a thrift), bkmo (int; main-office flag)
#         data/branches/20_branch_panel.txt: log with the checks.
# Duplicate (branch_id, year): the row with the largest deposits is kept; duplicates per year are logged.
# Run:    code/run_all.sh branches      (login node: needs the database)
# =============================================================================
suppressPackageStartupMessages({ library(data.table); library(arrow) })
SDID <- Sys.getenv("SDID"); Sys.setenv(SDID_TAG = Sys.getenv("SDID_TAG"))
source(file.path(SDID, "config.R")); source(file.path(SDID, "R", "geo.R"))
t0 <- Sys.time()
outdir <- file.path(Sys.getenv("DIV_REPO"), "data", "branches")
dir.create(outdir, showWarnings = FALSE, recursive = TRUE)
tab <- "public.sod_with_branch_id"
Y0 <- 1994L; Y1 <- 2025L

con <- db_connect(); on.exit(DBI::dbDisconnect(con), add = TRUE)
flt <- sprintf("s.year::int BETWEEN %d AND %d AND s.depsumbr IS NOT NULL AND s.stnumbr::int <= 56 AND s.stnumbr::int NOT IN (2, 15)", Y0, Y1)

# ---- SOD rows ----------------------------------------------------------------------------------------------------------
q <- sprintf("
  SELECT s.branch_id::text AS branch_id, s.year::int AS year, s.uninumbr::int AS uninumbr, s.rssdid::int AS rssdid,
         j.june_tophold, s.tophold::int AS sod_tophold, s.stcntybr::int AS fips, s.zipbr::text AS zip,
         s.depsumbr::double precision / 1e3 AS deposits, %s AS thrift, s.bkmo::int AS bkmo
  FROM %s s
  LEFT JOIN (SELECT year::int AS year, rssdid::int AS rssdid, tophold::int AS june_tophold FROM call_report.june_topholds) j
    ON j.year = s.year::int AND j.rssdid = s.rssdid::int
  WHERE %s AND s.year::int = %%d", thrift_flag_sql(tab, p = "s."), tab, flt)
d <- rbindlist(lapply(Y0:Y1, function(y) { say("year %d", y); db_get(con, sprintf(q, y)) }))
say("SOD rows read: %d", nrow(d))
say("rows with NULL branch_id: %d; NULL stcntybr: %d; NULL rssdid: %d", sum(is.na(d$branch_id)), sum(is.na(d$fips)), sum(is.na(d$rssdid)))
stopifnot(!anyNA(d$branch_id), !anyNA(d$fips))
d[, tophold_june := !is.na(june_tophold)]
d[, tophold := fifelse(tophold_june, june_tophold, sod_tophold)][, c("june_tophold", "sod_tophold") := NULL]
d[, thrift := as.logical(thrift)]

# ---- harmonized counties (drops Alaska and Hawaii) ---------------------------------------------------------------------------
n0 <- nrow(d)
d <- harmonize_branches(d, ct_zip_map(con))
say("harmonize_branches: %d rows dropped", n0 - nrow(d))
d[, zip := NULL]

# ---- duplicates ---------------------------------------------------------------------------------------------------------------
setorder(d, branch_id, year, -deposits)
dup <- d[duplicated(d, by = c("branch_id", "year")), .N, by = year][order(year)]
say("duplicate (branch_id, year) rows removed: %d in total", sum(dup$N))
if (nrow(dup)) { say("duplicates removed per year:"); show(dup) }
d <- unique(d, by = c("branch_id", "year"))
stopifnot(!anyDuplicated(d, by = c("branch_id", "year")))
dup_by_year <- setNames(dup$N, dup$year)

# ---- write -------------------------------------------------------------------------------------------------------------------
d[, `:=`(year = as.integer(year), uninumbr = as.integer(uninumbr), rssdid = as.integer(rssdid), tophold = as.integer(tophold),
         fips = as.integer(fips), deposits = as.numeric(deposits), bkmo = as.integer(bkmo))]
setcolorder(d, c("branch_id", "year", "uninumbr", "rssdid", "tophold", "fips", "deposits", "thrift", "bkmo"))
setorder(d, branch_id, year)
tj <- d$tophold_june; d[, tophold_june := NULL]
write_parquet(d, file.path(outdir, "branch_panel.parquet"))

# ---- checks ------------------------------------------------------------------------------------------------------------------
say("panel: %d rows, %d distinct branches, years %d-%d (%d)", nrow(d), uniqueN(d$branch_id), min(d$year), max(d$year), uniqueN(d$year))
say("NA counts: %s", paste(names(d), vapply(d, function(x) sum(is.na(x)), 1L), sep = "=", collapse = ", "))
by <- d[, .(rows = .N, share_thrift = round(mean(thrift), 4), share_dep0 = round(mean(deposits == 0), 4),
            share_june = round(mean(tj[.I]), 4), share_sod_fallback = round(1 - mean(tj[.I]), 4)), by = year][order(year)]
say("rows per year, and shares of thrift, zero deposits, tophold from the June crosswalk vs SOD fallback:")
show(as.data.frame(by))
say("spot years: rows of %s with the same filters (non-null depsumbr, state <= 56, not AK/HI) vs the panel", tab)
for (y in c(1995L, 2005L, 2020L)) {
  n_sod <- db_get(con, sprintf("SELECT count(*) AS n FROM %s s WHERE %s AND s.year::int = %d", tab, flt, y))$n
  n_pan <- d[year == y, .N]; nd <- if (as.character(y) %in% names(dup_by_year)) dup_by_year[[as.character(y)]] else 0L
  say("  %d: SOD %d, panel %d, duplicates removed %d, SOD - dups - panel = %d%s", y, n_sod, n_pan, nd, n_sod - nd - n_pan,
      if (n_sod - nd == n_pan) " (match)" else " (MISMATCH)")
}
say("run time: %.1f min", as.numeric(difftime(Sys.time(), t0, units = "mins")))
write_log(file.path(outdir, "20_branch_panel.txt"))
