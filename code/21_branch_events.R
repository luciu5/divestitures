# =============================================================================
# 21_branch_events.R
#
# Question (b): the divested-branch events and the two comparison stacks, from the branch x year panel (20_branch_panel.R),
# the divested units (01_divestitures.R) and question (a)'s county x year file (branch_entry's cty_match_var of SDID_TAG).
#   source code/env.sh; Rscript code/21_branch_events.R          (no database)
#
# Event: one divested unit with an observed year_post (branch_entry's timing), sold from 1998 on (so h = -3 >= 1995), found in
#   the panel in each of h = -3..-1 with positive deposits, and owned by the unit's seller at h = -1 (top-holder or charter):
#   the check that year_post is the first year under the buyer. h = year - year_post. Units sharing a branch_id and year_post
#   are one event (the first order_key; all are listed).
# Outcomes, every year h = -3..10 up to the panel end: open (1 if the branch is in SOD with positive deposits) and log_dep
#   (log of deposits capped at BRANCH_CAP, NA when not open). A closed branch gets rows with open = 0.
# Comparison 1, retained branches (stack_retained): cells = order x harmonized county x year_post; treated = the cell's
#   divested branches; controls = the branches the order's parties (acquirer, target and the units' sellers; RSSD or
#   top-holder) owned in the county at h = -1, open with positive deposits in h = -3..-1, that are not divested units.
# Comparison 2, matched untouched branches (stack_matched), branch_entry's donor rule at the branch level:
#   (a) the donor's county has no overlap merger at T, T+1, T+2 (T = year_post - 1; cty_match_var mergers, F1mergers,
#       F2mergers at T, as branch_entry's candidate rule);
#   (b) untouched: the same top-holder in every year of h = -3..0 that the branch is open (closure allowed: requiring the
#       branch to survive or stay with its owner after the sale would condition on the outcome); not a thrift charter at
#       h = -1 (SDID_THRIFTS=exclude); not a divested unit;
#   (c) the donor's county is at least 100 miles from every county with a divested-branch event in the same year_post (the
#       focal county included), branch_entry's distance screens;
#   then the 100 closest in |log deposits gap| to the event's branch at h = -1, -2 or -3 (branch_entry's top-100 |HHI gap|
#   rule on the branch outcome).
# Stack layout of branch_entry: cty_event_id (event or cell), fips = the branch unit id (integer), year, merger_year =
#   year_post, treated, open, log_dep, plus cty (county), branch_id, order_key.
# Outputs: data/branches/{events,stack_retained,stack_matched}.parquet, data/branches/21_branch_events.txt
# =============================================================================
SDID <- Sys.getenv("SDID"); DIV_REPO <- Sys.getenv("DIV_REPO"); if (!nzchar(SDID) || !nzchar(DIV_REPO)) stop("source code/env.sh first")
source(file.path(SDID, "config.R")); source(file.path(SDID, "R", "geo.R")); source(file.path(SDID, "R", "spec.R"))
BDIR <- file.path(DIV_REPO, "data", "branches"); bf <- function(x) file.path(BDIR, x)
H_MAX <- 10L; PRE <- -3:-1; K_TOP <- 100L; MIN_MILES <- 100
t0 <- Sys.time(); say("21_branch_events: panel %s, units %s, county file %s", bf("branch_panel.parquet"), "divested_units.parquet", FILES$match_var)

P <- as.data.table(read_parquet(bf("branch_panel.parquet"), col_select = c("branch_id", "year", "rssdid", "tophold", "fips", "deposits", "thrift")))
P <- P[deposits > 0][, ldep := log(pmin(deposits, BRANCH_CAP))]
stopifnot(!anyDuplicated(P[, .(branch_id, year)]))
setkey(P, branch_id, year)
YMAX <- max(P$year); say("panel: %d open branch-years (positive deposits), %d branches, %d-%d", nrow(P), uniqueN(P$branch_id), min(P$year), YMAX)

# ---- events -------------------------------------------------------------------------------------------------------------
u <- as.data.table(read_parquet(file.path(DIV_REPO, "data", "divested_units.parquet")))
say("divested units: %d; with branch_id and year_post: %d; year_post >= 1998: %d", nrow(u), u[!is.na(branch_id) & !is.na(year_post), .N],
    u[!is.na(branch_id) & !is.na(year_post) & year_post >= 1998, .N])
divested_ids <- unique(u[!is.na(branch_id), branch_id])
ev <- u[!is.na(branch_id) & !is.na(year_post) & year_post >= 1998L & year_post - 1L <= YMAX]
setorder(ev, branch_id, year_post, order_key)
ev <- ev[, .(order_key = order_key[1], orders = paste(unique(order_key), collapse = ";"), unit_key = unit_key[1],
             seller_rssd = seller_rssd[1], seller_tophold = seller_tophold[1]), by = .(branch_id, year_post)]
pre <- P[ev[, .(branch_id, year_post)][, .(year = year_post + PRE), by = .(branch_id, year_post)], on = .(branch_id, year), nomatch = NULL]
full_pre <- pre[, .N, by = .(branch_id, year_post)][N == length(PRE)]
h1 <- P[ev[, .(branch_id, year = year_post - 1L, year_post)], on = .(branch_id, year), nomatch = NULL]
ev[h1, `:=`(fips = i.fips, tophold_h1 = i.tophold, rssdid_h1 = i.rssdid, ldep_h1 = i.ldep), on = .(branch_id, year_post)]
ev[, full_pre := paste(branch_id, year_post) %in% full_pre[, paste(branch_id, year_post)]]
# owner at h = -1: the unit's seller, or another party of the order (the acquirer when the merger closed before that June)
pid <- unique(rbind(u[, .(order_key, id = acq_rssd)], u[, .(order_key, id = acq_tophold)], u[, .(order_key, id = tar_rssd)],
                    u[, .(order_key, id = tar_tophold)], u[, .(order_key, id = seller_rssd)], u[, .(order_key, id = seller_tophold)]))[!is.na(id) & id > 0]
ev[, seller_only := !is.na(tophold_h1) & (tophold_h1 == fcoalesce(seller_tophold, -1L) | tophold_h1 == fcoalesce(seller_rssd, -1L) |
                                           rssdid_h1 == fcoalesce(seller_rssd, -1L))]
ev[, seller_ok := seller_only | paste(order_key, tophold_h1) %in% pid[, paste(order_key, id)] | paste(order_key, rssdid_h1) %in% pid[, paste(order_key, id)]]
say("owner at h = -1: the unit's seller %d, another party of the order %d, neither %d (of %d in the panel at h = -1)",
    ev[seller_only == TRUE, .N], ev[seller_ok & !seller_only, .N], ev[!is.na(tophold_h1) & !seller_ok, .N], ev[!is.na(tophold_h1), .N])
h0 <- P[ev[, .(branch_id, year = year_post, year_post)], on = .(branch_id, year), nomatch = NULL]
ev[h0, tophold_h0 := i.tophold, on = .(branch_id, year_post)]
say("events (branch x year_post): %d; in the panel at h = -1: %d; open in all of h = -3..-1: %d; owned by a party at h = -1: %d",
    nrow(ev), ev[!is.na(tophold_h1), .N], ev[full_pre == TRUE, .N], ev[full_pre == TRUE & seller_ok == TRUE, .N])
say("of the kept events, a different top-holder at h = 0: %d; closed at h = 0: %d", ev[full_pre & seller_ok & !is.na(tophold_h0) & tophold_h0 != tophold_h1, .N],
    ev[full_pre & seller_ok & is.na(tophold_h0), .N])
say("events failing the seller check (first 10):"); show(head(ev[seller_ok == FALSE & !is.na(tophold_h1), .(branch_id, year_post, order_key, tophold_h1, rssdid_h1, seller_tophold, seller_rssd)], 10))
ev <- ev[full_pre == TRUE & seller_ok == TRUE]
# year_post must be the first year with the buyer: a branch open at h = 0 under its h = -1 top-holder is not a sale then
same_owner <- ev[!is.na(tophold_h0) & tophold_h0 == tophold_h1]
say("dropped, same top-holder at h = 0 as at h = -1: %d", nrow(same_owner)); ev <- ev[!same_owner, on = .(branch_id, year_post)]
# a branch sold twice: the later sale is dropped when its pre-period (h = -3..-1) reaches back to the earlier sale
setorder(ev, branch_id, year_post)
ev[, prev_sale := shift(year_post), by = branch_id]
resold <- ev[!is.na(prev_sale) & year_post - prev_sale <= 3L]
say("branches sold more than once: %d; later sales dropped (within 3 years of the earlier one): %d", ev[!is.na(prev_sale), uniqueN(branch_id)], nrow(resold))
ev <- ev[!resold, on = .(branch_id, year_post)][, prev_sale := NULL]
setorder(ev, year_post, fips, branch_id); ev[, event_id := .I]
units <- data.table(branch_id = sort(unique(P$branch_id)))[, unit := .I]
ev[units, unit := i.unit, on = "branch_id"]
say("events kept by year_post:"); show(ev[, .N, keyby = year_post])
write_parquet(ev, bf("events.parquet"))

# rows h = -3..H_MAX (up to the panel end) of the given (id, branch_id, year_post, treated) units, closed years open = 0
rows_for <- function(d) {
  g <- d[, .(year = (year_post - 3L):min(year_post + H_MAX, YMAX)), by = .(cty_event_id, branch_id, year_post, treated)]
  g[P, `:=`(ldep = i.ldep, deposits = i.deposits, tophold = i.tophold), on = .(branch_id, year)]
  g[, `:=`(open = as.integer(!is.na(ldep)), log_dep = ldep)][, ldep := NULL]
  g[units, fips := i.unit, on = "branch_id"]
  setnames(g, "year_post", "merger_year")
  g[]
}

# ---- comparison 1: retained branches ---------------------------------------------------------------------------------------
cells <- unique(ev[, .(order_key, fips, year_post)])[, cell := .I]
ev[cells, cell := i.cell, on = .(order_key, fips, year_post)]
# party branches open at h = -1 in the cell's county
cp <- P[, .(branch_id, year, fips, tophold, rssdid)][cells[, .(cell, order_key, fips, year = year_post - 1L, year_post)], on = .(fips, year), nomatch = NULL, allow.cartesian = TRUE]
cp <- rbind(cp[pid, on = .(order_key, tophold = id), nomatch = NULL], cp[pid, on = .(order_key, rssdid = id), nomatch = NULL])
cp <- unique(cp[, .(cell, branch_id, year_post)])[!branch_id %in% divested_ids]
# open in all of h = -3..-1
cpre <- P[cp[, .(year = year_post + PRE), by = .(cell, branch_id, year_post)], on = .(branch_id, year), nomatch = NULL][, .N, by = .(cell, branch_id)][N == length(PRE)]
cp <- cp[cpre[, .(cell, branch_id)], on = .(cell, branch_id)]
# retained: still owned by a party at h = 0 when open then (a branch sold to another bank is not retained; closing is an outcome)
c0 <- P[cp[, .(cell, branch_id, year = year_post)], on = .(branch_id, year), nomatch = NULL, .(cell, branch_id, tophold, rssdid)]
c0[cells, order_key := i.order_key, on = "cell"]
sold <- c0[!(paste(order_key, tophold) %in% pid[, paste(order_key, id)] | paste(order_key, rssdid) %in% pid[, paste(order_key, id)])]
say("comparison 1: party branches open at h = -3..-1 and not divested: %d; sold to a non-party at h = 0 (dropped): %d", nrow(cp), nrow(sold))
cp <- cp[!sold, on = .(cell, branch_id)]
say("comparison 1: %d cells (order x county x year_post) with %d divested branches; retained controls %d; cells with >= 1 control %d; controls per cell: median %d, max %d",
    nrow(cells), nrow(ev), nrow(cp), uniqueN(cp$cell), as.integer(cp[, .N, by = cell][, median(N)]), cp[, .N, by = cell][, max(N)])
sr <- rows_for(rbind(ev[cell %in% cp$cell, .(cty_event_id = cell, branch_id, year_post, treated = TRUE)],
                     cp[, .(cty_event_id = cell, branch_id, year_post, treated = FALSE)]))
sr[cells, `:=`(order_key = i.order_key, cty = i.fips), on = .(cty_event_id = cell)]
stopifnot(!anyDuplicated(sr[, .(cty_event_id, fips, year)]))
write_parquet(sr, bf("stack_retained.parquet"))
say("stack_retained: %d rows, %d cells, %d treated and %d control branches", nrow(sr), uniqueN(sr$cty_event_id), sr[treated == TRUE, uniqueN(paste(cty_event_id, fips))],
    sr[treated == FALSE, uniqueN(paste(cty_event_id, fips))])

# ---- comparison 2: matched untouched branches --------------------------------------------------------------------------
cm <- as.data.table(read_parquet(FILES$match_var, col_select = c("fips", "year", "mergers", "F1mergers", "F2mergers")))
cd <- read_distances()
thr_ids <- P[thrift == TRUE, .(branch_id, year)]
pick <- list()
for (Y in sort(unique(ev$year_post))) {
  T <- Y - 1L; eY <- ev[year_post == Y]
  okc <- cm[year == T & mergers == 0 & F1mergers == 0 & F2mergers == 0, fips]                         # (a)
  near <- cd[county1 %in% unique(eY$fips) & mi < MIN_MILES, unique(county2)]
  okc <- setdiff(okc, c(near, unique(eY$fips)))                                                       # (c)
  ids <- setdiff(P[year == T & fips %in% okc & thrift == FALSE, branch_id], divested_ids)            # (b): bank charter, not divested
  w <- P[.(rep(ids, each = 4L), rep((Y - 3L):Y, length(ids))), nomatch = NULL]
  c3 <- w[year < Y, .(n = .N, nth = uniqueN(tophold)), by = branch_id][n == 3L]
  c0 <- w[year == Y, .(branch_id, th0 = tophold)]
  th <- w[year == T, .(branch_id, th1 = tophold)]
  cand <- c3[nth == 1L][th, on = "branch_id", nomatch = NULL][c0, th0 := i.th0, on = "branch_id"][is.na(th0) | th0 == th1]   # (b)
  wide <- dcast(w[branch_id %in% cand$branch_id & year < Y, .(branch_id, L = Y - year, ldep)], branch_id ~ L, value.var = "ldep")
  setnames(wide, c("1", "2", "3"), c("l1", "l2", "l3"))
  ef <- dcast(P[eY[, .(year = Y + PRE), by = branch_id], on = .(branch_id, year), .(branch_id, L = Y - year, ldep)], branch_id ~ L, value.var = "ldep")
  stopifnot(nrow(ef) == nrow(eY), !anyNA(ef[, .(l1 = `1`, l2 = `2`, l3 = `3`)]))
  setnames(ef, c("1", "2", "3"), c("l1", "l2", "l3"))
  for (i in seq_len(nrow(eY))) {
    f <- ef[branch_id == eY$branch_id[i]]
    top <- function(g) { r <- frank(g, ties.method = "min"); r <= K_TOP }
    k <- top(abs(wide$l1 - f$l1)) | top(abs(wide$l2 - f$l2)) | top(abs(wide$l3 - f$l3))
    pick[[length(pick) + 1L]] <- data.table(cty_event_id = eY$event_id[i], branch_id = wide$branch_id[k], year_post = Y)
  }
  say("year_post %d: %d events; eligible counties %d; untouched candidate branches %d", Y, nrow(eY), length(okc), nrow(wide))
}
dn <- rbindlist(pick)
stopifnot(!anyNA(dn$branch_id), dn[, .N, by = cty_event_id][, max(N)] <= 3L * K_TOP + 50L)   # ties can add a few
say("comparison 2: %d events, donors per event: median %d, min %d", uniqueN(dn$cty_event_id), as.integer(dn[, .N, by = cty_event_id][, median(N)]), dn[, .N, by = cty_event_id][, min(N)])
sm <- rows_for(rbind(ev[, .(cty_event_id = event_id, branch_id, year_post, treated = TRUE)], dn[, .(cty_event_id, branch_id, year_post, treated = FALSE)]))
sm[ev, order_key := i.order_key, on = .(cty_event_id = event_id)]
# county at h = -1 (every unit of the stack is open then)
h1r <- P[unique(sm[, .(cty_event_id, branch_id, year = merger_year - 1L)]), on = .(branch_id, year), .(cty_event_id, branch_id, cty = fips)]
sm[h1r, cty := i.cty, on = .(cty_event_id, branch_id)]
stopifnot(!anyDuplicated(sm[, .(cty_event_id, fips, year)]), !anyNA(sm$cty))
write_parquet(sm, bf("stack_matched.parquet"))
say("stack_matched: %d rows, %d events, %d donor branch-events", nrow(sm), uniqueN(sm$cty_event_id), sm[treated == FALSE, uniqueN(paste(cty_event_id, fips))])

# ---- raw survival of the events (h relative to year_post; the exploration counted from the last year with the seller) ------
sv <- sm[treated == TRUE & (year - merger_year) %in% c(0L, 3L, 5L, 10L), .(open = sum(open), observed = .N), keyby = .(h = year - merger_year)]
say("divested branches open at h = 0 / 3 / 5 / 10 (of those observed up to the panel end): %s", paste(sv[, sprintf("%d of %d", open, observed)], collapse = " / "))
for (H in c(3L, 5L, 10L)) say("events with the full h = 0..%d window (year_post <= %d): %d", H, YMAX - H, ev[year_post <= YMAX - H, .N])
say("%.0f s", as.numeric(difftime(Sys.time(), t0, units = "secs")))
write_log(bf("21_branch_events.txt"))
