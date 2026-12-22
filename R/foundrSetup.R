#' Setup Data for Foundr App
#'
#' Initializes runtime data objects in `globalenv()` either from a lazy
#' [FounderData::foundrStore()] (`use_store = TRUE`, default) or from legacy
#' monolithic `.rds` files (`use_store = FALSE`).
#'
#' @param data_instance type of data (used when `use_store = FALSE`)
#' @param data_subset focus instance to selected dataset(s) if not `NULL`
#' @param custom_settings setup custom settings if `TRUE`
#' @param dirpath path to data directory (for `use_store = FALSE`, or fallback
#'   for `FOUNDER_DATA_ROOT` when `use_store = TRUE` and `FOUNDER_DATA_ROOT`
#'   is unset)
#' @param use_store logical; if `TRUE` (default), initialize a lazy
#'   [FounderData::foundrStore()] via `FounderData::foundr_config()` and
#'   `FounderData::prewarm_on_boot()`; if `FALSE`, load legacy `.rds` files
#'   via `inst/shinyApp/TraitData.R`.
#'
#' @return Invisibly returns the initialized `foundr_store` (when
#'   `use_store = TRUE`) or `NULL` (when `use_store = FALSE`).
#' @export
foundrSetup <- function(data_instance = c("Liver", "Trait"),
                        data_subset = NULL,
                        custom_settings = TRUE,
                        dirpath = NULL,
                        use_store = TRUE) {
  if (isTRUE(use_store)) {
    if (!is.null(dirpath) && nzchar(dirpath) &&
        !nzchar(Sys.getenv("FOUNDER_DATA_ROOT", ""))) {
      Sys.setenv(FOUNDER_DATA_ROOT = dirpath)
      FounderData::foundr_config_refresh()
    }
    FounderData::foundr_config()
    FounderData::prewarm_on_boot()
    store <- FounderData::foundrStore(data_subset = data_subset)

    assign("traitData",   store, envir = globalenv())
    assign("traitSignal", store, envir = globalenv())
    assign("traitStats",  store, envir = globalenv())
    assign("traitModule", store, envir = globalenv())

    if (isTRUE(custom_settings)) {
      help_path <- FounderData::local_path("help.md", must_exist = FALSE)
      custom_cfg <- list(
        help = if (!is.null(help_path)) help_path else "help.md",
        condition = "diet",
        group = "module",
        entrykey = "Founder",
        dataset = store$datasets
      )
      assign("customSettings", custom_cfg, envir = globalenv())
    }
    return(invisible(store))
  }

  data_instance <- match.arg(data_instance)
  if (is.null(dirpath)) {
    dirpath <- file.path("~", "founder_diet_study", "HarmonizedData")
  }

  assign("data_instance",   data_instance,   envir = globalenv())
  assign("data_subset",     data_subset,     envir = globalenv())
  assign("custom_settings", custom_settings, envir = globalenv())
  assign("dirpath",         dirpath,         envir = globalenv())
  assign("use_store",       FALSE,           envir = globalenv())

  # Read trait data and set up custom settings.
  source(system.file(file.path("shinyApp", "TraitData.R"),
                     package = "foundrShiny"))
  invisible(NULL)
}