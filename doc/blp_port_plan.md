# BLP port plan: distributional effects of Board-ordered divestitures (phase 1)

Written 2026-12-23 against branch_entry `main` at cf09088 and this repo's divestiture snapshot built 2026-12-22 10:04
(`data/divestitures_snapshot.json`: 1,854 divested units, 583 county-years). No estimation was run, nothing was committed,
and nothing outside this repo was edited. The scratch checks are in `data/blp_scope/objective_check.R`.

**Goal.** For each household income bracket, measure the consumer surplus (CS) gained or lost in three cases:

- a merger with a Board-ordered divestiture;
- the same merger without the divestiture, or a merger that needed no remedy;
- no merger.

The demand model is branch_entry's random-coefficients nested logit (RCNL), where household income shifts sensitivity to
the deposit rate.

## 0. Summary

**Key findings**

1. **The demand model is fast to evaluate and inverts cleanly, but the price coefficient is fragile.**
   - One GMM objective on the full 2010–2025 panel (410k rows) takes about 50 s on 8 cores.
   - The share inversion is accurate to 2e-14 in logs.
   - At the reported nonlinear parameters, the 2SLS-weighted rate coefficient on the current panel is between −0.31 and
     −0.04, depending on the year range. The reported value (efficient weights, older panel) is +0.49.
   - The committed estimates come from an older panel and cannot be reproduced on the current one.
   - The micro moments fit poorly: cor(income, branches) is off by 0.14.
2. **Income data limits coverage.**
   - In fsrdb, the county income distribution (`public.irs_zip`) starts in **1998**. `irs_cnty` starts in 2010.
   - This project's SDID panel has `mean_loginc` = NA for every year before 2010.
   - Only BEA per-capita income goes back further (from 1969). Nothing gives the shape of the distribution before 1998.
3. **Divested events covered, out of 177:**

   | Demand data from | Prospective sim (needs year T) | Retrospective SDID (needs T−2..T+4) |
   |---|---|---|
   | 2010 | 52 | 41 |
   | 1998 | 156 | 108 |
   | 1995 | 177 | 170 |

   The 62 divested events with T = 1997–1999 are lost unless income can be extended back before 1998.
4. **The extended (1998+) panel has two rows with a deposit rate of 374%.** They come from a call-report scaling error that
   survives the builder's ÷10 ÷10 fix. With these rows in, the share inversion overflows and `blp_long.R` stops with an
   error. Dropping them makes the long-panel objective evaluate cleanly. This is a concrete defect that the README's
   diagnosis of the convergence failure does not mention.
5. **The merger-sim engine works at bank × county level and has no branch-level logic.**
   - It sets ownership by tophold labels. Network changes are shifts in mean utility (δ).
   - CS is computed per consumer over the quadrature nodes, but **nothing is broken down by income bracket**, in the sim
     or in the current `estimate_cs.R`. The bracket code was removed in 24152dc.
   - In 160 of the 191 (divested event, buyer) pairs, **the buyer was new to the county at T**, so a divestiture creates a
     new product.
6. **Market size depends on the panel window.** It is 1.25 × the county's maximum deposits/income ratio over the panel's
   years. Shares therefore differ from this project's SDID panel in 24% of rows of the 1998+ panel and 45% of rows of the
   2010+ panel. Rates, branches and markets match exactly.

**Blockers**

| Blocker | What it takes |
|---|---|
| No estimates that are valid on the current or no-thrift panel | A re-estimation run |
| Long panel not converged | Rate screen, analytic gradients, a decision on the income break |
| No income distribution before 1998 | A back-cast, or drop T ≤ 1999 |
| Hard-coded paths and windows in branch_entry's demand scripts | Small, backward-compatible env-var changes |
| `antitrust/refactor` is not the installed build (details in 1.4) | Confirm which build the sims are meant to use |

## 1. Inventory (branch_entry)

### 1.1 Demand scripts (`code/demand/`)

| Script | What it does | Inputs → outputs | Resources | Status |
|---|---|---|---|---|
| `build_demand_panel.R` | Bank × county × year panel: the core builder, the SDID geography and typology, and the differentiation IVs. Two modes: `standard` (2009 burn-in to 2025, `public.sod_2009_2025`, IRS county income) and `extended` (1997 burn-in to 2025, `public.sod_with_branch_id`, zip-based income) (`:63-74`) | fsrdb → `data/sod_bank_cty_year[_extended][_nothrift].parquet` | Database, so the login node | Works. The `_nothrift` files were built 2026-12-17 |
| `build_income_zipbased.R` | County-year lognormal fit from `public.irs_zip`. Gap years 1999, 2000 and 2003 are interpolated (`:124`); the grid is `1998:end_year` (`:125`); the bracket rule changes at 2009 (`:99`) | fsrdb → data.frame | Database | Works; starts in 1998 |
| `blp_micro.R` | RCNL GMM with micro moments; bank_mkt_id + year FE (`:100`); BBoptim with numerical gradients (`:850-858`) | standard panel → `data/gmm_estimates_micro.csv` | Per the README, 6–12 h on 30 cores, about 60 GB | **Fails as-is**: the path at `:24` does not exist, and `use_cores = nproc - 2` (`:20`) is ≤ 0 on small allocations. With the path fixed it loads and evaluates |
| `blp_micro_analytical.R` | Same model with analytic gradients (`gr=`, `:1817-1890`); **fips + tophold + year FE** (`:128`, commit 24ca675); writes `income_center` metadata (`:1961`) | standard panel → `output/gmm_estimates_micro.csv` | Same | Produced the committed estimates (Zhentao Jiang, 2026-10-30, so before the 2026-12-08 and 12-17 rebuilds). Loads and evaluates |
| `blp_long.R` | `blp_micro.R` on the extended panel; FE tophold + (fips × tophold × post-2010) + year (`:55-56`, `:102`); starts at (−0.5, 0) (`:865`) | extended panel → `*_long.csv` | Unknown | Historically did not converge. **Stops on the current panel** (rate outliers); evaluates once they are dropped |
| `estimate_cs.R` | Inverts δ per market and computes per-consumer CS: `Ui = log(1+H^(1-nest))/alpha_i` (`:227`), truncated at alpha_i ≥ 0.01 (`:230`) | estimates + standard panel → `cs_cty_year.parquet` (`:313`) | 32 cores, 90 GB (`estimate_cs.sh`), 2–4 h | Path broken (`:19`). **Aggregate CS only**: the README's csL/csH/cs10–90 brackets were removed in 24152dc (recover them from `git show 24152dc^:code/demand/estimate_cs.R`) |
| `verify_*.R` | Panel checks against Dave's flat files; the antitrust CV cross-check | — | — | Diagnostic |

### 1.2 The model, with references (`blp_micro.R`)

**Utility and shares**
- Utility: u_ij = δ_j + coefi·(mean_shift + sd_loginc·z_i)·rate_j + nested-logit ε.
- δ_j = β_rate·rate + β_br·logn_branches + β_mk·logn_markets + FE + ξ.
- mean_shift = mean_loginc − the sample mean (`:52`).
- So the household's rate coefficient is **alpha_i = β_rate + coefi·(mean_shift + sd·z_i)**. Income enters only here.
- Shares are computed in `s_hat` (`:151-179`), integrating with 30-node Gauss–Hermite quadrature (`:121-133`; nodes span
  z ∈ ±9.7).

**Parameters estimated** (`:575`): rate, incomeXrate, nest, logn_branches, logn_markets.
- incomeXrate and nest are found by the outer search; nest is optimized on the logit scale and capped at 0.95 (`:695`).
- The three linear parameters are concentrated out by 2SLS or efficient GMM on FE-demeaned data (`:566-573`).

**Instruments** (`:90-96`): logn_branches and logn_markets, plus 12 differentiation IVs (mean, Euclidean distance and local
counts of rivals' characteristics) and their interactions with log per-capita income. They are built at
`build_demand_panel.R:137-160` with `IV_functions.R`. All are demeaned by the FE.

**Micro moments** (`:746`, `:705`): the 2022 SCF correlations of income with rate, branches and markets, matched on 2022
rows only.

**Committed estimates** (`output/gmm_estimates_micro.csv`, second stage):

| Parameter | Estimate |
|---|---|
| rate | 0.490 |
| incomeXrate | −0.155 |
| nest | 0.676 |
| logn_branches | 0.433 |
| logn_markets | −0.090 |

The fitted micro moments are off by −0.005, −0.143 and −0.094 (`output/moment_estimates_micro.csv`).

### 1.3 Merger-sim / counterfactual code (`code/`)

| Script | Role | Status |
|---|---|---|
| `data_for_sims.R` | Event × county sim data from `sod.merger_pairs` (`read_merger_pairs`); 2009 burn-in, 2010–2025 panel (`:77`, `:80`); flags `in_sdid_sample` through **branch_entry's treated filter, which drops divested events** (`profile_utils.R:62-73`) | Works (2026-12-17 no-thrift build: 791k rows). Hard-coded paths (`:43`) |
| `counterfactual_input_pipeline.R` | Event panel `pre_year + 0:5`; product roles | Library |
| `merger_counterfactuals.R` | The engine. `specify(demand="blp", conduct="bertrand", output=FALSE)` (`:262-286`), with product = owner = tophold (`:114-115`). Parameter mapping (`:210-243`): alphaMean = β_rate + coefi·mean_shift, piDemog = coefi, demogCov = sd². Merger: every party product gets the acquirer's label, via `counterfactual(ownership=)` (`:567-595`). Network changes are raw δ shifts (`:480-538`). CS (`:377-405`): Σ_nodes w·log1p(H^σ)/alpha, **not truncated**, no brackets. At most one acquirer and one target product (`:315-326`) | Library; validated on a synthetic fixture |
| `estimate_mc.R` | Marginal cost from the Bertrand first-order conditions, every market, single-firm ownership; regressions | Stale input (`:34`, `sims_data_20260720`) |
| `cf_full_decomp.R` | Full decomposition; naive and prescient network scenarios (`:462-573`); produced the committed xlsx results | **Stops on load**: `RUN_CF=FALSE` (`:923`) and its checkpoint directory is missing (`:941`) |
| `run_ultimate_exercise*.R`, `ultimate_exercise_metrics.R` | Forward merger harm vs backward entry offset per event × county × horizon; `BRANCH_ENTRY_SAMPLE` = all / sdid / common | Only a 5-market subsample has been run (2026-09-18, before the current estimates) |
| `counterfactual_income.R` | Recomputes `income_center` (the metadata CSV is missing) | Works |
| `run_counterfactual_validation.R` | Synthetic fixture with old parameters (`:28-33`) | `load_all(../antitrust)`, which is master |

Other properties of the engine:
- Marginal cost comes from the first-order conditions (`calcMC`); it is not taken from the call report. It stays fixed
  after the merger unless cost synergies are applied.
- Rates and margins are tophold-year values, not county-specific.
- There is no branch-level logic anywhere. Divestiture flags (`event_market_flags.R`) are carried along but never used.

### 1.4 `antitrust/refactor`

- It is the `refactor` branch of the `antitrust` R package, in a local checkout of that package.
- The checkout is on **master** (1.0.1, a696625). The local `refactor` branch is at 0.99.42 and one commit behind
  `origin/refactor` (0.99.43). The two branches have diverged.
- The build that loads is **0.99.43.9000**, from the user R library, built 2026-11-20 from master commits. It passes the
  engine's capability check (≥ 0.99.40 and the required exports).
- It supports RCNL with demographics natively (piDemog, demogMean, demogCov, sigmaNest), and has `counterfactual(entry=)`.
  I did not check whether `entry=` works with `LogitBLP`.
- `output/.rlib` holds only synthdid. **So yes, a build is available here, but it is not literally the refactor branch.**

## 2. Feasibility checks on this machine

| Check | Result |
|---|---|
| R packages: data.table, duckdb, dplyr, tidyr, SQUAREM, fixest, Matrix, BB, collapse, parallelly, RPostgreSQL, arrow, zoo, nleqslv, synthdid, antitrust | All installed (R 4.5.2). antitrust 0.99.43.9000; synthdid 0.0.9 from `R_LIBS` |
| `build_demand_panel.R` with this project's env | **Runs, but not with this project's settings.** It honours only `SDID_THRIFTS` and `SDID_GEO`. The repo path (`:77`), output directory (branch_entry's `data/`), database host (`:83`), windows and income start (1998) are all fixed. With `SDID_THRIFTS=exclude` it would rewrite branch_entry's existing `_nothrift` files |
| Extended no-thrift panel vs this repo's SDID panel, 1998–2025 | The same 635,434 (fips, year, tophold) rows. rate, logn_branches and logn_markets are identical. **share and mkt_size differ** in 24% of rows (878 counties), because of the market-size window. Mean log income in 2010+ differs by −0.048 (zip-based vs IRS county fit) |
| This repo's SDID panel income | `mean_loginc` NA for 1995–2009 (IRS county data starts in 2010) |
| fsrdb income coverage (read-only SELECTs) | `irs_zip` 1998, 2001, 2002, 2004–2022. `irs_cnty` and `irs_county_returns_harmonized` 2010–2023. `bea_county_income[_harmonized]` 1969–2025 (per capita only) |
| `blp_micro.R`, `blp_micro_analytical.R` load and evaluate (3 states, 5.8k rows; harness evaluates up to the optimizer) | Objective at the reported (incomeXrate, nest) = 0.049 / 0.050, in about 1 s on 2 cores. Inversion error 1.9e-14 |
| Full standard panel (with thrifts), analytical script, 8 cores via `srun` | Load 17 s; **one objective evaluation 48–54 s**. 2SLS-weighted linear parameters at the reported θ: logn_branches 0.43 (matches), logn_markets −0.10 to −0.14, **rate −0.31 (2010–25), −0.04 (2010–23), −0.26 (2010–22) vs the reported 0.49** |
| `blp_long.R` on the extended no-thrift panel | Stops: one market (fips 10003, 2007) has a tophold with rate 374%, the share inversion overflows, and SQUAREM errors. Only 2 rows have rate > 15 (max elsewhere: 9.8). Dropping them, the objective evaluates (0.037 / 0.036 on 3-state (9.7k rows) and 6-state subsets) with inversion error 2e-14 |
| First-stage F, 12 excluded IVs (fixest, full panels) | bank_mkt_id + year: 691. fips + tophold + year: 573. Long panel with its FE: 403. Long panel, bank_mkt_id + year: 230. **1998–2009 only: 77**. Within R² ≤ 0.03 everywhere |
| Households with alpha_i ≤ 0 (quadrature mass, reported parameters) | 0.08% (short panel) to 0.15% (long panel), all at the high-income tail. This is where CS = log(1+H)/alpha_i blows up |
| Income break 2008→2009 (extended, estimation rows) | Mean log income 3.309 → 3.400; sd 1.054 → 0.980. The typical yearly change is about 0.02–0.03 |

**Why the long panel failed, and the options** (the README's list, updated):

1. **Data defect (new):** the rate outliers stop the run outright.
   - Fix: screen rates, e.g. rate > 15 → NA, or a third ÷10 in `build_sod_bank_cty_year.R:404-406`.
   - The same rows feed the SDID rate outcomes.
2. **Numerical gradients:** `blp_micro_analytical.R` already implements analytic gradients. The long panel should reuse
   that script with the long FE rather than `blp_long.R`.
3. **Weak and unstable identification of β_rate** (first-stage F of 77 before 2010; sign changes with the weight matrix
   and years). Options:
   - era-specific β_rate, i.e. rate × post-2009;
   - warm start from the short-panel θ.
4. **Income break 2008/2009.**
   - Year FE do not absorb it: income enters through alpha_i, not δ.
   - Options: let the income centering, or incomeXrate, differ by era; re-fit the 2009+ zip data on the pre-2009 brackets
     so the series is consistent; or estimate the eras separately.
5. **Micro moments exist for 2022 only.** The long panel identifies incomeXrate from 2022 alone. Consider adding
   1998–2007 SCF waves.

## 3. How divestitures would enter

### 3.1 Prospective: merger simulation with and without the divestiture

**Scenarios, per divested event × county, at pre-merger year T:**
- S0: no merger (observed T).
- S1: merger without remedy. All party products get the merged owner; this is the engine's `run_prospective_path`.
- S2: merger with the divestiture as ordered.
  - Split the divesting party's product into a *retained* part and a *divested* part. Use the branches in
    `divested_units.parquet` (`branch_id`, `deposits_millions`, `new_owner_tophold`) matched to `data/branches/events.parquet`
    and the branch panel at h = −1.
  - The divested part goes to the buyer: it merges into the buyer's product if the buyer is in the county (31 pairs), or
    becomes a new buyer product otherwise (160 pairs).
  - The merged firm's `n_branches` falls by the divested count.
  - The buyer's `n_branches` and `n_markets` rise, as δ shifts of β_br·Δlog(branches) and β_mk·Δlog(markets), the
    engine's `.network_shift` pattern.
- Re-solve Bertrand prices. Report CS by income bracket for S0, S1 and S2.

**What is needed beyond the engine:**
- An owner vector with three or more groups, and a party with two products. This relaxes `calibrate_pre_market`
  (`:315-326`) and the scalar `merged_owner` (`:567-580`).
- A δ for a new buyer product. Options:
  - (i) the divested branches keep the seller's ξ;
  - (ii) the buyer's tophold FE + county FE + year FE + β·x (needs the fips + tophold + year FE spec);
  - (iii) the δ observed after the sale ("prescient", as in `cf_full_decomp.R:517-538`).
- Marginal cost of the buyer's new product: the buyer's first-order-condition marginal cost elsewhere, or the seller's.
- CS for each node, mapped to income: log y_i = income_center + mean_shift + sd·z_i.
- Event × county inputs for **this repo's events**: the SDID stack's `event_pairs.parquet`, not `data_for_sims.R`, whose
  `in_sdid_sample` excludes divested events by construction.

**Coverage:** 52 divested events with the 2010+ panel; 156 with the 1998+ panel; 177 if income for 1997 is filled.

### 3.2 Retrospective: CS event study (question (a)'s design)

- Invert δ for **every county-year** of the stack's window. The donors (no-merger counties and, for design B, other merger
  counties) need it too.
- Compute CS per county-year and income bracket, holding the bracket definitions and parameters fixed.
- Add the results as outcomes in `10_fit.R`: designs A_all (divested vs not-divested cut, no-merger donors) and
  B_refmerger, with branch_entry's donor rule and no concentration conditioning.
- Outcomes, for example: log per-consumer CS by bracket, and the CS gap between brackets.
- This measures realized changes, including entry and the bank the divestiture created. It does not need conduct or cost
  assumptions.
- Coverage (h = −3..3, events with T = 2022 dropped by the fits):

  | Demand data from | Divested events | Non-divested events |
  |---|---|---|
  | 2010 | 41 | 997 |
  | 1998 | 108 | 2,159 |
  | 1995 | 170 | 2,477 |

### 3.3 Data needed and what exists

| Item | Prospective | Retrospective | Exists? |
|---|---|---|---|
| Demand estimates valid on the panel used | ✓ | ✓ | **No**: re-estimation needed (sections 2 and 5) |
| Demand panel over the window (share, rate, characteristics, IVs, income) | year T | T−2..T+4, all counties | 2010+ and 1998+ (branch_entry `data/`); **1995–1997: no income** |
| Market size consistent with this project's SDID panel | — | ✓ (same donors and outcomes) | No (window-dependent; section 2) |
| Divested branches, deposits, buyer, timing | ✓ | event flag only | Yes: `data/divested_units.parquet` (1,854 units, all with `branch_id`; 1,562 with `year_post` and new owner; 1,798 with deposits); `data/branches/events.parquet` (794 events). **Still being cleaned** |
| Event × county parties, divested flag, order link | ✓ | ✓ | Yes: `data/sdid/<tag>/{event_pairs,divested_events}.parquet` |
| Branch → tophold × county at h = −1 | ✓ | — | Yes: `data/branches/branch_panel.parquet` |
| Marginal cost and margins at T | ✓ | — | dpst_margin is in the panel; marginal cost comes from the first-order conditions inside `specify()` |
| CS by income bracket code | ✓ (engine change) | ✓ (`estimate_cs.R` change) | Removed in 24152dc; to restore |

## 4. Recommended port approach

**Principle:** as for the SDID step, source branch_entry's code with env-var parameters, and keep this project's
deviations in this repo. Changes in branch_entry are backward-compatible: defaults reproduce its builds and estimates, and
each change is listed below.

### 4.1 Changes in branch_entry (only these; each default-preserving)

| File | Change | Why |
|---|---|---|
| `code/demand/build_demand_panel.R` | Env vars `DEMAND_DATA_DIR` (default `<repo>/data`), `DEMAND_START_YEAR` (default 2009 or 1997 by mode), `DEMAND_SOD_TABLE`; use `db_connect()` (`SDID_DB_*`); repo path from the script location | Write into this repo; this project's window |
| `code/demand/build_income_zipbased.R` | Optional `start_year` (default 1998) and an optional back-cast before 1998 (e.g. BEA per-capita growth with sd held at 1998), off by default | T = 1997–1999 |
| `code/build_sod_bank_cty_year.R` | Optional rate screen (default off) | The 374% rows. Turning it on changes the panel, so it stays opt-in for branch_entry |
| `code/demand/blp_micro_analytical.R` | Env vars `BLP_PANEL`, `BLP_OUT_DIR`, `BLP_FE` (default fips,tophold,year), `BLP_YEARS`, `BLP_START`, `BLP_RATE_MAX`; `use_cores` from `SDID_CORES` with a floor of 1; wrap the estimation in `if (sys.nframe() == 0)` so the functions can be sourced | One canonical estimator for the short and long panels (analytic gradients) |
| `code/demand/estimate_cs.R` | Repo-relative paths; env vars for estimates, panel and output; optional bracket output (`CS_BRACKETS`, default off) restored from 24152dc^, using the quadrature weights and the alpha truncation | CS by income |
| `code/merger_counterfactuals.R` | `.blp_consumer_surplus()` also returns per-node CS and log income (an extra list element); add a full-owner-vector path next to the scalar `merged_owner` | Brackets; a three-owner divestiture case |

Each change is verified by rerunning the branch_entry default and diffing against the existing outputs (panel parquet
md5 / `all.equal`, objective value at the committed θ), plus `testthat` in `code/sdid` and the counterfactual tests.

### 4.2 Files in this repo

| File | Step | Runs on |
|---|---|---|
| `code/env.sh` | add `DEMAND_*`, `BLP_*`, `CS_*` (paths under `data/blp/<tag>/`, `output/blp/<tag>/`) | — |
| `code/40_demand_panel.sh` | branch_entry `build_demand_panel.R extended` with this window and `SDID_THRIFTS=exclude`, into `data/blp/` | login node (database) |
| `code/41_demand_estimate.R` | source the estimator; diagnostics first (first-stage F by era; objective profile on a θ grid); then estimation | `srun` (file-only) |
| `code/42_cs.R` | δ inversion and CS by bracket for every county-year → `data/blp/<tag>/cs_cty_year.parquet` | `srun` |
| `code/spec.R`, `code/10_fit.R` | CS outcomes appended to `OUTCOMES`; a county outcome file = branch_entry's `cty_outcomes` + CS columns | `srun` |
| `code/45_sim_inputs.R`, `code/46_divest_sims.R` | prospective S0/S1/S2 per divested event × county, through the engine | `srun` |
| `code/run_all.sh` | steps `demand`, `blp`, `cs`, `sims` | — |

### 4.3 Order of work

1. Panel: build this project's demand panel (shares must match the SDID panel; income through 1995 per Q3).
2. Diagnostics on the panel (an hour or so on `srun`): first-stage F, objective along incomeXrate and nest, sensitivity of
   β_rate to the weight matrix and the era.
3. Estimation (hours, `srun --cpus-per-task=30 --mem=90g`), per Q2.
4. CS by bracket (2–4 h), then the SDID CS fits with designs A and B.
5. Prospective sims for the divested events.

### 4.4 Verification checks

- The panel equals this repo's SDID panel on every shared column, including share and mkt_size (`all.equal`), and equals
  branch_entry's `_extended_nothrift` on rate and characteristics.
- The inversion reproduces observed shares to 1e-12 in every market; there are no non-finite δ.
- Estimation: converged, with the gradient norm reported; the same optimum from at least 2 starting values;
  β_rate > 0; the fit of the micro moments reported; the short-panel re-estimate compared with the committed one.
- CS: the bracket shares of quadrature mass sum to 1; the truncated mass is reported per bracket; aggregate CS equals
  `estimate_cs.R`'s for the same parameters.
- Sims: S1 equals the engine's existing `merger_ownership` state; S2 with zero divested branches equals S1; every
  divested branch is assigned exactly once.
- Each result records its divestiture snapshot.

## Decisions so far (2026-12-23)

| Question | Decision |
|---|---|
| Q1 approach | (c) Both: the retrospective CS event study first, then the prospective merger simulation. |
| Q2 demand panel | (b) Fix the long panel: rate screen, analytic gradients, warm start from a re-estimated 2010+ panel; separate eras as the fallback. |
| Q3 income before 1998 | **Hybrid (for now), replacing the options below:** the county mean of household income from BEA per-capita income in **every** year (one consistent series from 1969, which also removes the IRS 2008/2009 bracket break). The spread (sd of log income) comes from the IRS fit from 1998, held at each county's 1998 value before that. This deviates from branch_entry's demand panel, which uses the IRS fit for both. Before adopting it: compare BEA- and IRS-based means over 1998–2025, and check that the demand estimates are stable. |
| Q4–Q11 | Open. |

## 5. Open design questions for the lead

**Q1. Prospective simulation or retrospective CS event study?**
- (a) Prospective only: the same merger with and without its divestiture. Needs conduct, cost and buyer-δ assumptions.
- (b) Retrospective only: CS by bracket as an SDID outcome, designs A/B of question (a).
- (c) Both: retrospective as the headline, prospective for the within-merger counterfactual.
- *Recommendation: (c), retrospective first.* It reuses question (a)'s design and judges the remedy against mergers that
  needed none. The simulation then adds the "same merger, no remedy" case that no retrospective comparison can provide.

**Q2. Which demand panel and estimates?**
- (a) Re-estimate the 2010+ panel (no thrifts) and use it for all years.
- (b) Fix the long panel: rate screen, analytic gradients, warm start from (a).
- (c) Estimate the eras separately (1998–2009 and 2010–2025) with the same specification.
- (d) Limit the study to 2010+ (41–52 divested events).
- *Recommendation: (b), with (c) as the fallback if β_rate stays unstable.* Run (a) first; it is needed anyway, for the
  starting values and as a check against the committed estimates.

**Q3. Income before 1998 (62 divested events at T = 1997–1999; 21 for the simulation)?**
- (a) Drop them; events start at T = 2000.
- (b) Back-cast mean log income with county BEA per-capita income growth, holding sd at 1998.
- (c) Extend the zip fit's own backward trend projection to 1995.
- (d) Ingest IRS SOI county data before 1998 into fsrdb.
- *Recommendation: (b), with (a) as a sensitivity check.*

**Q4. Fixed effects of the demand model?**
- (a) fips + tophold + year: the committed estimates' specification. It can also predict δ for a buyer new to a county.
- (b) bank_mkt_id + year: `blp_micro.R` and the README.
- (c) The long panel's tophold + (bank × county × era) + year.
- *Recommendation: (a)*, unless branch_entry treats (b) as canonical. The FE choice should be the same in both projects.

**Q5. Income brackets?**
- (a) Above or below the national median: the old `estimate_cs.R` default.
- (b) National quintiles of household log income, re-drawn each year.
- (c) Within-county quantiles.
- (d) Fixed real-dollar cut-offs.
- *Recommendation: (b).* It is comparable across counties and robust to the 2008/2009 level break; (a) can be reported too.

**Q6. Households whose rate coefficient alpha_i ≤ 0 (top income tail, about 0.1% of mass)?**
- (a) Truncate at alpha_i ≥ 0.01 and renormalize, as `estimate_cs.R` does.
- (b) No truncation, as the simulation engine does.
- (c) Report the top bracket in utility units.
- *Recommendation: (a), in both approaches*, with the truncated mass reported by bracket.

**Q7. Market size?**
- (a) This project's window (1994 burn-in), so shares match question (a)'s outcomes.
- (b) branch_entry's 1998+ extended definition.
- *Recommendation: (a).*

**Q8. Comparisons for the CS outcomes?**
- (a) The same as question (a): A_all with the divested cut, and B_refmerger.
- (b) B only.
- (c) In the simulation: S2 vs S1 vs S0 per event.
- *Recommendation: (a) for the retrospective, (c) for the simulation.* No conditioning on concentration in either.

**Q9. δ for the buyer's new product in the simulation?**
- (a) The divested branches keep the seller's ξ.
- (b) The buyer's fixed effects + county + year + β·x (needs Q4(a)).
- (c) The δ observed after the sale ("prescient").
- *Recommendation: (b) as the base case*; (a) and (c) as bounds.

**Q10. Market for the simulation?**
- (a) County, as in branch_entry.
- (b) The Federal Reserve banking market the order was written for (`market_key` in the units file).
- *Recommendation: (a), for reuse.* Note that the Board's screen and remedies were sized on (b).

**Q11. antitrust build?**
- (a) The installed 0.99.43.9000, built from master.
- (b) The actual `refactor` branch (0.99.43).
- (c) master 1.0.1.
- *Recommendation:* use whichever branch_entry's sims are meant to run on. Record its version in the outputs.
