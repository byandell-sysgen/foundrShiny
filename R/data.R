#' Module Dependency Edges for foundrShiny
#'
#' Edge table describing relationships among `foundrShiny` Shiny modules and
#' reactive objects used to generate the module DAG (`inst/shinyApp/foundrDAG.Rmd`).
#'
#' @format A data frame with columns `source`, `target`, and `assign`.
#' @name foundrEdge
#' @docType data
#' @keywords datasets
NULL

#' Module Dependency Nodes for foundrShiny
#'
#' Node table describing inputs, modules, and outputs in `foundrShiny` used to
#' generate the module DAG (`inst/shinyApp/foundrDAG.Rmd`).
#'
#' @format A data frame with columns `node`, `type`, `origin`, and `detail`.
#' @name foundrNode
#' @docType data
#' @keywords datasets
NULL
