#' foundr App for foundr package
#'
#' @param id identifier for shiny reactive
#' @param traitData,traitSignal,traitStats,traitModule static objects or a
#'   [FounderData::foundrStore()] (`foundr_store`) object
#' @param customSettings list of custom settings
#' @param store optional [FounderData::foundrStore()] object; when supplied,
#'   populates any `NULL` `traitData`, `traitSignal`, `traitStats`, and
#'   `traitModule` arguments.
#' 
#' @importFrom shiny fluidPage mainPanel moduleServer NS reactive renderUI req sidebarLayout sidebarPanel uiOutput
#' @export
foundrApp <- function(store = NULL, customSettings = NULL) {
  ui <- shiny::fluidPage(
    shiny::titlePanel("Foundr App"),
    shiny::sidebarLayout(
      shiny::sidebarPanel(
        foundrInput("foundr")
      ),
      shiny::mainPanel(
        foundrOutput("foundr")
      )
    )
  )
  cfg <- customSettings
  server <- function(input, output, session) {
    if (!is.null(store)) {
      foundrServer("foundr",
                   customSettings = cfg,
                   store = store)
    } else {
      foundrServer("foundr",
                   traitData, traitSignal, traitStats,
                   if (!is.null(cfg)) cfg else customSettings,
                   traitModule)
    }
  }
  shiny::shinyApp(ui, server)
}
#' @export
#' @rdname foundrApp
foundrServer <- function(id,
                   traitData = NULL, traitSignal = NULL, traitStats = NULL,
                   customSettings = NULL, traitModule = NULL,
                   store = NULL) {
  if (!is.null(store)) {
    if (is.null(traitData))   traitData   <- store
    if (is.null(traitSignal)) traitSignal <- store
    if (is.null(traitStats))  traitStats  <- store
    if (is.null(traitModule)) traitModule <- store
  } else if (FounderData::is_foundr_store(traitData)) {
    if (is.null(traitSignal)) traitSignal <- traitData
    if (is.null(traitStats))  traitStats  <- traitData
    if (is.null(traitModule)) traitModule <- traitData
  }
  shiny::moduleServer(id, function(input, output, session) {
    ns <- session$ns

    # CALL MODULES
    entry <- entryServer("entry", customSettings)
    panelServer("panel",
                traitData, traitSignal, traitStats,
                customSettings, traitModule, entry)
    output$entry <- shiny::renderUI({
      if(entry() == 1) {
        list(
          entryInput(ns("entry")),
          entryUI(ns("entry")),
          entryOutput(ns("entry"))
        )
      }
    })
    
    # Side Input
    output$sideInput <- shiny::renderUI({
      list(
        shiny::uiOutput(ns("entry")),
        panelInput(ns("panel")))
    })
    # Main Output
    output$mainOutput <- shiny::renderUI({
      panelOutput(ns("panel"))
    })
  })
}
#' @export
#' @rdname foundrApp
foundrInput <- function(id) {
  ns <- shiny::NS(id)
  shiny::uiOutput(ns("sideInput"))
}
#' @export
#' @rdname foundrApp
foundrOutput <- function(id) {
  ns <- shiny::NS(id)
  shiny::uiOutput(ns("mainOutput"))
}
