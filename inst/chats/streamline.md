# Streamline foundrShiny Data Flow

**Prompt:**

This package is set up to read data (`traitData`, `traitSignal`, `traitStats` and optional `traitModule`) from RDS files. As these files become larger, the app slows down substantially. I want to adopt something similar to <https://github.com/AttieLab-Systems-Genetics/AttieLab-QTL-Viewer-deployment/blob/main/DEVELOPER.md>,
which uses an S3-backed data abstraction layer. I'd like to use the same tools and approach as that repo. I will actually use the same S3 bucket as that repo.
Craft an implementation plan and save it in this file.

---

# Implementation Plan: S3-Backed Lazy Data Layer for `foundrShiny`

## 1. Problem Diagnosis & Multi-Repository Architecture

### Current Bottlenecks
1. **Eager Monolithic RDS Loading**: Study apps (e.g., `FounderDietStudy/deploy/*/app.R`, `FounderCalciumStudy`, and `foundrSetup()` / `inst/shinyApp/TraitData.R`) read entire `<instance>Data.rds`, `<instance>Signal.rds`, `<instance>Stats.rds`, and `traitModule.rds` files into memory at startup. As omics datasets (e.g., `LivRna`, `LivMet`, `PlaMet0`, `PlaMet120`) grow, startup latency, Posit Connect bundle size, and per-process RAM balloon.
2. **Full-Table Scans for Narrow Queries**:
   - `mainParServer` only needs `unique(dataset)` and `unique(term)` for UI dropdowns, yet currently requires the full `traitStats` table in memory.
   - `panelServer` scans the entire `traitSignal` table via `timetraitsall(traitSignal)` at session start just to decide whether to show the `Times` tab.
   - `traitTableServer` and `timeTableServer` only query 1 to a few selected traits at a time from `traitData` (the largest object), yet hold all individual mouse observations for all traits in RAM.
   - `traitOrderServer`, `statsServer`, `contrastTableServer`, and `contrastGroupServer` operate on one or a few selected `main_par$dataset` values at a time.
3. **Tight Coupling to Bundled / Mounted Local Files**: Deployment bundles currently copy large `.rds` files directly into `deploy/<StudyApp>/` or rely on mounted UW Research Drive paths (`~/founder_diet_study/HarmonizedData`).

### Generic Package vs. Data-Specific Study Repositories
Unlike `AttieLab-QTL-Viewer` (which targets a single DO dataset), `foundrShiny` is a **generic, reusable R package** powering multiple independent study repositories (notably `FounderDietStudy`—with `FounderDietStudy` and `FounderLiverDietStudy` apps—and `FounderCalciumStudy`). All conventions, defaults, and deployment recipes in `foundrShiny` must therefore be **study-agnostic and illustrative**, while study-specific configuration and scoping live in each data-specific repository:

| Responsibility | `foundrShiny` (Generic Package) | Data-Specific Repos (`FounderDietStudy`, `FounderCalciumStudy`, ...) |
| --- | --- | --- |
| **Data Abstraction Layer** | Provides `foundr_config()`, `local_path()`, `s3_io`, `s3_cache`, `fst_rows`, `prewarm_on_boot()`, and `foundr_store` accessors. | Calls `foundrShiny::foundrStore()` (or `foundrSetup()`) in `app.R`; never hardcodes S3 or filesystem logic. |
| **Data Preparation** | Provides generic conversion helper `foundr_build_fst_store()` + illustrative CLI script (`inst/scripts/prepare_foundr_fst.R`). | Runs study-specific harmonization (`DataHarmony.Rmd`, etc.), invokes `foundr_build_fst_store()`, and syncs output to its own S3 prefix. |
| **S3 Prefix & Scoping** | Reads `FOUNDR_S3_PREFIX` and optional `FOUNDR_DATA_SUBSET` from env vars (no study names hardcoded). | Sets its own prefix in the shared bucket (e.g., `FounderDietStudy/`, `FounderLiverDietStudy/`, `FounderCalciumStudy/`) and any study-specific dataset subsetting or `customSettings` (`condition`, `group`, `entrykey`, `help.md`). |
| **Deployment Recipes** | Provides **generic templates** (`inst/deploy/posit_connect/`, `inst/deploy/docker/`, `.env.example`) and documentation. | Maintains concrete `deploy/<AppName>/app.R`, `renv.lock`, `manifest.json`, and Posit Connect **Vars** / Docker `.env` files. |

### Target Toolset (Aligned with `AttieLab-QTL-Viewer` & `AttieLab-QTL-Viewer-deployment`)
- **Storage & I/O**: `paws.storage` (S3 client), `filelock` (multi-process cache locking), `fst` + `data.table` (fast columnar reads and contiguous row-range slicing), `future` / `future.apply` / `promises` (parallel boot pre-warming and optional async work).
- **Backend Abstraction**: Single `local_path("relative/key")` API dispatching transparently between `backend = "local"` (local disk) and `backend = "s3"` (shared S3 bucket + local LRU disk cache with ETag freshness checks).
- **Per-Dataset FST Partitioning + Row-Index Sidecars (`*_rows.fst`)**: Split monolithic RDS files into per-dataset `.fst` files sorted by `trait`, paired with `*_rows.fst` row-index sidecars (`trait`, `.row_min`, `.row_max`) for O(1) random-access slicing of individual traits, plus tiny pinned metadata files for instant UI boot.
- **Backward Compatibility**: Preserve full compatibility with legacy in-memory `traitData`, `traitSignal`, `traitStats`, and `traitModule` objects so existing study apps and standalone `*App()` test harnesses continue to work unchanged.

---

## 2. Shared S3 Bucket Layout & Configuration

### Sharing the Existing S3 Bucket
Study apps built on `foundrShiny` reuse the same S3 bucket, endpoint, region, path-style setting, and IAM pattern as `AttieLab-QTL-Viewer-deployment`, isolated by study/app name via `FOUNDR_S3_PREFIX`.

Illustrative prefixes in the shared bucket (configured per study repo, never hardcoded in `foundrShiny`):
- `FounderDietStudy/` (full Founder Diet Study app)
- `FounderLiverDietStudy/` (Liver-focused Founder Diet Study app)
- `FounderCalciumStudy/` (Founder Calcium Study app)

### Environment Variables (`FOUNDR_*`)
Mirror `AttieLab-QTL-Viewer`'s `QTLAPP_*` convention with generic `FOUNDR_*` names (keeping `AWS_*` identical so credentials are shared seamlessly):

| Variable | Default | Description |
| --- | --- | --- |
| `FOUNDR_DATA_BACKEND` | `local` | Storage backend: `local` or `s3`. |
| `FOUNDR_DATA_ROOT` | `"."` | Root directory when `backend=local` (overridden by study app or env). |
| `FOUNDR_S3_BUCKET` | *(none)* | Shared S3 bucket name (required when `backend=s3`). |
| `FOUNDR_S3_PREFIX` | `""` | Study/instance prefix in the shared bucket (e.g., `FounderDietStudy/`). |
| `FOUNDR_S3_ENDPOINT` | *(AWS default)* | HTTPS URL for on-prem MinIO/Ceph/UW S3 endpoint. |
| `FOUNDR_S3_REGION` | `us-east-1` | S3 region (falls back to `AWS_DEFAULT_REGION`). |
| `FOUNDR_S3_FORCE_PATH_STYLE` | `true` | Path-style URLs for MinIO/Ceph compatibility. |
| `AWS_ACCESS_KEY_ID` | *(none)* | S3 access key (encrypted in Posit Connect Vars / `.env`). |
| `AWS_SECRET_ACCESS_KEY` | *(none)* | S3 secret key (encrypted in Posit Connect Vars / `.env`). |
| `FOUNDR_CACHE_DIR` | `file.path(tempdir(), "foundr_cache")` | On-disk cache directory (`/cache` in Docker; `/tmp/foundr_cache` on Connect). |
| `FOUNDR_CACHE_MAX_GB` | `10` | Disk cache cap before LRU eviction of unpinned files. |
| `FOUNDR_ETAG_CHECK_MODE` | `on_stale` | Cache freshness mode: `never`, `on_stale`, or `always`. |
| `FOUNDR_ETAG_CHECK_TTL_SECONDS` | `600` | ETag re-verification TTL for `on_stale` mode. |
| `FOUNDR_PREWARM` | `true` | Pre-fetch small pinned metadata and index files on boot. |
| `FOUNDR_FUTURE_WORKERS` | `4` | Parallel background workers for S3 prefetching. |
| `FOUNDR_DATA_SUBSET` | `""` | Optional comma-separated list of dataset keys to expose (set by study repo if needed; empty = all datasets in `manifest.csv`). |

### Standard Study Prefix Layout (Generic Schema)
Each study prefix under `FOUNDR_S3_PREFIX` (or `FOUNDR_DATA_ROOT` in `local` mode) follows the same generic directory schema:

```text
<FOUNDR_S3_PREFIX>/
├── manifest.csv                 # Pinned: dataset registry, row counts, file availability flags
├── datasets.rds                 # Pinned: named vector/list mapping dataset keys to display titles
├── terms_index.rds              # Pinned: unique statistical terms (for mainParServer order_choices)
├── timetraits_index.rds         # Pinned: precomputed foundr::timetraitsall() table (may be empty)
├── help.md                      # Pinned (optional): rendered help documentation for About tab
└── datasets/
    ├── <DatasetA>/
    │   ├── Data.fst             # Sorted by `trait`
    │   ├── Data_rows.fst        # Sidecar: trait, .row_min, .row_max
    │   ├── Signal.fst           # Sorted by `trait`
    │   ├── Signal_rows.fst      # Sidecar: trait, .row_min, .row_max
    │   ├── Stats.fst            # Sorted by `term`, `p.value`
    │   └── Module.rds           # Optional: WGCNA nested list for this dataset only
    ├── <DatasetB>/
    │   └── ...
    └── ...
```

*(For example, in `FounderDietStudy/`, `<Dataset*>` are `Physio`, `LivRna`, `LivMet`, `PlaMet0`, etc.; in `FounderCalciumStudy/`, `<Dataset*>` are `calcium`, `protein`, `basal`.)*

**Why this layout solves the slowdown:**
- Boot reads only ~5 tiny pinned files (< 1–2 MB total) instead of hundreds of MBs of RDS.
- Selecting a dataset loads only that dataset's `Stats.fst` (fast binary columnar read).
- Viewing a trait in `traitTableServer` reads only the exact row slice `[.row_min, .row_max]` from `datasets/<ds>/Data.fst` and `datasets/<ds>/Signal.fst` via `fst::read_fst(..., from = ..., to = ...)`.
- `traitModule` stays `.rds` (nested R list of WGCNA structures), partitioned per dataset and fetched lazily only when the user opens **Contrasts → Module/Group** for that dataset. Studies without modules (e.g., `FounderCalciumStudy`) simply omit `Module.rds` (`has_module = FALSE` in `manifest.csv`).

---

## 3. Data Abstraction Layer (New Files in `foundrShiny/R/`)

Mirror the 5-file data layer from `AttieLab-QTL-Viewer`, using explicit `pkg::func()` namespacing throughout:

```mermaid
flowchart TD
    Module["foundrShiny Module (traitTableServer, corTableServer, etc.)"] --> Provider["R/data_provider.R<br/>(get_trait_data / get_trait_signal / get_trait_stats / get_trait_module)"]
    Provider -->|Legacy in-memory df/list| DirectMem["Filter existing R object"]
    Provider -->|Lazy foundr_store| FstSlice["R/fst_rows.R<br/>(read_fst_traits via *_rows.fst)"]
    FstSlice --> LocalPath["R/data_source.R<br/>(local_path / data_exists)"]
    LocalPath -->|FOUNDR_DATA_BACKEND = local| LocalFS["Read from FOUNDR_DATA_ROOT"]
    LocalPath -->|FOUNDR_DATA_BACKEND = s3| Cache["R/s3_cache.R<br/>(filelock + .foundr_cache_index.rds + LRU)"]
    Cache -->|Miss or stale ETag| S3IO["R/s3_io.R<br/>(per-PID paws.storage::s3 client)"]
    S3IO --> Bucket["Shared S3 Bucket (FOUNDR_S3_PREFIX)"]
```

### New Package Source Files
1. **`R/config.R`**
   - Package-private `.foundr_cfg_env` environment.
   - `foundr_config()` and `foundr_config_refresh()` resolving all `FOUNDR_*` / `AWS_*` env vars once at startup with validation and startup logging (never printing secrets).
2. **`R/s3_io.R`**
   - Per-PID `paws.storage::s3()` client memoized in `.foundr_s3_client_env` (critical so `future::multisession` workers never inherit dead curl external pointers).
   - `s3_head(rel_key)`, `s3_get_to_path(rel_key, dest)` (atomic write to `<dest>.part.<pid>` + `file.rename()`, 3x exponential backoff, 404/NoSuchKey fast-fail), and `s3_list(rel_prefix, pattern)`.
3. **`R/s3_cache.R`**
   - Disk cache mirroring relative keys under `FOUNDR_CACHE_DIR`.
   - Index stored in `.foundr_cache_index.rds` guarded by `filelock::lock()` on `.foundr_cache_index.lock` (30s timeout, safe across parallel Shiny workers).
   - `cache_get()`, `cache_put()`, `cache_touch()`, `cache_pin()`, and `.evict_lru_locked()` enforcing `FOUNDR_CACHE_MAX_GB` while preserving pinned metadata/sidecar files.
4. **`R/data_source.R`**
   - Public API: `local_path(rel_key, must_exist = TRUE)`, `data_exists(rel_key)`, `as_rel_key(path)`, `resolve_data_path(path_or_key)`.
   - Handles `local` vs `s3` dispatch, ETag re-verification (`never` / `on_stale` / `always`), and skips `cache_touch()` writes in `never` mode to avoid lock contention during rapid FST slices.
5. **`R/fst_rows.R`**
   - `create_fst_rows_index(fst_path, key_col = "trait")`: verifies sort order by `trait`, computes contiguous `(.row_min, .row_max)` per `trait`, writes `<stem>_rows.fst`.
   - `read_fst_traits(fst_rel_key, traits, columns = NULL)`: resolves both sidecar and main FST via `local_path()`, looks up `(.row_min, .row_max)` for each requested trait, and reads only those row ranges via `fst::read_fst(..., from = ..., to = ...)`.
   - In-memory memoization of small `*_rows.fst` sidecars per process.
6. **`R/prewarm.R`**
   - `prewarm_on_boot(parallel = TRUE)`: on `s3` backend, fetches and pins `manifest.csv`, `datasets.rds`, `terms_index.rds`, `timetraits_index.rds`, and `help.md` (if present), then optionally prefetches `datasets/*/*_rows.fst` in parallel using `future.apply::future_lapply()`. No-op on `local` backend.
7. **`R/data_provider.R`**
   - Defines an S3 class `foundr_store` created by `foundrStore(data_subset = NULL)` encapsulating manifest metadata (respecting `data_subset` or `FOUNDR_DATA_SUBSET`) and lazy accessors.
   - Unified accessor helpers that accept **either** a `foundr_store` **or** a legacy in-memory `data.frame`/`list`:
     - `get_dataset_names(x)`
     - `get_order_terms(x)`
     - `get_timetraits(x, datasets = NULL)`
     - `get_trait_stats(x, datasets = NULL, datatraits = NULL)`
     - `get_trait_signal(x, datasets = NULL, datatraits = NULL)`
     - `get_trait_data(x, datatraits)`
     - `get_trait_module(x, dataset)`
   - Bounded in-memory per-process cache for recently read per-dataset `Stats.fst` / `Signal.fst` tables so switching tabs doesn't re-read disk repeatedly.
8. **`R/build_fst_store.R`**
   - Exported generic builder `foundr_build_fst_store(traitData, traitSignal, traitStats, out_dir, traitModule = NULL, datasets = NULL, help_path = NULL, compress = 50)` so any study repo (`FounderDietStudy`, `FounderCalciumStudy`, etc.) can convert its harmonized objects into the standard FST store layout in one function call.

---

## 4. Generic Preprocessing Utility & Study-Repo Workflow

In `foundrShiny`, provide:
- `foundr_build_fst_store()` (in `R/build_fst_store.R`) — takes in-memory harmonized objects or paths to RDS files, splits by `dataset`, sorts `Data` and `Signal` by `trait`, writes `Data.fst`, `Signal.fst`, `Stats.fst` (`compress = 50`), builds `Data_rows.fst` and `Signal_rows.fst`, writes optional per-dataset `Module.rds`, and generates `manifest.csv`, `terms_index.rds`, `timetraits_index.rds`, and `datasets.rds`.
- `inst/scripts/prepare_foundr_fst.R` — thin, generic CLI wrapper showing how a study repo converts RDS files in `<input_dir>` to `<output_dir>` with `--dry-run` and `--datasets` flags.

In each **data-specific study repository** (e.g., `FounderDietStudy`, `FounderCalciumStudy`):
1. Run harmonization as usual (e.g., `DataHarmony.Rmd`).
2. Call `foundrShiny::foundr_build_fst_store(...)` targeting a local staging directory (e.g., `staging/FounderDietStudy/`).
3. Sync to the study's prefix in the shared S3 bucket:
   ```bash
   aws s3 sync staging/FounderDietStudy/ s3://<shared-bucket>/FounderDietStudy/ --delete
   ```
   *(or `rclone sync` / `mc mirror` for UW on-prem S3 / MinIO).*

---

## 5. Module-by-Module Migration Plan

Every module keeps its existing signature (`traitData`, `traitSignal`, `traitStats`, `traitModule`, `customSettings`) so both `foundrServer()` and direct `panelServer()` callers (as used in `FounderDietStudy/deploy/*/app.R`) work seamlessly with either legacy in-memory objects or a `foundr_store`.

| File | Current Behavior | Updated Behavior |
| --- | --- | --- |
| `R/foundrSetup.R` & `inst/shinyApp/TraitData.R` | Eagerly reads full RDS files into `globalenv()`. | Add `use_store = TRUE` mode (calling `foundr_config()`, `prewarm_on_boot()`, `foundrStore()`) while preserving legacy RDS loading when `use_store = FALSE`. Keep `foundrSetup()` generic (no study-specific defaults hardcoded). |
| `R/foundrApp.R` | Passes static objects into `foundrServer()`. | Accept a `foundr_store` (either via a `store` argument or passed in place of `traitData`/`traitSignal`/`traitStats`/`traitModule`) and forward to `panelServer()`. |
| `R/panelApp.R` | Calls `timetraitsall(traitSignal)` eagerly at session start. | Call `get_timetraits(traitSignal)` (reads tiny pinned `timetraits_index.rds` in <1 ms). |
| `R/mainParApp.R` | Reads `unique(traitStats$dataset)` and `order_choices(traitStats)`. | Use `get_dataset_names(traitStats)` and `get_order_terms(traitStats)` from pinned metadata. |
| `R/traitOrderApp.R` | Filters full `traitStats` by `main_par$dataset` or `keepDatatraits()`. | Call `get_trait_stats(traitStats, datasets = main_par$dataset, datatraits = keepDatatraits())`. |
| `R/statsApp.R` | Filters full `traitStats` by `main_par$dataset`. | Call `get_trait_stats(traitStats, datasets = main_par$dataset)`. |
| `R/traitTableApp.R` | Calls `foundr::subset_trait_names(traitData, key_trait())` and `foundr::traitSolos(traitData, traitSignal, trait_names(), ...)`. | Fetch only selected `trait_names()` slices via `get_trait_data(traitData, trait_names())` and `get_trait_signal(traitSignal, datatraits = trait_names())` before passing to `foundr::traitSolos()`. |
| `R/corTableApp.R` & `R/foundr_helpers.R` | `datasets <- unique(traitSignal$dataset)`; `cor_table()` runs `select_data_pairs(traitSignal, ...)` on full `traitSignal`. | Use `get_dataset_names(traitSignal)` for UI choices; in `cor_table()`, fetch only the key trait slice + `Signal.fst` for selected `reldataset` via `get_trait_signal()`, then call `foundr::bestcor()`. Wrap `cors_table` reactive with `shiny::bindCache()`. |
| `R/contrastApp.R`, `R/contrastTableApp.R`, `R/contrastGroupApp.R` | Passes full `traitSignal`, `traitStats`, `traitModule`; computes `timetraitsall()` on `traitSignal`. | Use `get_timetraits(traitSignal, datasets)` for time-trait check; fetch per-dataset `Signal.fst` & `Stats.fst` in `contrastTableServer` (wrapped with `shiny::bindCache()`); lazy-load `get_trait_module(traitModule, dataset)` in `contrastGroupServer`. |
| `R/timeApp.R`, `R/timeTableApp.R`, `R/timeTraitsApp.R`, `R/timePlotApp.R` | Scans full `traitSignal` with `timetraitsall()`; passes full `traitData`/`traitSignal`/`traitStats` to `foundr::traitTimes()`. | Use `get_timetraits(traitSignal)` for time-trait discovery; fetch only the selected time traits' slices via `get_trait_data()`, `get_trait_signal()`, and `get_trait_stats()` before calling `foundr::traitTimes()`. |
| `R/aboutApp.R` | Reads `customSettings$help` from local path. | Resolve `customSettings$help` via `local_path("help.md", must_exist = FALSE)` when backed by a `foundr_store` (or keep literal path if local file exists). |

### Additional Shiny Responsiveness Improvements (from `AttieLab-QTL-Viewer`)
- **`shiny::bindCache()`**: Cache `cors_table`, `contrast_table`, and `trait_table` reactives.
- **`shiny::debounce()`**: Debounce slider inputs in `plotParApp.R` (`volsd`, `volvert`) and `panelParApp.R` (`height`) by ~300 ms.

---

## 6. Advice on `DESCRIPTION` Dependencies

Because `foundrShiny` is a reusable package used both **locally** (analysts/developers running `backend=local` or legacy RDS) and in **cloud/Connect study deployments** (`FounderDietStudy`, `FounderCalciumStudy` running `backend=s3`), the dependency split should balance install footprint against Posit Connect / `renv` discoverability:

### Recommended Split

| Field | Packages | Rationale |
| --- | --- | --- |
| **`Imports`** | `fst`, `data.table` | Lightweight, fast CRAN packages required on **both** `local` and `s3` backends for FST reading, row-index slicing, and `foundr_build_fst_store()`. |
| **`Imports`** *(recommended for Connect ergonomics)* OR **`Suggests`** | `paws.storage`, `filelock` | **Trade-off**: `rsconnect::writeManifest()` and `renv::snapshot()` in data-specific study repos (`FounderDietStudy`, `FounderCalciumStudy`) automatically capture everything in `foundrShiny`'s `Imports`, but **ignore `Suggests`** unless the study repo explicitly adds a `dependencies.R` or `renv::install()` line. `filelock` is tiny (zero deps); `paws.storage` brings `paws.common` (~5–6 small CRAN deps: `httr`, `jsonlite`, `xml2`, `curl`, `ini`, most already installed alongside `shiny`/`devtools`). |
| **`Suggests`** | `future`, `future.apply`, `promises` | Truly optional performance enhancements for parallel S3 pre-warming; `prewarm_on_boot()` degrades cleanly to serial prefetch via `requireNamespace("future.apply", quietly = TRUE)` if absent. Study Dockerfiles / Connect `renv` recipes can include them when desired. |

### Concrete Recommendation
- Put **`fst`, `data.table`, `paws.storage`, and `filelock` in `Imports`** so every study deployment repo (`FounderDietStudy`, `FounderCalciumStudy`, future studies) gets zero-friction Posit Connect manifest generation (`rsconnect::writeManifest()`) and `renv::snapshot()` without needing boilerplate `dependencies.R` workarounds—and `paws.storage` + `filelock` add minimal overhead to an environment that already has `shiny`, `plotly`, `DT`, and `devtools`.
- Put **`future`, `future.apply`, `promises` in `Suggests`** (guarded by `requireNamespace()`) and list them in the generic Docker/Connect deployment templates for studies that want parallel S3 boot pre-warming.
- *(Alternative if you want `foundrShiny` strictly free of cloud SDK imports: put `paws.storage` and `filelock` in `Suggests` as well, and include an explicit `renv::install(c("paws.storage", "filelock", "future", "future.apply", "promises"))` step in the generic Posit Connect template copied into each study repo.)*

---

## 7. Generic Deployment Templates (in `foundrShiny`) vs. Study Apps

### Generic Templates in `foundrShiny/inst/deploy/`
Provide reusable, study-agnostic templates that data-specific repos copy and parameterize:
1. **`inst/deploy/posit_connect/README.md`** — Generic Posit Connect publishing guide (`renv::init()` / `renv::snapshot()` / `rsconnect::writeManifest()`, Connect **Content → Settings → Vars** table with placeholder `<StudyPrefix>/`, minimal read-only IAM policy scoped to `arn:aws:s3:::<shared-bucket>/<StudyPrefix>/*`).
2. **`inst/deploy/posit_connect/app_template.R`** — Illustrative minimal `app.R` showing how a study repo wires `foundrStore()` into `panelServer()` / `foundrServer()` without bundling any `.rds` files:
   ```r
   library(shiny)
   library(foundrShiny)

   options(shiny.sanitize.errors = FALSE)

   # Prewarm small pinned metadata from S3 (no-op on local backend)
   foundrShiny::prewarm_on_boot()
   store <- foundrShiny::foundrStore()

   customSettings <- list(
     help      = foundrShiny::local_path("help.md", must_exist = FALSE),
     condition = "diet",        # study-specific (e.g., "diet", "condition")
     group     = "module",      # study-specific (optional)
     entrykey  = "Founder",     # study-specific (optional)
     dataset   = readRDS(foundrShiny::local_path("datasets.rds"))
   )

   title <- "My Founder Study"

   ui <- shiny::fluidPage(
     shiny::titlePanel(title),
     shiny::sidebarLayout(
       shiny::sidebarPanel(
         foundrShiny::panelInput("panel"),
         foundrShiny::entryInput("entry")
       ),
       shiny::mainPanel(foundrShiny::panelOutput("panel"))
     )
   )

   server <- function(input, output, session) {
     entry <- foundrShiny::entryServer("entry", customSettings)
     foundrShiny::panelServer(
       "panel",
       traitData = store, traitSignal = store, traitStats = store,
       customSettings = customSettings, traitModule = store, entry = entry
     )
     session$allowReconnect(TRUE)
   }

   shiny::shinyApp(ui, server)
   ```
3. **`inst/deploy/docker/`** — Generic `Dockerfile`, `entrypoint.sh` (propagating `FOUNDR_*` and `AWS_*` to `/srv/shiny-server/.Renviron` and fixing `/cache` permissions), `launch_Rshiny.sh`, and `.env.example` template.

### Concrete Study-Specific Recipes (in `FounderDietStudy`, `FounderCalciumStudy`, etc.)
Each data-specific repo maintains its own `deploy/<AppName>/` directory with:
- Its parameterized `app.R` (title, `customSettings`, optional `FOUNDR_DATA_SUBSET`).
- Its own `renv.lock` and `manifest.json` (tiny git footprint—no `.rds` data files in the deployment folder).
- Its own Posit Connect **Vars** settings pointing `FOUNDR_S3_PREFIX` to its prefix (e.g., `FounderDietStudy/`, `FounderLiverDietStudy/`, `FounderCalciumStudy/`).

---

## 8. Phased Implementation Roadmap & Verification

### Phase 1: Core Data Abstraction Layer (in `foundrShiny`)
- Implement `R/config.R`, `R/s3_io.R`, `R/s3_cache.R`, `R/data_source.R`, `R/fst_rows.R`, `R/prewarm.R`, and `R/build_fst_store.R` with full `roxygen2` docs and explicit `pkg::func()` namespacing.
- Add `tests/testthat/test-data-layer.R` covering config parsing, local backend resolution, disk cache + `filelock` + LRU eviction, and `create_fst_rows_index()` / `read_fst_traits()` parity against `dplyr::filter()`.
- **Verify**: `devtools::document()`, `devtools::test()`, `devtools::check()`.

### Phase 2: `foundr_store` Provider & Module Migration (in `foundrShiny`)
- Implement `R/data_provider.R` with dual support for `foundr_store` and legacy in-memory objects.
- Migrate `foundrSetup.R`, `foundrApp.R`, `panelApp.R`, `mainParApp.R`, `traitOrderApp.R`, `statsApp.R`, `traitTableApp.R`, `corTableApp.R`, `contrastApp.R`, `contrastTableApp.R`, `contrastGroupApp.R`, `timeTableApp.R`, `timeTraitsApp.R`, `aboutApp.R`, and `foundr_helpers.R`.
- Add `shiny::bindCache()` and `shiny::debounce()` to hot paths.
- **Verify**:
  - `shiny::testServer()` tests verifying identical outputs for legacy in-memory RDS objects vs. `foundr_store` (`backend=local`).
  - Standalone `*App()` smoke tests (`traitApp()`, `corTableApp()`, `contrastApp()`, `statsApp()`, `timeApp()`).
  - `devtools::document()`, `devtools::test()`, `devtools::check()`.

### Phase 3: Generic Deployment Templates & Documentation (in `foundrShiny`)
- Add `inst/scripts/prepare_foundr_fst.R`, `inst/deploy/posit_connect/`, and `inst/deploy/docker/`.
- Update `DEVELOPER.md` and vignettes (`vignettes/devel_guide/data_flow.Rmd`, `data_prep.Rmd`, `deploy.Rmd`) using generic/illustrative examples referencing `FounderDietStudy` and `FounderCalciumStudy`.
- **Verify**: `devtools::check()` (0 errors, 0 warnings).

### Phase 4: Pilot Study Migration (`FounderDietStudy` / `FounderCalciumStudy`)
- In the chosen pilot study repo (outside `foundrShiny`), run `foundr_build_fst_store()` on harmonized RDS outputs and sync to `s3://<shared-bucket>/<StudyPrefix>/`.
- Update the study's `deploy/<AppName>/app.R` from the generic template and test locally with both `FOUNDR_DATA_BACKEND=local` and `FOUNDR_DATA_BACKEND=s3`.
- **Verify**:
  - S3 connectivity (`s3_list()`, `s3_head()`, `local_path("manifest.csv")`) and ETag refresh (`FOUNDR_ETAG_CHECK_MODE=always`).
  - Startup time, peak RAM, and first-click vs. cached latency benchmarks against legacy RDS.
  - Posit Connect / Docker deployment smoke test and log verification (`foundr_config`, `prewarm_on_boot`, `s3_get`).

---

## 9. Remaining Open Decisions Before Starting Phase 1

1. **`paws.storage` & `filelock` in `Imports` vs. `Suggests`**: Confirm whether you prefer `Imports` (recommended for zero-friction Posit Connect `rsconnect::writeManifest()` across study repos) or `Suggests` (lighter local install, requires explicit install lines in each study repo's Connect recipe).
2. **Home for `foundr_build_fst_store()`**: Should the generic RDS-to-FST store builder live in `foundrShiny` (as planned above, keeping the read and write schemas version-locked together) or in `foundrHarmony`?
3. **First Pilot Study**: Which study repo should serve as the Phase 4 pilot—`FounderDietStudy` (largest datasets, includes `traitModule` and time traits) or `FounderCalciumStudy` (smaller, faster initial validation)?
