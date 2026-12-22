# =============================================================================
# 01_divestitures.R: board-order divestitures from fsrdb (read only)
#
# Reads   boardorders.overlap_divestitures_county_year   (county x year counts of divested branches, ground truth)
#         boardorders.overlap_branches                    (one row per divested unit; ground_truth and a county)
#         boardorders.overlap_orders, boardorders.competition_merger_parties   (the order's acquirer and target)
# Writes  $SDID_DIVESTITURES (default data/divestitures_board_order.parquet): fips, year, divestitures (integer), one row per
#           county x year, in the format of branch_entry's input. fips is the county code as in SOD (county_fips), NOT the
#           harmonized one: branch_entry's 04_stack applies harmonize_cty_codes() itself.
#         data/divested_units.parquet: one row per divested unit (overlap_branches, ground_truth, county_fips not null) with the
#           order's parties. Party columns, one row per unit (an order has one acquirer / target pair in overlap_orders, filled
#           from competition_merger_parties by merger_id where missing): acq_rssd, acq_tophold, tar_rssd, tar_tophold (integer),
#           party_source ("orders", "parties" or "mixed" by where each of the four came from, NA if none), and `year`.
#         data/divestitures_snapshot.json: build time, DIV_YEAR, source row counts, md5 of each output's sorted content, counts
#           by year_sale_basis. The upstream data is being cleaned, so compare snapshots between builds.
# Timing (`year`, an SOD June 30 year): DIV_YEAR=post (default, branch_entry's rule) year_post, the first SOD year showing the
#           new owner; units without it are left out of the county-year file (year NA). DIV_YEAR=sale (sensitivity): year_post,
#           else the SOD year of the documented transfer (the first June 30 on or after it), else pre_year + 1; the county-year
#           file is then counted from the units, since the view dates documented transfers by calendar year.
# Run:    code/run_all.sh divestitures      (or: source code/env.sh; Rscript code/01_divestitures.R)
# =============================================================================
suppressPackageStartupMessages({ library(data.table); library(arrow); library(DBI); library(jsonlite); library(digest) })
`%||%` <- function(a, b) if (is.null(a) || !nzchar(a)) b else a
repo     <- Sys.getenv("DIV_REPO") %||% normalizePath(file.path(dirname(sub("--file=", "", grep("--file=", commandArgs(FALSE), value = TRUE)[1])), ".."))
out_cty  <- Sys.getenv("SDID_DIVESTITURES") %||% file.path(repo, "data", "divestitures_board_order.parquet")
out_unit <- file.path(repo, "data", "divested_units.parquet")
out_snap <- file.path(repo, "data", "divestitures_snapshot.json")
div_year <- Sys.getenv("DIV_YEAR") %||% "sale"
stopifnot(div_year %in% c("sale", "post"))
dir.create(dirname(out_cty), showWarnings = FALSE, recursive = TRUE)

con <- dbConnect(RPostgres::Postgres(), dbname = Sys.getenv("SDID_DB_NAME"), host = Sys.getenv("SDID_DB_HOST"))
on.exit(dbDisconnect(con), add = TRUE)
q <- function(s) as.data.table(dbGetQuery(con, s))
message("DIV_YEAR = ", div_year)

# ---- county x year ---------------------------------------------------------------------------------------------------
v <- q("SELECT * FROM boardorders.overlap_divestitures_county_year")
n_view <- nrow(v)
message("overlap_divestitures_county_year: ", n_view, " rows, ", sum(v$n_branches), " branches")
# DIV_YEAR=post: the view's year_post counts. DIV_YEAR=sale: counted from the units below, because the view's year_sale takes the
# calendar year of a documented transfer, whereas every other year here is an SOD (June 30) year
by_basis <- v[, .(rows = .N, branches = as.integer(sum(n_branches))), by = year_sale_basis][order(year_sale_basis)]
message("by year_sale_basis:\n", paste(capture.output(print(by_basis)), collapse = "\n"))

# ---- units with the order's parties --------------------------------------------------------------------------------------
u <- q("
  SELECT b.order_key, b.market_key, b.unit_key, b.merger_id AS unit_merger_id, b.county_fips, b.pre_year, b.year_post,
         b.sod_uninumbr, b.sod_year, b.seller_rssd, b.seller_tophold, b.new_owner_rssd, b.new_owner_tophold,
         b.remedy_selling_bank_rssd, b.remedy_buyer_rssd, b.remedy_buyer_name, b.remedy_buyer_transfer_date,
         b.remedy_transfer_status, b.documented_buyer_rssd, b.documented_purchaser_rssd, b.documented_transfer_date,
         b.deliverable_observed_buyer_rssd, b.deliverable_observed_buyer_tophold, b.branch_id, b.deposits_millions,
         b.unit_type, b.unit_name, b.state, b.zip, b.confidence, b.sod_check, b.timing,
         o.merger_id AS order_merger_id, o.order_year,
         o.acquirer_rssd AS o_acq_rssd, o.acquirer_tophold AS o_acq_th, o.target_rssd AS o_tar_rssd, o.target_tophold AS o_tar_th,
         p.acquirer_rssd AS p_acq_rssd, p.acquirer_tophold AS p_acq_th, p.target_rssd AS p_tar_rssd, p.target_tophold AS p_tar_th
  FROM boardorders.overlap_branches b
  JOIN boardorders.overlap_orders o USING (order_key)
  LEFT JOIN boardorders.competition_merger_parties p ON p.merger_id = o.merger_id
  WHERE b.ground_truth AND b.county_fips IS NOT NULL")
n_gt <- dbGetQuery(con, "SELECT count(*) n FROM boardorders.overlap_branches WHERE ground_truth")$n
n_gt_cty <- dbGetQuery(con, "SELECT count(*) n FROM boardorders.overlap_branches WHERE ground_truth AND county_fips IS NOT NULL")$n
stopifnot(nrow(u) == n_gt_cty)   # one row per unit: order_key and merger_id are unique in the party tables
for (k in c("acq_rssd", "acq_th", "tar_rssd", "tar_th")) u[, (k) := as.integer(fifelse(!is.na(get(paste0("o_", k))), get(paste0("o_", k)), as.numeric(get(paste0("p_", k)))))]
n_o <- u[, rowSums(!is.na(.SD)), .SDcols = c("o_acq_rssd", "o_acq_th", "o_tar_rssd", "o_tar_th")]
n_all <- u[, rowSums(!is.na(.SD)), .SDcols = c("acq_rssd", "acq_th", "tar_rssd", "tar_th")]
u[, party_source := fcase(n_all == 0L, NA_character_, n_o == n_all, "orders", n_o == 0L, "parties", default = "mixed")]
setnames(u, c("acq_th", "tar_th"), c("acq_tophold", "tar_tophold"))
u[, grep("^(o|p)_(acq|tar)_", names(u), value = TRUE) := NULL]
# SOD year of a documented transfer: the first June 30 on or after the date (a sale after June 30 of Y first shows in SOD Y + 1)
sod_year_of <- function(s) {
  dt <- suppressWarnings(as.IDate(substr(s, 1, 10)))
  y <- as.integer(substr(s, 1, 4)); m <- fifelse(is.na(dt), NA_integer_, month(dt)); dd <- fifelse(is.na(dt), NA_integer_, mday(dt))
  fifelse(!grepl("^[0-9]{4}", fcoalesce(s, "")), NA_integer_, fifelse(is.na(m), y, y + as.integer(m > 6L | (m == 6L & dd > 30L))))
}
u[, year_sale := fcoalesce(as.integer(year_post), sod_year_of(fcoalesce(remedy_buyer_transfer_date, documented_transfer_date)), as.integer(pre_year) + 1L)]
u[, year := if (div_year == "sale") year_sale else as.integer(year_post)]
u[, year_sale := NULL]
int_cols <- c("zip", "sod_uninumbr", "sod_year", "seller_rssd", "seller_tophold", "new_owner_rssd", "new_owner_tophold", "pre_year", "year_post", "year", "order_year")
u[, (int_cols) := lapply(.SD, as.integer), .SDcols = int_cols]
setorder(u, order_key, market_key, unit_key)
write_parquet(u, out_unit)

# county x year file: the view's year_post counts (post), or the units' SOD-year sale counts (sale; the view's branch key
# COALESCE(sod_uninumbr, record_id, unit_key) and pre_year)
cnt_units <- function(x) unique(x[!is.na(year), .(fips = as.integer(county_fips), year, key = fcoalesce(as.character(sod_uninumbr), unit_key), pre_year)])[
  , .(divestitures = as.integer(.N)), by = .(fips, year)]
d <- if (div_year == "post") v[year_post_known == TRUE & !is.na(county_fips), .(divestitures = as.integer(sum(n_branches))), by = .(fips = as.integer(county_fips), year = as.integer(year_post))] else cnt_units(u)
setorder(d, fips, year)
stopifnot(!anyDuplicated(d, by = c("fips", "year")), d$divestitures > 0L)
write_parquet(d, out_cty)
message("wrote ", out_cty, " (DIV_YEAR = ", div_year, "): ", nrow(d), " county-years, ", sum(d$divestitures), " divested branches")
message("by year:\n", paste(capture.output(print(d[, .(county_years = .N, divestitures = sum(divestitures)), by = year][order(year)], nrows = 100)), collapse = "\n"))
# the units and the county-year file must tell the same story (the view and this script each date the units)
cmp <- merge(d, cnt_units(u)[, .(fips, year, units = divestitures)], by = c("fips", "year"), all = TRUE)
cmp <- cmp[fcoalesce(divestitures, 0L) != fcoalesce(units, 0L)]
message(sprintf("county-years where the units file and the county-year file disagree: %d (%s)", nrow(cmp),
                if (nrow(cmp)) paste(head(cmp[, sprintf("%05d/%d: %s vs %s", fips, year, divestitures, units)], 10), collapse = "; ") else "none"))
message("wrote ", out_unit, ": ", nrow(u), " units, ", uniqueN(u$order_key), " orders; party coverage: acquirer rssd ", sum(!is.na(u$acq_rssd)),
        ", acquirer tophold ", sum(!is.na(u$acq_tophold)), ", target rssd ", sum(!is.na(u$tar_rssd)), ", target tophold ", sum(!is.na(u$tar_tophold)),
        "; party_source: ", paste(names(table(u$party_source, useNA = "ifany")), table(u$party_source, useNA = "ifany"), collapse = ", "))
message("units by year:\n", paste(capture.output(print(u[, .N, by = year][order(year)], nrows = 100)), collapse = "\n"))

# ---- snapshot -----------------------------------------------------------------------------------------------------------
md5_sorted <- function(f) { x <- as.data.table(read_parquet(f)); setorderv(x, names(x)); tf <- tempfile(fileext = ".csv"); on.exit(unlink(tf)); fwrite(x, tf); unname(tools::md5sum(tf)) }
snap <- list(built = format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"), div_year = div_year,
             source_rows = list(overlap_divestitures_county_year = n_view, overlap_divestitures_branches = as.integer(sum(v$n_branches)),
                                overlap_branches_ground_truth = n_gt, overlap_branches_ground_truth_with_county = n_gt_cty),
             outputs = list(
               divestitures_board_order = list(file = out_cty, rows = nrow(d), md5_sorted = md5_sorted(out_cty)),
               divested_units = list(file = out_unit, rows = nrow(u), md5_sorted = md5_sorted(out_unit))),
             by_year_sale_basis = lapply(split(by_basis, by_basis$year_sale_basis), function(x) as.list(x[, .(rows, branches)])))
write_json(snap, out_snap, auto_unbox = TRUE, pretty = TRUE)
message("wrote ", out_snap)
