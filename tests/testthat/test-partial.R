test_that("a partly failed download names the failed files and the CLI fails", {
  isolate_keys()
  local_mocked_bindings(.request_with_retry = function(url, api_key = NULL, path = NULL, ...) {
    if (is.null(path)) {
      return(httr2::response(200L, body = charToRaw(two_files_json)))
    }
    if (grepl("Yg==", url, fixed = TRUE)) stop("connection reset")
    writeBin(as.raw(1:5), path)
    httr2::response(200L)
  })
  dir <- withr::local_tempdir()
  expect_message(out <- download_dataset("DDI-IND-X", dir, api_key = "k"), "1 of 2 files failed: b.csv")
  expect_equal(basename(out), "a.csv")
  expect_equal(attr(out, "failed"), "b.csv")
  expect_equal(suppressMessages(.cli_main(c("download", "DDI-IND-X", dir, "--api-key", "k"))), 1L)
})

test_that("a missing page marks the table incomplete and the CLI fails", {
  local_mocked_bindings(.mcp_tool_call = function(tool_name, arguments = list()) {
    if (arguments$filters$page == 2L) {
      return(NULL)
    }
    list(data = list(list(value = "1")), meta_data = list(totalPages = 3L))
  })
  expect_message(df <- esankhyiki_data("CPI", all_pages = TRUE), "incomplete: it stops at page 1")
  expect_true(attr(df, "incomplete"))
  out <- withr::local_tempfile(fileext = ".csv")
  expect_equal(suppressMessages(.cli_main(c("stats", "data", "CPI", "--all-pages", "--out", out))), 1L)
  expect_true(file.exists(out))
})
