.norm_name <- function(x) gsub("[^a-z0-9]+", "", tolower(x))

# file_id of the codebook file that a CSV holds, or NA
.match_csv_to_ddi <- function(csv_name, columns, ddi) {
  files <- ddi$files
  columns <- tolower(columns)
  vars <- lapply(files$file_id, function(f) tolower(ddi$variables$name[ddi$variables$file_id %in% f]))
  has_all <- vapply(vars, function(v) length(v) > 0L && all(v %in% columns), logical(1))
  named <- .norm_name(files$name) == .norm_name(tools::file_path_sans_ext(basename(csv_name)))
  hit <- which(named & has_all)
  if (length(hit) != 1L) {
    hit <- which(has_all & vapply(vars, setequal, logical(1), columns))
  }
  if (length(hit) == 1L) files$file_id[hit] else NA_character_
}

# DuckDB reads *, ? and [ in a path as wildcards
.duckdb_path <- function(con, path) {
  path <- gsub("([*?[])", "[\\1]", normalizePath(path, winslash = "/"))
  as.character(DBI::dbQuoteString(con, path))
}

.parquet_name <- function(ddi, fid) {
  nm <- ddi$files$name[ddi$files$file_id == fid]
  paste0(gsub("[^A-Za-z0-9._-]+", "_", paste0(fid, "_", nm)), ".parquet")
}

.choose_csv_archive <- function(files, archive) {
  nms <- files$name
  data_file <- grepl("\\.(zip|rar|7z|tar|csv)$", nms, ignore.case = TRUE)
  keep <- if (is.null(archive)) data_file & grepl("csv", nms, ignore.case = TRUE) else tolower(nms) == tolower(archive)
  if (sum(keep) == 1L) {
    return(nms[keep])
  }
  message(
    if (any(keep)) "More than one file can contain CSV data. " else "Cannot find a CSV archive. ",
    "Set `archive` to one of: ", paste(nms[data_file], collapse = ", ")
  )
  NULL
}

# DuckDB needs an extension to read Windows-1252
.recode_to_utf8 <- function(path, out) {
  # R only warns if the disk is full
  old <- options(warn = 2)
  on.exit(options(old), add = TRUE)
  from <- file(path, "rb")
  on.exit(close(from), add = TRUE)
  to <- file(out, "wb")
  on.exit(close(to), add = TRUE)
  while (length(bytes <- readBin(from, "raw", 2^24)) > 0L) {
    new <- iconv(list(bytes), "CP1252", "UTF-8", toRaw = TRUE)[[1L]]
    # latin1 defines the few bytes that CP1252 does not
    if (is.null(new)) new <- iconv(list(bytes), "latin1", "UTF-8", toRaw = TRUE)[[1L]]
    writeBin(new, to)
  }
  out
}

# text if conversion to double loses information; leading zeros do not count
# because MoSPI pads inconsistently ("01" and "1")
.csv_to_parquet <- function(con, csv, dir, ddi, seen, csv_name = csv) {
  id <- function(x) as.character(DBI::dbQuoteIdentifier(con, x))
  str <- function(x) as.character(DBI::dbQuoteString(con, x))
  src <- paste0(
    "read_csv(", .duckdb_path(con, csv), ", hive_partitioning = false, all_varchar = true, header = true, delim = ',', quote = '\"', ",
    "escape = '\"')"
  )
  cols <- DBI::dbGetQuery(con, paste0("DESCRIBE SELECT * FROM ", src))$column_name
  fid <- .match_csv_to_ddi(csv_name, cols, ddi)
  if (is.na(fid)) {
    stop("its columns are not the same as in the codebook.")
  }
  if (fid %in% seen) {
    return(list(file_id = fid, duplicate = TRUE))
  }
  num <- .numeric_ddi_vars(ddi, fid)
  num <- cols[tolower(cols) %in% tolower(num)]
  part <- tempfile(".mospi-pq-", tmpdir = dir, fileext = ".tmp")
  on.exit(unlink(part, expand = FALSE), add = TRUE)
  v <- paste0("trim(", vapply(num, id, character(1)), ")")
  bad <- if (length(num) > 0L) {
    paste0(
      ", count(*) FILTER (", v, " <> '' AND (TRY_CAST(", v, " AS DOUBLE) IS NULL OR regexp_matches(", v,
      ", '^-?0*[1-9][0-9]{15,}'))) AS b", seq_along(num),
      collapse = ""
    )
  }
  counts <- unlist(DBI::dbGetQuery(con, paste0("SELECT count(*) AS n", bad, " FROM ", src)))
  text <- num[counts[-1L] > 0]
  num <- setdiff(num, text)
  expr <- vapply(cols, function(x) {
    if (x %in% num) paste0("TRY_CAST(trim(", id(x), ") AS DOUBLE) AS ", id(x)) else id(x)
  }, character(1))
  DBI::dbExecute(con, paste0(
    "COPY (SELECT ", paste(expr, collapse = ", "), " FROM ", src, ") TO ", str(part),
    " (FORMAT PARQUET, COMPRESSION ZSTD)"
  ))
  out <- file.path(dir, .parquet_name(ddi, fid))
  if (!.atomic_rename(part, out)) {
    stop("cannot write '", out, "'")
  }
  list(file_id = fid, duplicate = FALSE, rows = counts[[1L]], text = text)
}

# get_csv(i) gives the path of the i-th CSV; complete is TRUE if all CSVs are good
.convert_csv_files <- function(n, get_csv, dir, ddi, extracted) {
  tmp <- tempfile("duckdb-", tmpdir = dir)
  dir.create(tmp)
  con <- .duckdb_connect(":memory:")
  DBI::dbExecute(con, paste0("SET temp_directory = ", DBI::dbQuoteString(con, tmp)))
  on.exit(
    {
      DBI::dbDisconnect(con, shutdown = TRUE)
      unlink(tmp, recursive = TRUE, expand = FALSE)
    },
    add = TRUE
  )
  all_ok <- TRUE
  written <- seen <- character(0)
  for (i in seq_len(n)) {
    csv <- get_csv(i)
    convert <- function(path) {
      tryCatch(.csv_to_parquet(con, path(), dir, ddi, seen, csv_name = csv), error = identity)
    }
    res <- convert(function() csv)
    if (inherits(res, "error") && grepl("utf-8", conditionMessage(res), ignore.case = TRUE)) {
      res <- convert(function() .recode_to_utf8(csv, file.path(tmp, "utf8.csv")))
    }
    unlink(file.path(tmp, "utf8.csv"), expand = FALSE)
    if (extracted) unlink(csv, expand = FALSE)
    if (inherits(res, "error")) {
      all_ok <- FALSE
      message("Cannot convert '", basename(csv), "': ", conditionMessage(res))
      next
    }
    seen <- union(seen, res$file_id)
    if (res$duplicate) {
      # it is not known which file is correct
      all_ok <- FALSE
      written <- setdiff(written, res$file_id)
      unlink(file.path(dir, .parquet_name(ddi, res$file_id)), expand = FALSE)
      message("More than one CSV file matches the table ", res$file_id, ", so it was not converted: '", basename(csv), "'.")
      next
    }
    written <- union(written, res$file_id)
    message("Converted '", basename(csv), "' (", format(res$rows, big.mark = ","), " rows).")
    all_ok <- .rows_match(ddi, res$file_id, res$rows) && all_ok
    if (length(res$text) > 0L) {
      message("  Kept as text (not all values are numbers of 15 digits or less): ", paste(res$text, collapse = ", "))
    }
  }
  list(written = written, complete = all_ok)
}

.rows_match <- function(ddi, fid, rows) {
  cases <- ddi$files$cases[ddi$files$file_id == fid]
  if (is.na(cases) || cases == rows) {
    return(TRUE)
  }
  warning(
    "The table '", ddi$files$name[ddi$files$file_id == fid], "' has ", rows,
    " rows, but the codebook gives ", cases, ".",
    call. = FALSE
  )
  FALSE
}

#' Open a survey table for statistics without reading it into memory
#'
#' Downloads the CSV archive of a dataset, converts each table in it to
#' Parquet, deletes the archive and the CSV files, and opens one table. The
#' MoSPI portal supplies only full files, so the first call downloads the
#' archive. Later calls open the Parquet file and do not download data.
#'
#' The result is a DuckDB table. Use 'dplyr' verbs on it, then
#' `dplyr::collect()`. DuckDB reads only the columns that the calculation
#' needs. You can join the tables that this function opens.
#'
#' The codebook gives the column types. Columns with value labels stay text.
#' A number column also stays text if it has values that are not numbers
#' or that have more than 15 digits. If the number of rows is
#' different from the codebook, the function gives a warning.
#'
#' The function keeps the archive if it cannot convert all tables, or if the
#' archive was in the folder before the call.
#'
#' This function needs the packages `dplyr`, `dbplyr`, `duckdb`, `DBI`,
#' and `xml2`, and an API key for the dataset (see [mospi_key_url()]). For fixed-width text
#' files, use [read_microdata()].
#'
#' @param dataset_id Dataset `idno`, numeric portal `id`, or a survey name that
#'   matches one dataset. You can also use a [get_metadata()] result or one row
#'   of [list_datasets()].
#' @param file Name or `file_id` of the table in the codebook. You can omit it
#'   if the codebook has only one table.
#' @param dir Folder for the Parquet files. The function makes a subfolder for
#'   the dataset.
#' @param archive Optional name of the portal file to download. Use it if the
#'   function cannot find the CSV archive (see [list_files()]).
#' @param overwrite If `TRUE`, download and convert the data again.
#' @param api_key Optional API key. If `NULL`, [mospi_key_get()] finds the key.
#'
#' @return A lazy 'dplyr' table, or `NULL` if the function cannot open the table.
#' @export
#'
#' @examples
#' \dontrun{
#' library(dplyr)
#' persons <- open_microdata("DDI-IND-CSO-PLFS-2020-21", "perv1", dir = "data")
#' persons |>
#'   count(Sector) |>
#'   collect()
#' }
open_microdata <- function(dataset_id, file = NULL, dir, archive = NULL,
                           overwrite = FALSE, api_key = NULL) {
  need <- c("dplyr", "dbplyr", "duckdb", "DBI", "xml2")
  missing_pkgs <- need[!vapply(need, requireNamespace, logical(1), quietly = TRUE)]
  if (length(missing_pkgs) > 0L) {
    message("open_microdata() needs these packages: ", paste(missing_pkgs, collapse = ", "))
    return(NULL)
  }
  if (missing(dir) || !.is_nonempty_string(dir)) {
    message("Set `dir` to the folder for the Parquet files.")
    return(NULL)
  }
  if (!is.null(archive) && !.is_nonempty_string(archive)) {
    message("archive must be a single non-empty character string.")
    return(NULL)
  }
  idno <- .resolve_dataset_idno(dataset_id)
  folder <- if (is.null(idno)) NULL else .safe_filename(idno)
  if (is.null(folder)) {
    return(NULL)
  }
  dir <- file.path(path.expand(dir), folder)
  xml <- file.path(dir, "codebook.xml")
  ddi <- if (file.exists(xml) && !isTRUE(overwrite)) read_ddi(xml) else get_codebook(idno, dest_path = xml)
  fid <- if (is.null(ddi)) NULL else .resolve_ddi_file(ddi, file)
  if (is.null(fid)) {
    return(NULL)
  }
  out <- file.path(dir, .parquet_name(ddi, fid))
  reuse <- file.exists(out) && !isTRUE(overwrite)
  if (!reuse) {
    written <- tryCatch(
      .download_as_parquet(idno, dir, ddi, archive, overwrite, api_key),
      error = function(e) {
        message("Cannot convert the data: ", conditionMessage(e))
        NULL
      }
    )
    if (is.null(written)) {
      return(NULL)
    }
    if (!fid %in% written) {
      message("The download did not give the table '", file, "'.")
      return(NULL)
    }
  }
  tryCatch(
    {
      con <- .microdata_connection()
      # the path keeps tables from different folders apart
      view <- paste(fid, normalizePath(out, winslash = "/"))
      DBI::dbExecute(con, paste0(
        "CREATE OR REPLACE VIEW ", DBI::dbQuoteIdentifier(con, view),
        " AS SELECT * FROM read_parquet(", .duckdb_path(con, out), ", hive_partitioning = false)"
      ))
      if (reuse) {
        n <- DBI::dbGetQuery(con, paste("SELECT count(*) AS n FROM", DBI::dbQuoteIdentifier(con, view)))$n
        .rows_match(ddi, fid, n)
      }
      dplyr::tbl(con, view)
    },
    error = function(e) {
      message("Cannot open '", out, "': ", conditionMessage(e), "\nSet `overwrite = TRUE` to make it again.")
      NULL
    }
  )
}

.microdata_env <- new.env(parent = emptyenv())

# dplyr joins only tables that share a connection
.microdata_connection <- function() {
  con <- .microdata_env$con
  if (is.null(con) || !DBI::dbIsValid(con)) {
    con <- .duckdb_connect(":memory:")
    DBI::dbExecute(con, paste0("SET temp_directory = ", DBI::dbQuoteString(con, tempfile("mospi-duckdb-"))))
    .microdata_env$con <- con
  }
  con
}

# NULL if the file is not a zip file that R can read
.zip_members <- function(path) {
  info <- tryCatch(suppressWarnings(utils::unzip(path, list = TRUE)), error = function(e) NULL)
  if (is.null(info) || .has_unsafe_paths(info$Name)) {
    return(NULL)
  }
  info$Name[!grepl("/$", info$Name)]
}

.unzip_one <- function(path, member, dir) {
  info <- utils::unzip(path, list = TRUE)
  out <- suppressWarnings(utils::unzip(path, member, exdir = dir, junkpaths = TRUE))
  if (length(out) != 1L || !isTRUE(file.size(out) == info$Length[info$Name == member])) {
    stop("cannot extract '", member, "'. Check the free disk space.")
  }
  out
}

# file_ids of the new tables, or NULL if there is no CSV data
.download_as_parquet <- function(idno, dir, ddi, archive, overwrite, api_key) {
  files <- list_files(idno, api_key)
  if (is.null(files) || nrow(files) == 0L) {
    return(NULL)
  }
  name <- .choose_csv_archive(files, archive)
  if (is.null(name)) {
    return(NULL)
  }
  raw <- file.path(dir, "raw")
  # do not delete an archive that the user put there
  keep <- isTRUE(file.exists(file.path(raw, .safe_filename(name))))
  path <- download_file(idno, name, raw, api_key, overwrite = overwrite, .files_cache = files)
  if (is.null(path)) {
    return(NULL)
  }
  csvs <- path
  get_csv <- function(i) csvs[[i]]
  csv_dir <- tempfile("csv-", tmpdir = raw)
  on.exit(unlink(csv_dir, recursive = TRUE, expand = FALSE), add = TRUE)
  extracted <- !grepl("\\.csv$", path, ignore.case = TRUE)
  if (extracted) {
    members <- .zip_members(path)
    if (is.null(members)) {
      members <- extract_archive(path, csv_dir)
    } else {
      # one file at a time; a full survey can need many GB
      get_csv <- function(i) .unzip_one(path, csvs[[i]], csv_dir)
    }
    csvs <- grep("\\.csv$", members, value = TRUE, ignore.case = TRUE)
  }
  if (length(csvs) == 0L) {
    message(
      "'", name, "' does not contain CSV files. File types in it: ",
      paste(unique(tools::file_ext(members)), collapse = ", "),
      ". The archive is kept in '", raw, "'."
    )
    return(NULL)
  }
  res <- .convert_csv_files(length(csvs), get_csv, dir, ddi, extracted)
  if (res$complete && !keep) {
    unlink(path, expand = FALSE)
    unlink(csv_dir, recursive = TRUE, expand = FALSE)
    if (length(list.files(raw, all.files = TRUE, no.. = TRUE)) == 0L) {
      unlink(raw, recursive = TRUE, expand = FALSE)
    }
  } else {
    message("The archive is kept in '", raw, "'.")
  }
  res$written
}
