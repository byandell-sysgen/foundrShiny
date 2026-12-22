# Data Pipeline, Parameter Reactivity & Isolated Testing

## Data Pipeline, Parameter Reactivity & Isolated Testing

### Runtime Data Initialization (`foundrSetup`)

Before launching server modules or standalone test apps, runtime dataset
objects are initialized via
[`foundrSetup()`](https://byandell-sysgen.github.io/foundrShiny/reference/foundrSetup.md).
By default (`use_store = TRUE`),
[`foundrSetup()`](https://byandell-sysgen.github.io/foundrShiny/reference/foundrSetup.md)
initializes a lazy
[`FounderData::foundrStore()`](https://rdrr.io/pkg/FounderData/man/foundrStore.html)
backed by local or S3-hosted FST files; set `use_store = FALSE` to load
legacy monolithic `.rds` files into memory:

``` r

# Default lazy FST/S3 mode via FounderData (reads FOUNDER_* / AWS_* env vars)
foundrSetup(
  data_subset     = c("Physio", "MixMod"),
  custom_settings = TRUE,
  use_store       = TRUE
)

# Legacy monolithic RDS mode
foundrSetup(
  data_instance   = "Liver",
  data_subset     = c("Physio", "MixMod"),
  custom_settings = TRUE,
  dirpath         = "~/founder_diet_study/HarmonizedData",
  use_store       = FALSE
)
```

#### Dual-Mode Data Flow (`foundr_store` vs. Legacy Objects)

All `foundrShiny` server modules remain strictly storage-agnostic and
accept **either** a
[`FounderData::foundrStore()`](https://rdrr.io/pkg/FounderData/man/foundrStore.html)
object (`foundr_store`) **or** legacy in-memory data frames/lists
without changing module signatures. Data access is routed through
unified `FounderData::get_*()` accessors:

| Accessor | `foundr_store` Behavior | Legacy Object Behavior |
|----|----|----|
| [`FounderData::get_dataset_names()`](https://rdrr.io/pkg/FounderData/man/get_dataset_names.html) | Reads pinned `manifest.csv` | `unique(x$dataset)` |
| [`FounderData::get_order_terms()`](https://rdrr.io/pkg/FounderData/man/get_order_terms.html) | Reads pinned `terms_index.rds` | `unique(x$term)` |
| [`FounderData::get_timetraits()`](https://rdrr.io/pkg/FounderData/man/get_timetraits.html) | Reads pinned `timetraits_index.rds` | Computes `foundr::timetraitsall(x)` |
| [`FounderData::get_trait_stats()`](https://rdrr.io/pkg/FounderData/man/get_trait_stats.html) | Reads per-dataset `Stats.fst` (bounded mem cache) | Filters in-memory `traitStats` |
| [`FounderData::get_trait_signal()`](https://rdrr.io/pkg/FounderData/man/get_trait_signal.html) | Slices `Signal.fst` via `Signal_rows.fst` (or per-dataset) | Filters in-memory `traitSignal` |
| [`FounderData::get_trait_data()`](https://rdrr.io/pkg/FounderData/man/get_trait_data.html) | Slices `Data.fst` via `Data_rows.fst` | Filters in-memory `traitData` |
| [`FounderData::get_trait_module()`](https://rdrr.io/pkg/FounderData/man/get_trait_module.html) | Lazy-loads per-dataset `Module.rds` | Extracts `x[[dataset]]` |

Hot table reactives (`trait_table`, `cors_table`, `contrast_table`) use
session-scoped `shiny::bindCache(..., cache = "session")`, and slider
inputs in
[`plotParServer()`](https://byandell-sysgen.github.io/foundrShiny/reference/plotParApp.md)
(`volsd`, `volvert`) and
[`panelParServer()`](https://byandell-sysgen.github.io/foundrShiny/reference/panelParApp.md)
(`height`) are debounced by 300 ms via
[`shiny::debounce()`](https://rdrr.io/pkg/shiny/man/debounce.html).

#### Global Runtime Objects

[`foundrSetup()`](https://byandell-sysgen.github.io/foundrShiny/reference/foundrSetup.md)
populates five core global objects required by module servers (pointing
to the `foundr_store` in store mode, or in-memory objects in legacy
mode):

| Object | Data Structure | Purpose |
|----|----|----|
| `traitData` | `foundr_store` or `tibble`/`data.frame` | Individual observation measurements |
| `traitSignal` | `foundr_store` or `tibble`/`data.frame` | Cell means and normalized trait metrics |
| `traitStats` | `foundr_store` or `tibble`/`data.frame` | ANOVA estimates and statistical contrast results |
| `traitModule` | `foundr_store` or `list` | WGCNA module assignments |
| `customSettings` | `list` | App deployment metadata, dataset lists, and help file paths |

------------------------------------------------------------------------

### Three-Tier Parameter Reactivity

Parameters are managed as standard Shiny `reactiveValues` across three
distinct tiers:

``` r

# Server initialization pattern
main_par  <- mainParServer("main_par", traitSignal)
panel_par <- panelParServer("panel_par", main_par, traitSignal)
plot_par  <- plotParServer("plot_par", contrast_table)
```

``` mermaid
flowchart TD
    main_par["main_par (Global Parameters: dataset, trait order, plot or table toggle, height)"]
    panel_par["panel_par (Panel Parameters: strains, genotypes, sex B/F/M/C, faceting)"]
    plot_par["plot_par (Plot Parameters: volcano thresholds volsd and volvert, interact toggle, row names)"]

    main_par --> panel_par
    panel_par --> plot_par

    classDef param fill:#2ca02c,stroke:#333,stroke-width:2px,color:#fff
    class main_par,panel_par,plot_par param
```

#### Parameter Persistence & Sub-Panel Reactivity

Managing input persistence across Shiny modules requires careful scoping
using [`reactiveVal()`](https://rdrr.io/pkg/shiny/man/reactiveVal.html)
and namespaced inputs:

- **Top-Level Parameter Flow**: `main_par$dataset` is passed from
  `mainParServer` to each panel module.
- **Panel Scoping**: Local selections (e.g., `keydataset` inside
  `traitOrderApp`) use
  [`reactiveVal()`](https://rdrr.io/pkg/shiny/man/reactiveVal.html) to
  maintain state while navigating sub-panels within the same tab.
- **Sub-Panel Parameter Sharing**:
  - In `contrastServer`, selection changes in the `Sex` sub-panel
    persist when switching to the `Group`/`Module` sub-panel (and
    vice-versa).
  - In `traitServer`, selecting a `key` trait updates choices available
    for `related` traits via `traitNamesApp`.
- **Cross-Tab Behavior**: Switching top-level tab panels re-evaluates
  scoped panel parameters against global defaults unless explicitly
  wired to `main_par`.

------------------------------------------------------------------------

### Unit Testing with Standalone Module Apps

Each file in `R/*.R` exports a standalone `*App()` function that acts as
an isolated test harness. This allows developers to test individual UI
components or plots without running the full multi-tab app.

``` r

library(foundrShiny)

# 1. Initialize data
foundrSetup(data_instance = "Liver", data_subset = "Physio")

# 2. Test correlation table module in isolation
corTableApp(traitSignal)

# 3. Test volcano plot module in isolation
volcanoApp(traitStats)

# 4. Test full trait panel in isolation
traitApp(traitData, traitSignal, customSettings)
```
