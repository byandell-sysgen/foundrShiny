# Dual-mode parity and smoke tests for foundrShiny (legacy in-memory vs FounderData::foundrStore)

make_shiny_fixture <- function() {
  strains <- names(foundr::CCcolors)[1:4]
  sexes <- c("F", "M")
  conds <- c("Control", "HighFat")

  make_ds_data <- function(ds, traits, seed) {
    set.seed(seed)
    grid <- expand.grid(
      strain = strains,
      sex = sexes,
      condition = conds,
      rep = 1:2,
      trait = traits,
      stringsAsFactors = FALSE
    )
    grid$dataset <- ds
    grid$animal <- paste0(ds, "_", seq_len(nrow(grid)))
    grid$value <- round(stats::rnorm(nrow(grid), mean = 10, sd = 2), 4)
    grid[, c("dataset", "strain", "sex", "animal", "condition", "trait", "value")]
  }

  physio_traits <- c("glucose", "insulin", "bw_4wk", "bw_8wk")
  liver_traits <- c("geneA", "geneB", "geneC")

  traitData <- rbind(
    make_ds_data("Physio", physio_traits, 101L),
    make_ds_data("Liver", liver_traits, 202L)
  )
  rownames(traitData) <- NULL

  make_ds_signal <- function(ds, traits, seed) {
    set.seed(seed)
    grid <- expand.grid(
      strain = strains,
      sex = sexes,
      condition = conds,
      trait = traits,
      stringsAsFactors = FALSE
    )
    grid$dataset <- ds
    grid$signal <- round(stats::rnorm(nrow(grid), mean = 0, sd = 1), 4)
    grid$cellmean <- round(grid$signal + stats::rnorm(nrow(grid), 0, 0.2), 4)
    grid[, c("dataset", "trait", "strain", "sex", "condition", "signal", "cellmean")]
  }

  traitSignal <- rbind(
    make_ds_signal("Physio", physio_traits, 303L),
    make_ds_signal("Liver", liver_traits, 404L)
  )
  rownames(traitSignal) <- NULL

  make_ds_stats <- function(ds, traits, seed) {
    set.seed(seed)
    terms <- c("strain", "condition", "strain:condition", "signal", "cellmean", "rawSD")
    grid <- expand.grid(trait = traits, term = terms, stringsAsFactors = FALSE)
    grid$dataset <- ds
    grid$SD <- round(stats::runif(nrow(grid), 0.2, 2.0), 4)
    grid$p.value <- ifelse(
      grid$term == "rawSD",
      NA_real_,
      round(stats::runif(nrow(grid), 1e-5, 0.2), 6)
    )
    grid[, c("dataset", "trait", "term", "SD", "p.value")]
  }

  traitStats <- rbind(
    make_ds_stats("Physio", physio_traits, 505L),
    make_ds_stats("Liver", liver_traits, 606L)
  )
  rownames(traitStats) <- NULL

  traitModule <- list(
    Liver = list(
      value = list(
        modules = data.frame(
          dataset = "Liver",
          trait = liver_traits,
          module = c("blue", "blue", "turquoise"),
          kME = c(0.92, 0.85, 0.88),
          dropped = c(FALSE, FALSE, FALSE),
          stringsAsFactors = FALSE
        )
      )
    )
  )

  datasets <- c(Physio = "Physiology Traits", Liver = "Liver Expression")

  list(
    traitData = traitData,
    traitSignal = traitSignal,
    traitStats = traitStats,
    traitModule = traitModule,
    datasets = datasets
  )
}

build_temp_store <- function(fix, dir) {
  help_file <- file.path(dir, "src_help.md")
  writeLines("# Study Help\n\nSynthetic help documentation.", help_file)
  store_dir <- file.path(dir, "fst_store")
  FounderData::foundr_build_fst_store(
    traitData = fix$traitData,
    traitSignal = fix$traitSignal,
    traitStats = fix$traitStats,
    traitModule = fix$traitModule,
    datasets = fix$datasets,
    help_path = help_file,
    out_dir = store_dir
  )
  store_dir
}

with_local_store <- function(fix, code) {
  tmp <- tempfile("foundrshiny_test_")
  dir.create(tmp, recursive = TRUE)
  on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
  store_dir <- build_temp_store(fix, tmp)

  withr::with_envvar(
    c(
      FOUNDER_DATA_BACKEND = "local",
      FOUNDER_DATA_ROOT = store_dir,
      FOUNDER_DATA_SUBSET = ""
    ),
    {
      on.exit(FounderData::foundr_config_refresh(quiet = TRUE), add = TRUE)
      FounderData::foundr_config_refresh(quiet = TRUE)
      store <- FounderData::foundrStore()
      force(code(store, store_dir))
    }
  )
}

test_that("mainParServer and traitOrderServer match between legacy and foundr_store", {
  fix <- make_shiny_fixture()

  with_local_store(fix, function(store, store_dir) {
    # mainParServer dataset choices & order choices
    expect_equal(
      FounderData::get_dataset_names(store),
      FounderData::get_dataset_names(fix$traitStats)
    )
    expect_equal(
      foundrShiny:::order_choices(store),
      foundrShiny:::order_choices(fix$traitStats)
    )

    # traitOrderServer parity
    run_order <- function(stats_obj, keep = NULL) {
      res <- NULL
      main_par <- shiny::reactiveValues(dataset = "Physio", order = "strain")
      shiny::testServer(
        traitOrderServer,
        args = list(
          main_par = main_par,
          traitStats = stats_obj,
          keepDatatraits = shiny::reactive(keep)
        ),
        {
          res <<- stats_table()
        }
      )
      res
    }

    ord_leg <- run_order(fix$traitStats)
    ord_str <- run_order(store)
    expect_equal(ord_str, ord_leg)

    keep_leg <- run_order(fix$traitStats, keep = c("Physio: glucose", "Liver: geneA"))
    keep_str <- run_order(store, keep = c("Physio: glucose", "Liver: geneA"))
    expect_equal(keep_str, keep_leg)
  })
})

test_that("statsServer matches between legacy and foundr_store", {
  fix <- make_shiny_fixture()

  with_local_store(fix, function(store, store_dir) {
    run_stats <- function(stats_obj) {
      res <- NULL
      main_par <- shiny::reactiveValues(dataset = "Physio", order = "strain", plot_table = "Tables")
      shiny::testServer(
        statsServer,
        args = list(
          main_par = main_par,
          traitStats = stats_obj
        ),
        {
          res <<- trait_stats()
        }
      )
      res
    }

    st_leg <- run_stats(fix$traitStats)
    st_str <- run_stats(store)
    st_leg_ord <- st_leg[order(st_leg$dataset, st_leg$trait, st_leg$term), ]
    st_str_ord <- st_str[order(st_str$dataset, st_str$trait, st_str$term), ]
    rownames(st_leg_ord) <- NULL
    rownames(st_str_ord) <- NULL
    expect_equal(st_str_ord, st_leg_ord)
  })
})

test_that("traitTableServer matches between legacy and foundr_store", {
  fix <- make_shiny_fixture()
  strains <- names(foundr::CCcolors)[1:4]

  with_local_store(fix, function(store, store_dir) {
    run_trait_table <- function(td, tsig) {
      res <- NULL
      panel_par <- shiny::reactiveValues(strains = strains)
      shiny::testServer(
        traitTableServer,
        args = list(
          panel_par = panel_par,
          key_trait = shiny::reactive("Physio: glucose"),
          rel_traits = shiny::reactive("Liver: geneA"),
          traitData = td,
          traitSignal = tsig
        ),
        {
          session$setInputs(butresp = "cellmean")
          res <<- trait_table()
        }
      )
      res
    }

    tt_leg <- run_trait_table(fix$traitData, fix$traitSignal)
    tt_str <- run_trait_table(store, store)
    expect_equal(tt_str, tt_leg)
  })
})

test_that("corTableServer matches between legacy and foundr_store", {
  fix <- make_shiny_fixture()

  with_local_store(fix, function(store, store_dir) {
    run_cor <- function(tsig) {
      res <- NULL
      main_par <- shiny::reactiveValues(dataset = "Physio")
      shiny::testServer(
        corTableServer,
        args = list(
          main_par = main_par,
          key_trait = shiny::reactive("Physio: glucose"),
          traitSignal = tsig
        ),
        {
          session$setInputs(rel_dataset = c("Physio", "Liver"))
          res <<- cors_table()
        }
      )
      res
    }

    cor_leg <- run_cor(fix$traitSignal)
    cor_str <- run_cor(store)
    expect_equal(cor_str, cor_leg)
  })
})

test_that("contrastTableServer and contrastGroupServer match between legacy and foundr_store", {
  fix <- make_shiny_fixture()

  with_local_store(fix, function(store, store_dir) {
    run_contrast <- function(tsig, tst) {
      res <- NULL
      main_par <- shiny::reactiveValues(dataset = "Liver", order = "strain:condition")
      shiny::testServer(
        contrastTableServer,
        args = list(
          main_par = main_par,
          traitSignal = tsig,
          traitStats = tst
        ),
        {
          res <<- session$returned()
        }
      )
      res
    }

    ct_leg <- run_contrast(fix$traitSignal, fix$traitStats)
    ct_str <- run_contrast(store, store)
    expect_equal(ct_str, ct_leg)

    run_group <- function(tmod) {
      res_dg <- NULL
      res_dt <- NULL
      main_par <- shiny::reactiveValues(dataset = "Liver", plot_table = "Tables")
      panel_par <- shiny::reactiveValues(sex = "Both Sexes", height = 6)
      shiny::testServer(
        contrastGroupServer,
        args = list(
          panel_par = panel_par,
          main_par = main_par,
          traitModule = tmod,
          trait_table = shiny::reactive(ct_leg),
          group_table = shiny::reactive(ct_leg)
        ),
        {
          res_dg <<- datagroup()
          res_dt <<- datatraits()
        }
      )
      list(dg = res_dg, dt = res_dt)
    }

    grp_leg <- run_group(fix$traitModule)
    grp_str <- run_group(store)
    expect_equal(grp_str$dg, grp_leg$dg)
    expect_equal(grp_str$dt, grp_leg$dt)
  })
})

test_that("timeTraitsServer and timeTableServer match between legacy and foundr_store", {
  fix <- make_shiny_fixture()
  strains <- names(foundr::CCcolors)[1:4]

  with_local_store(fix, function(store, store_dir) {
    # timeTraitsServer parity
    run_time_traits <- function(tsig, tst) {
      res_order <- NULL
      res_names <- NULL
      main_par <- shiny::reactiveValues(dataset = "Physio", order = "strain")
      panel_par <- shiny::reactiveValues(strains = strains)
      tt_stats <- foundrShiny:::time_trait_subset(tst, FounderData::get_timetraits(tsig))
      shiny::testServer(
        timeTraitsServer,
        args = list(
          panel_par = panel_par,
          main_par = main_par,
          traitSignal = tsig,
          traitOrder = shiny::reactive(tt_stats)
        ),
        {
          session$setInputs(time_units = "week", response = "cellmean")
          res_order <<- timetrait_order()
          res_names <<- trait_names()
        }
      )
      list(order = res_order, names = res_names)
    }

    tt_leg <- run_time_traits(fix$traitSignal, fix$traitStats)
    tt_str <- run_time_traits(store, store)
    expect_equal(tt_str$names, tt_leg$names)
    expect_equal(sort(tt_str$order$trait), sort(tt_leg$order$trait))

    # timeTableServer parity via resolve_time_datatraits + traitTimes
    tt_all <- FounderData::get_timetraits(store)
    dt_pairs <- foundrShiny:::resolve_time_datatraits(tt_all, "Physio: bw", "week")
    expect_equal(sort(dt_pairs$trait), c("bw_4wk", "bw_8wk"))

    times_leg <- foundr::traitTimes(
      fix$traitData, fix$traitSignal, fix$traitStats,
      "Physio: bw", "week", "cellmean", strains = strains
    )
    times_str <- foundr::traitTimes(
      FounderData::get_trait_data(store, dt_pairs),
      FounderData::get_trait_signal(store, datatraits = dt_pairs),
      FounderData::get_trait_stats(store, datatraits = dt_pairs),
      "Physio: bw", "week", "cellmean", strains = strains
    )
    expect_equal(times_str$traits, times_leg$traits)
    s_leg <- times_leg$stats[["Physio: bw"]]
    s_str <- times_str$stats[["Physio: bw"]]
    s_leg <- s_leg[order(s_leg$week, s_leg$term), ]
    s_str <- s_str[order(s_str$week, s_str$term), ]
    rownames(s_leg) <- NULL
    rownames(s_str) <- NULL
    expect_equal(s_str, s_leg)
  })
})

test_that("panelServer, foundrServer, and aboutServer work with foundr_store", {
  fix <- make_shiny_fixture()

  with_local_store(fix, function(store, store_dir) {
    shiny::testServer(
      panelServer,
      args = list(store = store),
      {
        expect_true(has_time_data)
      }
    )

    shiny::testServer(
      foundrServer,
      args = list(store = store),
      {
        expect_true(FounderData::is_foundr_store(traitData))
        expect_true(FounderData::is_foundr_store(traitSignal))
        expect_true(FounderData::is_foundr_store(traitStats))
        expect_true(FounderData::is_foundr_store(traitModule))
      }
    )

    # aboutServer resolves help.md via FounderData::local_path()
    shiny::testServer(
      aboutServer,
      args = list(helppath = "help.md"),
      {
        ui_html <- as.character(output$about$html)
        expect_true(grepl("Synthetic help documentation", ui_html, fixed = TRUE))
      }
    )
  })
})

test_that("standalone *App() constructors instantiate cleanly in both modes", {
  fix <- make_shiny_fixture()

  with_local_store(fix, function(store, store_dir) {
    expect_s3_class(foundrApp(store = store), "shiny.appobj")
    expect_s3_class(traitApp(), "shiny.appobj")
    expect_s3_class(corTableApp(), "shiny.appobj")
    expect_s3_class(contrastApp(), "shiny.appobj")
    expect_s3_class(statsApp(), "shiny.appobj")
    expect_s3_class(timeApp(), "shiny.appobj")
  })
})
