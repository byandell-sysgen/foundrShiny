# Correlation Plot App

Correlation Plot App

## Usage

``` r
corPlotApp()

corPlotServer(id, panel_par, cors_table, customSettings = NULL)

corPlotOutput(id)
```

## Arguments

- id:

  identifier for shiny reactive

- panel_par:

  reactive inputs from calling modules

- cors_table:

  reactive correlation data frame

- customSettings:

  static list of settings

## Value

reactive object
