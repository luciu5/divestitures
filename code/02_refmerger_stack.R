# =============================================================================
# 02_refmerger_stack.R
#
# Divested events, their link to the board orders, and the design-B stack (reference group 1 as the donor pool), from
# branch_entry's build of this project's tag (FILES$stack, FILES$event_pairs) and the divested units of 01_divestitures.R.
#   source code/env.sh; Rscript code/02_refmerger_stack.R          (no database)
#
# Divested event: an overlap event whose treated county has a board-ordered divestiture at h = 0 or 1
#   (cty_event_divestitures + F1cty_event_divestitures > 0), the events branch_entry's treated filter drops.
# Order link: a divested event is "matched" when a divested unit in its county (harmonized FIPS) with sale year at h = 0 or 1
#   (merger_year or merger_year + 1) belongs to an order with a party (acquirer, target or the unit's seller; RSSD or
#   top-holder) among the event's merger-pair acquirers and targets. Unmatched events are divestitures of another merger
#   that happened to land on the county-year; they stay divested by the county-year rule (DIV_MATCHED_ONLY=1 drops them
#   from the fits).
# Design-B stack: for each divested event, its treated county's rows plus, as donors, the treated counties of the
#   NON-divested events (branch_entry's treated filter: no board-ordered divestiture at h = 0, 1) with the same pre-merger
#   year T. Each donor's rows are its own event's rows relabelled (treated = FALSE, the focal cty_event_id and event_key,
#   donor_event_id = its own event). The columns of branch_entry's donor rule are recomputed so SPEC$donor_filter applies
#   unchanged; two of them cannot apply literally, because the donors here are themselves treated (merger) counties:
#     miles_to_cty_event   donor to focal county (as in branch_entry)
#     miles_to_other_any   donor to the closest OTHER divested county treated in the same T (Inf if none): branch_entry's
#                          "every other county treated in the same T", with the divested events as the treated set
#     hhi_diffL1..L3       donor minus focal county HHI at T, T-1, T-2, both counties' own market HHI (branch_entry's donor
#                          HHI is over non-overlap county-years, which a merger county is not at T)
#   Event-specific outcomes on donor rows (rivals' rates, strong entrants and exits) stay those of the donor's own event,
#   i.e. relative to its own merging parties, the comparison design B is after (a merger without a divestiture).
# Outputs: <data>/<tag>/divested_events.parquet (one row per event of the stack), <data>/<tag>/stack_refmerger.parquet,
#   <output>/<tag>/divested_event_check.csv (divested events with their order link), logs/02_refmerger.txt
# =============================================================================
SDID <- Sys.getenv("SDID"); if (!nzchar(SDID)) stop("source code/env.sh first (SDID = branch_entry's code/sdid)")
source(file.path(SDID, "config.R")); source(file.path(SDID, "R", "geo.R")); source(file.path(SDID, "R", "spec.R"))
suppressMessages(library(duckdb))
DIV_REPO <- Sys.getenv("DIV_REPO"); UNITS <- file.path(DIV_REPO, "data", "divested_units.parquet")
OUT_EVENTS <- din("divested_events.parquet"); OUT_STACK <- din("stack_refmerger.parquet")
t0 <- Sys.time(); say("02_refmerger: tag %s, events T %d-%d", TAG, min(EVENT_YEARS), max(EVENT_YEARS))

# ---- treated rows of every event (the donors of design B are treated rows of other events) ---------------------------------
con <- duck_connect()
tr <- setDT(dbGetQuery(con, sprintf("SELECT * FROM read_parquet('%s') WHERE treated ORDER BY cty_event_id, year", FILES$stack)))
dbDisconnect(con, shutdown = TRUE)
tr[, h := year - merger_year]
stopifnot(!anyDuplicated(tr[, .(cty_event_id, year)]), tr[h == -1L, uniqueN(cty_event_id)] == uniqueN(tr$cty_event_id))
ev <- tr[h == -1L, .(cty_event_id, event_key, fips, T = merger_year - 1L, merger_year, hhi_pre, hhi_delta,
                     div_h0 = cty_event_divestitures, div_h1 = F1cty_event_divestitures)]
ev[, divested := div_h0 + div_h1 > 0]
# board-ordered divestitures in any year of the event's own window (the county-year counts, h = -3..3)
win <- tr[h %between% c(-3L, 3L), .(div_window = sum(divestitures, na.rm = TRUE), n_years = .N), by = cty_event_id]
ev[win, `:=`(div_window = i.div_window, n_years = i.n_years), on = "cty_event_id"]
say("events: %d, divested (h = 0, 1) %d; non-divested %d, of which with a divestiture elsewhere in h = -3..3: %d",
    nrow(ev), ev[divested == TRUE, .N], ev[divested == FALSE, .N], ev[divested == FALSE & div_window > 0, .N])
say("divested events by T:"); show(dcast(ev[, .N, by = .(T, divested)], T ~ divested, value.var = "N", fill = 0L))

# ---- order link ------------------------------------------------------------------------------------------------------------
pairs <- as.data.table(read_parquet(FILES$event_pairs))
ev_ids <- unique(rbind(pairs[, .(cty_event_id, id = acquirer)], pairs[, .(cty_event_id, id = target)]))[!is.na(id)]
un <- as.data.table(read_parquet(UNITS))
stopifnot(all(c("order_key", "county_fips", "year") %in% names(un)))
un[, fips := harmonize_fips(county_fips)]
idc <- grep("^(acq|tar)_(rssd|tophold)$|^seller.*(rssd|tophold)", names(un), value = TRUE)
say("order-party columns used for the link: %s", paste(idc, collapse = ", "))
stopifnot(length(idc) > 0)
ord_ids <- unique(melt(un[, c("order_key", idc), with = FALSE][, (idc) := lapply(.SD, as.integer), .SDcols = idc],
                       id.vars = "order_key", value.name = "id")[!is.na(id) & id > 0, .(order_key, id)])
# units at h = 0, 1 of each divested event's county, then whether the unit's order shares a party with the event
dv <- ev[divested == TRUE]
cand <- un[, .(order_key, unit_key = if ("unit_key" %in% names(un)) unit_key else NA_character_, fips, year)][
  dv[, .(cty_event_id, fips, merger_year)], on = "fips", allow.cartesian = TRUE, nomatch = NULL][(year - merger_year) %in% 0:1]
hit <- unique(ord_ids[ev_ids, on = "id", allow.cartesian = TRUE, nomatch = NULL][, .(order_key, cty_event_id)])
cand[, party_match := paste(order_key, cty_event_id) %in% hit[, paste(order_key, cty_event_id)]]
lk <- cand[, .(n_units = uniqueN(unit_key), n_orders = uniqueN(order_key), orders = paste(sort(unique(order_key)), collapse = ";"),
               orders_matched = paste(sort(unique(order_key[party_match])), collapse = ";"), div_matched = any(party_match)), by = cty_event_id]
ev[lk, `:=`(div_n_orders = i.n_orders, div_orders = i.orders, div_orders_matched = i.orders_matched, div_matched = i.div_matched), on = "cty_event_id"]
ev[divested == TRUE & is.na(div_matched), div_matched := FALSE]
say("divested events: %d; with a unit found at h = 0, 1 in the units file %d; matched to an order of the event's parties %d (%.0f%%)",
    nrow(dv), ev[divested == TRUE & !is.na(div_n_orders), .N], ev[div_matched == TRUE, .N], 100 * ev[divested == TRUE, mean(div_matched)])
say("matched share by T:"); show(ev[divested == TRUE, .(divested = .N, matched = sum(div_matched)), keyby = T])
# divestiture county-years (the stack's input) in the event years that land on an overlap event at h = 0, 1
dall <- harmonize_cty_codes(as.data.table(read_parquet(DIVESTITURE_FILE)), sum_cols = "divestitures")
dcy <- dall[year - 1L >= min(EVENT_YEARS) & year - 2L <= max(EVENT_YEARS)]
on_ev <- rbind(ev[, .(fips, year = merger_year)], ev[, .(fips, year = merger_year + 1L)])
dcy[, on_event := paste(fips, year) %in% on_ev[, paste(fips, year)]]
# the stack must have been built from the current divestiture file (a rerun of 01 without the data steps leaves them apart)
chk_dv <- merge(unique(tr[, .(fips, year, stack = divestitures)]), dall[, .(fips, year, file = divestitures)], by = c("fips", "year"), all.x = TRUE)
chk_dv <- chk_dv[fcoalesce(as.integer(stack), 0L) != fcoalesce(as.integer(file), 0L)]
if (nrow(chk_dv)) stop(sprintf("%d treated county-years disagree with %s on divestitures: rerun the data steps", nrow(chk_dv), DIVESTITURE_FILE))
say("divestiture county-years with year in the h = 0, 1 range of the event years: %d, on an overlap event of the stack %d (%.0f%%; the rest have no stack event with that year at h = 0, 1: no SOD overlap of the parties, or the event fails the stack's no-merger-at-T-1-and-T+1 rule)",
    nrow(dcy), dcy[on_event == TRUE, .N], 100 * dcy[, mean(on_event)])
write_parquet(ev, OUT_EVENTS)
chk <- ev[divested == TRUE, .(cty_event_id, event_key, fips, T, merger_year, hhi_pre, hhi_delta, div_h0, div_h1, div_matched,
                              div_n_orders, div_orders, div_orders_matched)]
pr <- pairs[, .(acquirers = paste(unique(acquirer), collapse = ";"), targets = paste(unique(target), collapse = ";")), by = cty_event_id]
fwrite(pr[chk, on = "cty_event_id"][order(T, fips)], file.path(dout(), "divested_event_check.csv"))

# ---- design-B stack -------------------------------------------------------------------------------------------------------
cd <- read_distances(); setkey(cd, county1, county2)
pool <- ev[divested == FALSE, .(donor_event_id = cty_event_id, dfips = fips, T)]
focal <- ev[divested == TRUE, .(cty_event_id, event_key, efips = fips, T)]
b <- focal[pool, on = "T", allow.cartesian = TRUE, nomatch = NULL]
b[cd, miles_to_cty_event := i.mi, on = .(efips = county1, dfips = county2)]
# closest other divested county of the same T
od <- focal[, .(T, ofips = efips, ocid = cty_event_id)][b[, .(cty_event_id, dfips, T)], on = "T", allow.cartesian = TRUE][ocid != cty_event_id]
od[cd, mi := i.mi, on = .(ofips = county1, dfips = county2)][ofips == dfips, mi := 0]
od <- od[, .(miles_to_other_any = suppressWarnings(min(mi, na.rm = TRUE))), by = .(cty_event_id, dfips)]
b[od, miles_to_other_any := i.miles_to_other_any, on = .(cty_event_id, dfips)]
b[is.na(miles_to_other_any) | is.infinite(miles_to_other_any), miles_to_other_any := Inf]
# HHI gaps at T, T-1, T-2 (h = -1, -2, -3), both counties' own HHI
for (L in 1:3) {
  hl <- tr[h == -L, .(cty_event_id, hhi)]
  set(b, j = paste0("hhi_diffL", L), value = hl$hhi[match(b$donor_event_id, hl$cty_event_id)] - hl$hhi[match(b$cty_event_id, hl$cty_event_id)])
}
b <- b[!is.na(miles_to_cty_event)]          # county pairs without a distance (none expected within the states and DC)
say("design B: %d divested events, %d (event, donor) pairs before the donor rule; median %d candidate donors per event",
    nrow(focal), nrow(b), as.integer(b[, .N, by = cty_event_id][, median(N)]))
# donor rows: the donor event's treated rows, relabelled
recomp <- c("miles_to_cty_event", "miles_to_other_any", paste0("hhi_diffL", 1:3))
drows <- tr[, !c(recomp, "h", "cty_event_id", "event_key", "treated"), with = FALSE][, donor_event_id := tr$cty_event_id]
drows <- b[, c("cty_event_id", "event_key", "donor_event_id", recomp), with = FALSE][drows, on = "donor_event_id", allow.cartesian = TRUE, nomatch = NULL]
drows[, treated := FALSE]
frows <- tr[cty_event_id %in% focal$cty_event_id, !"h"][, donor_event_id := NA_integer_]
st <- rbind(frows, drows, use.names = TRUE, fill = TRUE)
for (v in c("rank_hhiL1", "rank_hhiL2", "rank_hhiL3", "miles_to_closest_merger", "Nbanks_diffL1", "Nbanks_diffL2", "Nbanks_diffL3"))
  if (v %in% names(st)) set(st, i = which(!st$treated), j = v, value = NA)   # branch_entry's donor-pool values do not apply here
setcolorder(st, c(names(frows), setdiff(names(st), names(frows))))
setorder(st, cty_event_id, -treated, fips, year)
stopifnot(!anyDuplicated(st[, .(cty_event_id, fips, year)]), st[treated == TRUE, uniqueN(cty_event_id)] == nrow(focal))
write_parquet(st, OUT_STACK)
# what the donor rule keeps (h = -1 rows, as in sdid_stack_weights())
base <- st[year - merger_year == -1L & treated == FALSE]
base[, pass := eval(SPEC$donor_filter)]
kept <- base[, .(cand = .N, prox = sum(miles_to_cty_event >= 100 & miles_to_other_any >= 100), pass = sum(pass)), by = cty_event_id]
say("design-B stack: %d rows, %d events; donors per event after branch_entry's rule: median %d, min %d; events with fewer than %d: %d",
    nrow(st), uniqueN(st$cty_event_id), as.integer(median(kept$pass)), min(kept$pass), SPEC$min_donors, kept[pass < SPEC$min_donors, .N])
say("%.0f s", as.numeric(difftime(Sys.time(), t0, units = "secs")))
write_log(log_file("02_refmerger"))
