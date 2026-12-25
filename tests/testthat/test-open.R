skip_if_not_installed("dplyr")
skip_if_not_installed("dbplyr")
skip_if_not_installed("duckdb")
skip_if_not_installed("xml2")

# the sample codebook, with row counts that match the CSV files below
mock_portal <- function(csvs, archive = "Data_in_CSV.zip", env = parent.frame()) {
  calls <- new.env()
  calls$n <- 0L
  local_mocked_bindings(
    get_codebook = function(dataset_id, dest_path = NULL) {
      xml <- readLines(system.file("extdata", "sample-ddi.xml", package = "mospiR"))
      dir.create(dirname(dest_path), recursive = TRUE, showWarnings = FALSE)
      writeLines(gsub("<caseQnty>[0-9]+", "<caseQnty>2", xml), dest_path)
      read_ddi(dest_path)
    },
    list_files = function(...) data.frame(name = c("Data_in_STATA.zip", archive, "README.pdf")),
    download_file = function(dataset_id, file_name, folder_path, ...) {
      calls$n <- calls$n + 1L
      dir.create(folder_path, recursive = TRUE, showWarnings = FALSE)
      path <- file.path(folder_path, file_name)
      if (!file.exists(path)) writeBin(if (grepl("csv$", file_name)) csvs[[1L]] else charToRaw("zip"), path)
      path
    },
    extract_archive = function(path, dir) {
      dir.create(dir, recursive = TRUE)
      vapply(names(csvs), function(n) {
        writeBin(csvs[[n]], file.path(dir, n))
        file.path(dir, n)
      }, character(1))
    },
    .env = env
  )
  calls
}
csv <- function(...) charToRaw(paste0(paste(c(...), collapse = "\n"), "\n"))
households <- csv("state_code,sector,hh_size,mpce", "07,1,04,12550", "27,2,6,24075")
members <- csv("hh_id,age,activity", "001,30,11", "002,x,31")

test_that("open_microdata converts all tables once and deletes the raw files", {
  dir <- withr::local_tempdir()
  # the second CSV has another name, so its columns identify it
  calls <- mock_portal(list("households.csv" = households, "Block 2.csv" = members))
  hh <- suppressMessages(open_microdata("DDI-X", "households", dir))
  got <- dplyr::collect(hh)
  expect_equal(got$state_code, c("07", "27"))
  expect_equal(got$sector, c("1", "2"))
  expect_equal(got$hh_size, c(4, 6))

  m <- hh |>
    dplyr::summarise(m = sum(mpce * hh_size, na.rm = TRUE) / sum(hh_size, na.rm = TRUE)) |>
    dplyr::collect()
  expect_equal(m$m, weighted.mean(c(12550, 24075), c(4, 6)))

  per <- open_microdata("DDI-X", "F2", dir)
  expect_equal(calls$n, 1L)
  expect_equal(dplyr::collect(per)$age, c("30", "x"))
  expect_no_error(dplyr::collect(dplyr::left_join(hh, per, by = c("state_code" = "hh_id"))))
  expect_setequal(
    list.files(file.path(dir, "DDI-X"), all.files = TRUE, no.. = TRUE),
    c("codebook.xml", "F1_households.parquet", "F2_members.parquet")
  )
})

test_that("open_microdata reads Windows-1252 text", {
  dir <- withr::local_tempdir()
  bad <- c(csv("state_code,sector,hh_size,mpce", "07,1,4,1"), charToRaw("caf"), as.raw(0xe9), csv(",2,6,2"))
  mock_portal(list("households.csv" = bad))
  hh <- suppressMessages(open_microdata("DDI-X", "F1", dir))
  expect_equal(dplyr::collect(hh)$state_code, c("07", "caf\u00e9"))
})

test_that("open_microdata keeps the archive if a table is not complete or not known", {
  dir <- withr::local_tempdir()
  mock_portal(list("households.csv" = csv("state_code,sector,hh_size,mpce", "07,1,4,1"), "other.csv" = csv("a,b", "1,2")))
  msgs <- capture_messages(expect_warning(open_microdata("DDI-X", "F1", dir), "1 rows, but the codebook gives 2"))
  expect_match(msgs, "its columns are not the same as in the codebook", all = FALSE)
  expect_true(file.exists(file.path(dir, "DDI-X", "raw", "Data_in_CSV.zip")))
})

test_that("open_microdata explains what it needs", {
  dir <- withr::local_tempdir()
  calls <- mock_portal(list("data.xpt" = csv("SAS")))
  expect_message(expect_null(open_microdata("DDI-X", "F1")), "Set `dir`")
  expect_message(expect_null(open_microdata("DDI-X", dir = dir)), "households \\(F1\\)")
  expect_equal(calls$n, 0L)
  expect_message(expect_null(open_microdata("DDI-X", "F1", dir)), "File types in it: xpt")
  mock_portal(list(), archive = "TUS2024.zip")
  expect_message(expect_null(open_microdata("DDI-X", "F1", dir)), "Set `archive` to one of: Data_in_STATA.zip, TUS2024.zip")
})

test_that("open_microdata does not choose between two files for one table", {
  dir <- withr::local_tempdir()
  mock_portal(list("households.csv" = households, "state.csv" = households, "members.csv" = members))
  expect_message(expect_null(open_microdata("DDI-X", "F1", dir)), "More than one CSV file matches the table F1")
  expect_true(file.exists(file.path(dir, "DDI-X", "raw", "Data_in_CSV.zip")))
  expect_s3_class(open_microdata("DDI-X", "F2", dir), "tbl_lazy")
})

test_that("open_microdata does not accept a table with the correct name and other columns", {
  for (bad in list(csv("x,y", "1,2", "3,4"), csv("state_code;sector;hh_size;mpce", "07;1;4;1", "27;2;6;2"))) {
    dir <- withr::local_tempdir()
    mock_portal(list("households.csv" = bad))
    expect_message(expect_null(open_microdata("DDI-X", "F1", dir)), "its columns are not the same")
    expect_true(file.exists(file.path(dir, "DDI-X", "raw", "Data_in_CSV.zip")))
  }
})

test_that("special characters in the folder name change nothing", {
  skip_on_os("windows")
  root <- withr::local_tempdir()
  mock_portal(list("households.csv" = households))
  suppressMessages(open_microdata("DDI-X", "F1", file.path(root, "state_code=5"))) |>
    dplyr::collect() |>
    with(expect_equal(state_code, c("07", "27")))

  other <- csv("state_code,sector,hh_size,mpce", "01,1,1,1", "02,2,2,2")
  mock_portal(list("households.csv" = other))
  suppressMessages(open_microdata("DDI-X", "F1", file.path(root, "data1")))
  theirs <- file.path(root, "data1", "DDI-X", "raw", "Data_in_CSV.zip")
  dir.create(dirname(theirs))
  writeLines("keep", theirs)
  for (name in c("data[1]", "data*", "data?")) {
    mock_portal(list("households.csv" = households))
    hh <- suppressMessages(open_microdata("DDI-X", "F1", file.path(root, name)))
    expect_equal(dplyr::collect(hh)$state_code, c("07", "27"))
    expect_true(file.exists(theirs))
    expect_false(dir.exists(file.path(root, name, "DDI-X", "raw")))
  }
})

test_that("a failed refresh does not return the old table", {
  dir <- withr::local_tempdir()
  mock_portal(list("households.csv" = households))
  suppressMessages(open_microdata("DDI-X", "F1", dir))
  mock_portal(list("members.csv" = members))
  expect_message(expect_null(open_microdata("DDI-X", "F1", dir, overwrite = TRUE)), "did not give the table")
})

test_that("open_microdata keeps raw files that it must not delete", {
  dir <- withr::local_tempdir()
  mock_portal(list("x" = csv("x,y", "1,2")), archive = "bad_csv.csv")
  expect_message(expect_null(open_microdata("DDI-X", "F1", dir)), "The archive is kept")
  expect_true(file.exists(file.path(dir, "DDI-X", "raw", "bad_csv.csv")))

  dir <- withr::local_tempdir()
  own <- file.path(dir, "DDI-X", "raw", "Data_in_CSV.zip")
  dir.create(dirname(own), recursive = TRUE)
  writeLines("mine", own)
  mock_portal(list("households.csv" = households))
  expect_message(open_microdata("DDI-X", "F1", dir), "The archive is kept")
  expect_true(file.exists(own))
})

test_that("tables from two folders stay apart, and a bad Parquet file gives NULL", {
  a <- withr::local_tempdir()
  b <- withr::local_tempdir()
  mock_portal(list("households.csv" = households))
  first <- suppressMessages(open_microdata("DDI-X", "F1", a))
  mock_portal(list("households.csv" = csv("state_code,sector,hh_size,mpce", "01,1,1,1")))
  suppressMessages(expect_warning(open_microdata("DDI-X", "F1", b), "has 1 rows"))
  expect_equal(dplyr::collect(first)$state_code, c("07", "27"))
  expect_warning(open_microdata("DDI-X", "F1", b), "has 1 rows") # again on reuse

  file.create(file.path(a, "DDI-X", "F1_households.parquet"))
  expect_message(expect_null(open_microdata("DDI-X", "F1", a)), "overwrite = TRUE")
})

test_that("open_microdata extracts one CSV at a time from a real zip file", {
  skip_if(!nzchar(Sys.which("zip")))
  src <- withr::local_tempdir()
  dir.create(file.path(src, "data"))
  writeBin(households, file.path(src, "data", "households.csv"))
  writeBin(members, file.path(src, "data", "members.csv"))
  zip <- file.path(src, "a.zip")
  withr::with_dir(src, utils::zip(zip, "data", flags = "-qr"))

  dir <- withr::local_tempdir()
  mock_portal(list())
  most <- 0L
  convert <- .csv_to_parquet
  local_mocked_bindings(
    download_file = function(dataset_id, file_name, folder_path, ...) {
      dir.create(folder_path, recursive = TRUE)
      path <- file.path(folder_path, file_name)
      file.copy(zip, path)
      path
    },
    .csv_to_parquet = function(con, csv, ...) {
      most <<- max(most, length(list.files(dirname(csv))))
      convert(con, csv, ...)
    }
  )
  hh <- suppressMessages(open_microdata("DDI-X", "F1", dir))
  expect_equal(dplyr::collect(hh)$state_code, c("07", "27"))
  expect_equal(most, 1L)
  expect_setequal(
    list.files(file.path(dir, "DDI-X")),
    c("codebook.xml", "F1_households.parquet", "F2_members.parquet")
  )
})
