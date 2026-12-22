# Setup Data for Foundr App

Initializes runtime data objects in \`globalenv()\` either from a lazy
\[FounderData::foundrStore()\] (\`use_store = TRUE\`, default) or from
legacy monolithic \`.rds\` files (\`use_store = FALSE\`).

## Usage

``` r
foundrSetup(
  data_instance = c("Liver", "Trait"),
  data_subset = NULL,
  custom_settings = TRUE,
  dirpath = NULL,
  use_store = TRUE
)
```

## Arguments

- data_instance:

  type of data (used when \`use_store = FALSE\`)

- data_subset:

  focus instance to selected dataset(s) if not \`NULL\`

- custom_settings:

  setup custom settings if \`TRUE\`

- dirpath:

  path to data directory (for \`use_store = FALSE\`, or fallback for
  \`FOUNDER_DATA_ROOT\` when \`use_store = TRUE\` and
  \`FOUNDER_DATA_ROOT\` is unset)

- use_store:

  logical; if \`TRUE\` (default), initialize a lazy
  \[FounderData::foundrStore()\] via \`FounderData::foundr_config()\`
  and \`FounderData::prewarm_on_boot()\`; if \`FALSE\`, load legacy
  \`.rds\` files via \`inst/shinyApp/TraitData.R\`.

## Value

Invisibly returns the initialized \`foundr_store\` (when \`use_store =
TRUE\`) or \`NULL\` (when \`use_store = FALSE\`).
