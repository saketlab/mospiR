test_that("dataset results pipe into functions that take a dataset", {
  isolate_keys()
  local_mocked_bindings(
    .fetch_catalog_page = function(page, page_size = 500L) fake_catalog(catalog_rows),
    esankhyiki_datasets = function(...) {
      data.frame(dataset = "NHTS", name = "NHTS", description = "", use_for = "")
    }
  )
  one <- list_datasets("NHTS")
  idno <- "DDI-IND-NSO-DTES-2025-26"
  expect_equal(one |> .resolve_dataset_idno(), idno)
  expect_equal(structure(list(idno = idno), class = "mospi_metadata") |> .resolve_dataset_idno(), idno)
  expect_match(one |> mospi_key_url(), "catalog/310/")

  found <- mospi_search("NHTS")
  expect_equal(found[found$portal == "microdata", ] |> .resolve_dataset_idno(), idno)
  expect_message(expect_null(found[found$portal == "esankhyiki", ] |> .resolve_dataset_idno()), "esankhyiki_data")
  expect_message(expect_null(list_datasets("HCES") |> get_metadata()), "has 2 rows")
})

test_that("eSankhyiki results pipe into esankhyiki_data()", {
  seen <- character(0)
  local_mocked_bindings(.mcp_tool_call = function(tool_name, arguments = list()) {
    seen <<- c(seen, arguments$dataset)
    list(data = list(list(value = "1")))
  })
  ind <- structure(data.frame(indicator_code = 1), class = c("mospi_esankhyiki_indicators", "data.frame"), dataset = "PLFS")
  flt <- structure(list(dataset = "PLFS"), class = "mospi_esankhyiki_filters")
  for (x in list(ind, flt, data.frame(dataset = "PLFS"))) {
    expect_equal(nrow(x |> esankhyiki_data(indicator_code = 1)), 1L)
  }
  expect_equal(seen, rep("PLFS", 3L))
})

test_that("extract_archive takes several archives", {
  skip_if_not_installed("archive")
  dir <- withr::local_tempdir()
  zips <- vapply(c("a", "b"), function(n) {
    src <- withr::local_tempdir()
    writeLines(n, file.path(src, paste0(n, ".txt")))
    zip <- file.path(dir, paste0(n, ".zip"))
    archive::archive_write_dir(zip, src)
    zip
  }, character(1))
  expect_equal(basename(zips |> extract_archive()), c("a.txt", "b.txt"))
  expect_true(file.exists(file.path(dir, "b", "b.txt")))
})
