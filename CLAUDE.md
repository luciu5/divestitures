# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Purpose

Investigate the effects of Board-order bank merger divestitures, in two parts:

- **(a) Mitigation:** how well do Board-order divestitures offset the anticompetitive effects of a merger?
- **(b) Divested-asset outcomes:** how well did the divested branches or assets do after the divestiture? Not started.

Part (a) reuses the stacked synthetic DiD (SDID) of `../branch_entry`. **Stick to branch_entry's design everywhere except
the deviations the user chose:**
- **Treated group:** overlap counties with a board-ordered divestiture at h = 0, 1. branch_entry drops these.
- **Reference group 1 (mergers without a divestiture), two designs:**
  - A: all events against branch_entry's donors, compared by the divested cut;
  - B: non-divested merger counties of the same T as the donors.
- **Window:** extended back to 1994.

Reference group 2 (no merger) is branch_entry's donor rule unchanged. Don't add controls or sample restrictions of your
own. The user rejected comparing divested and non-divested mergers at equal concentration (ΔHHI or HHI as a control, or a
screen).

## Sibling projects (separate repos; read these first)

- `../boardorders` — builds the Board-order and DOJ divestiture data. Start with `AI_HANDOFF.md`; deliverables are in
  `deliverables/` (`FLAGS_GUIDE.md` explains the columns).
  - Branch-level `buyer_rssd` is the owner traced in SOD after the sale, not the documented buyer (that is `remedy_buyer_*`).
  - Some values are withheld in the public snapshot. Do not edit or fill them.
  - **The divestiture data is being actively cleaned**: counts and treated sets will change. Rerun the `divestitures` step,
    and say which snapshot (`data/divestitures_snapshot.json`) a result comes from.
- `../../policy/fsrdb` — the shared PostgreSQL `fsr` database. Read its `CLAUDE.md` and `AGENTS.md` (binding rules; Goal 5 =
  DIVESTITURES). This project only reads from it.
- `../branch_entry` — the SDID pipeline (`code/sdid/`: `README.md`, `docs/methods.md`, `R/spec.R` for the donor rule). This
  project calls its build steps and estimator. Its window is set by `SDID_PANEL_START`, `SDID_PANEL_END`,
  `SDID_EVENT_YEARS`, `SDID_TYPOLOGY_START` and `SDID_SOD_TABLE`. Changes there must stay backward-compatible: the defaults
  must reproduce branch_entry's own builds.

## Pipeline

```bash
code/run_all.sh                          # divestitures -> data -> refmerger -> fit
code/run_all.sh refmerger fit            # selected steps
SDID_OUTCOMES=hhi DIV_VARIANTS=A_all code/run_all.sh fit   # one outcome, one variant (cached by content)
```

`code/env.sh` holds every setting, and each can be overridden from the environment:
- **Paths:** `data/sdid/<tag>/`, `output/sdid/<tag>/`.
- **`SDID_TAG`.**
- **Window:** panel 1994 (burn-in) to 2025, events T = 1997–2022.
- **`SDID_THRIFTS=exclude`.**
- **`DIV_YEAR`:** the divestiture timing. `post` (default, branch_entry's rule) uses `year_post`, the first SOD year showing
  the new owner. `sale` is a sensitivity check that also dates units without an observed new owner.
- **`DIV_MATCHED_ONLY=1`:** only divested events linked to their own merger's order.
- **`R_LIBS`:** points to branch_entry's `output/.rlib`, where `synthdid` 0.0.9 lives (GitHub only).

Steps:
1. **`divestitures`** (`code/01_divestitures.R`) — reads fsrdb's `boardorders.overlap_divestitures_county_year` and
   `overlap_branches`. Writes `data/divestitures_board_order.parquet` (fips × year counts, branch_entry's input format),
   `data/divested_units.parquet` (units with their order's parties) and the snapshot fingerprint.
2. **`data`** — branch_entry's `sdid/run_all.sh panel bank typology stack outcomes profile events`, run on this repo's
   paths and window.
3. **`refmerger`** (`code/02_refmerger_stack.R`) — writes:
   - `divested_events.parquet`: the divested flag, and the link of each divested event to an order of its own parties;
   - `output/sdid/<tag>/divested_event_check.csv`;
   - the design-B stack `stack_refmerger.parquet`: non-divested merger counties of the same T as donors. Two donor-rule
     columns are adapted, because these donors are merger counties themselves: the distance is to other *divested* counties
     of the same T, and the HHI gaps use each county's own HHI.

   It stops if the stack was built from a different divestiture file.
4. **`fit`** (`code/10_fit.R` + `code/spec.R`) — branch_entry's `sdid_stack_weights()`, `estimate_cut()`, outcome registry
   and cuts (ΔHHI ≥ 100, true entry at h = 0, 1), for two variants:
   - `A_all` (plus the divested cut);
   - `B_refmerger`.

   A cut with a single level among the fitted events is skipped, with a message. Results go to
   `output/sdid/<tag>/<variant>/`. The script stops if `divested_events.parquet` doesn't match the stack.

The outcomes are branch_entry's. Its rivals' rates exclude the parties' *successors* (banks taking over their branches), and
its entry counts are true entry only. Neither sees the bank a divestiture creates or strengthens.

## Environment quirks

- The Bash sandbox blocks the database host and writes inside this repo. Run DB steps and builds with the sandbox disabled.
- Compute nodes can't reach the database, so steps that query it run on the login node: the
  divestitures step and branch_entry's 01–04. The fits only read files and can go through `srun`
  (`code/run_all.sh -s "srun --cpus-per-task=14 --mem=64g" fit`).
- branch_entry's tests: `cd ../branch_entry/code/sdid && R_LIBS=../../output/.rlib Rscript -e 'testthat::test_dir("tests/testthat")'`
  (outside the sandbox).

## Layout

- `code/` — source code
- `doc/` — documentation
- `output/` — results (git-ignored)
- `data/` — symlink to the project's scratch directory (git-ignored); all data lives there
