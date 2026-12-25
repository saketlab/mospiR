test_that("dataset env var sanitization and key masking work cleanly", {
  expect_equal(
    mospiR:::.dataset_env_var("DDI-IND-MOSPI-NSSO-68Rnd-Sch1.0-July2011-June2012"),
    "MOSPI_KEY_DDI_IND_MOSPI_NSSO_68RND_SCH1_0_JULY2011_JUNE2012"
  )
  expect_equal(mospiR:::.dataset_env_var(206), "MOSPI_KEY_206")
  expect_equal(mospiR:::.mask_api_key("short"), "****")
  expect_equal(mospiR:::.mask_api_key("secret-api-key-9876"), "****9876")
  expect_equal(mospiR:::.mask_api_key(""), "")
})

test_that("mospi_key_get resolves dataset keys in strict priority order", {
  store <- isolate_keys()
  ds <- "DDI-IND-NSO-ASI-2020-21"

  # each block adds a higher-priority source
  withr::local_envvar(MOSPI_API_KEY = "global-alt-key")
  expect_equal(mospi_key_get(ds), "global-alt-key")

  withr::local_envvar(MOSPI_KEY = "global-main-key")
  expect_equal(mospi_key_get(ds), "global-main-key")

  expect_message(mospi_key_set(ds, "disk-store-key-1111", persist = TRUE), "Saved API key")
  mospiR:::.clear_session_keys()
  expect_true(file.exists(store))
  if (.Platform$OS.type != "windows") {
    expect_equal(as.character(file.info(store)$mode), "600")
  }
  expect_equal(mospi_key_get(ds), "disk-store-key-1111")
  expect_equal(mospi_key_get(tolower(ds)), "disk-store-key-1111")

  withr::local_envvar(MOSPI_KEY_DDI_IND_NSO_ASI_2020_21 = "env-ds-key-2222")
  expect_equal(mospi_key_get(ds), "env-ds-key-2222")

  withr::local_options(mospiR.keys = structure("opt-ds-key-3333", names = ds))
  expect_equal(mospi_key_get(ds), "opt-ds-key-3333")

  suppressMessages(mospi_key_set(ds, "session-key-4444", persist = FALSE))
  expect_equal(mospi_key_get(ds), "session-key-4444")

  info <- mospiR:::.resolve_api_key_info("explicit-key-5555", dataset_id = ds)
  expect_equal(info$key, "explicit-key-5555")
  expect_equal(info$source, "argument")
})

test_that("dataset key lookup bridges idno and numeric portal id both ways", {
  isolate_keys()
  catalog <- fake_catalog(list(
    list(id = "275", idno = "DDI-IND-NSO-ASI-2020-21", title = "ASI 2020-21"),
    list(id = "206", idno = "DDI-IND-CSO-PLFS-2020-21", title = "PLFS 2020-21")
  ))

  cat_calls <- 0L
  local_mocked_bindings(
    .fetch_catalog_page = function(page, page_size = 500L) {
      cat_calls <<- cat_calls + 1L
      catalog
    }
  )

  withr::local_envvar(MOSPI_KEY_275 = "asi-numeric-key-1234")
  expect_equal(mospi_key_get("DDI-IND-NSO-ASI-2020-21"), "asi-numeric-key-1234")
  expect_equal(cat_calls, 1L)

  # served from the cached catalog
  withr::local_envvar(MOSPI_KEY_DDI_IND_CSO_PLFS_2020_21 = "plfs-idno-key-5678")
  expect_equal(mospi_key_get(206), "plfs-idno-key-5678")
  expect_equal(cat_calls, 1L)

  # a global key alone needs no catalog fetch
  mospiR:::.clear_cache()
  withr::local_envvar(
    MOSPI_KEY_275 = "",
    MOSPI_KEY_DDI_IND_CSO_PLFS_2020_21 = "",
    MOSPI_KEY = "global-only-key"
  )
  expect_equal(mospi_key_get("DDI-IND-NSO-ASI-2020-21"), "global-only-key")
  expect_equal(cat_calls, 1L)
})

test_that("mospi_key_set, mospi_key_remove, and mospi_key_list manage secrets safely", {
  store <- isolate_keys()

  expect_message(expect_null(mospi_key_set("DDI-1", "   ")), "blank")
  expect_message(expect_null(mospi_key_set("DDI-1", "bad\nkey")), "control")
  expect_message(expect_null(mospi_key_set("", "valid-key")), "dataset_id")

  expect_message(expect_true(mospi_key_set("DDI-1", "my-super-secret-1111", persist = FALSE)), "\\*\\*\\*\\*1111")
  expect_false(file.exists(store))

  suppressMessages(mospi_key_set("DDI-2", "another-secret-2222", persist = TRUE))
  withr::local_envvar(MOSPI_KEY_206 = "env-secret-3333", MOSPI_KEY = "global-secret-4444")
  ks <- mospi_key_list()
  expect_true(is.data.frame(ks))
  expect_equal(attr(ks, "store_path"), store)
  expect_true(all(c("DDI-1", "DDI-2", "206", "(global)") %in% ks$dataset_id))
  combined <- paste(unlist(ks), collapse = " ")
  expect_false(grepl("my-super-secret|another-secret|env-secret|global-secret", combined))
  expect_match(combined, "\\*\\*\\*\\*1111")
  expect_match(combined, "\\*\\*\\*\\*2222")
  expect_match(combined, "\\*\\*\\*\\*3333")
  expect_match(combined, "\\*\\*\\*\\*4444")

  expect_message(expect_true(mospi_key_remove("DDI-2", persist = TRUE)), "Removed")
  expect_false(file.exists(store))
  expect_message(expect_false(mospi_key_remove("DDI-2", persist = TRUE)), "No saved API key")

  writeLines("{not valid json", store)
  expect_message(res <- mospiR:::.read_key_store(store), "Cannot read MoSPI key store")
  expect_null(res)

  damaged <- '{"DDI-A": "secret-aaaa-1111", "DDI-B": "secret-bbbb-2222",}'
  writeLines(damaged, store)
  msgs <- capture_messages({
    expect_null(mospi_key_set("DDI-C", "secret-cccc-3333", persist = TRUE))
    expect_null(mospi_key_remove("DDI-A", persist = TRUE))
    mospi_key_list()
  })
  expect_equal(readLines(store), damaged)
  expect_false(any(grepl("secret-", msgs)))
})

test_that("mospi_key_url and get_metadata return direct Get Microdata URLs", {
  isolate_keys()

  # a numeric id needs no request
  expect_equal(
    mospi_key_url(206),
    "https://microdata.gov.in/NADA/index.php/catalog/206/get-microdata"
  )

  # an idno goes through get_metadata() if the catalog is not available
  local_mocked_bindings(
    .request_with_retry = function(url, api_key = NULL, ...) {
      httr2::response(
        200L,
        headers = list(`Content-Type` = "application/json"),
        body = charToRaw('{"dataset":{"id":"206","idno":"DDI-IND-CSO-PLFS-2020-21","title":"PLFS"}}')
      )
    }
  )
  meta <- get_metadata("DDI-IND-CSO-PLFS-2020-21")
  expect_equal(meta$microdata_url, "https://microdata.gov.in/NADA/index.php/catalog/206/get-microdata")
  expect_output(print(meta), "get-microdata")
  expect_equal(
    mospi_key_url("DDI-IND-CSO-PLFS-2020-21"),
    "https://microdata.gov.in/NADA/index.php/catalog/206/get-microdata"
  )
})

test_that("an uncached idno resolves from the catalog without a metadata request", {
  isolate_keys()
  urls <- character(0)
  local_mocked_bindings(.request_with_retry = function(url, ...) {
    urls <<- c(urls, url)
    httr2::response_json(body = fake_catalog(catalog_rows))
  })
  expect_match(mospi_key_url("DDI-IND-CSO-PLFS-2020-21"), "/catalog/206/")
  expect_length(urls, 1L)
  expect_match(urls, "/catalog/search")
})

test_that("list_files uses per-dataset key and emits actionable HTTP 403 hint with URL", {
  isolate_keys()
  withr::local_envvar(MOSPI_KEY = "wrong-global-key", MOSPI_KEY_206 = "right-plfs-key")

  mospiR:::.cache_set(
    mospiR:::.catalog_cache_key(mospiR:::.base_url()),
    data.frame(
      id = c("206", "275"),
      idno = c("DDI-IND-CSO-PLFS-2020-21", "DDI-IND-NSO-ASI-2020-21"),
      title = c("PLFS", "ASI"),
      stringsAsFactors = FALSE
    )
  )

  seen_keys <- character(0)
  local_mocked_bindings(
    .request_with_retry = function(url, api_key = NULL, ...) {
      seen_keys <<- c(seen_keys, api_key)
      if (grepl("PLFS-2020-21", url, fixed = TRUE) && identical(api_key, "right-plfs-key")) {
        return(httr2::response(200L, body = charToRaw('{"files":[{"name":"a.zip","base64":"YQ==","size":"1 KB"}]}')))
      }
      reject_key(403L, '{"status":false,"error":"Invalid API key "}')
    }
  )

  files <- list_files("DDI-IND-CSO-PLFS-2020-21")
  expect_equal(seen_keys, "right-plfs-key")
  expect_equal(files$name, "a.zip")

  withr::local_options(mospiR.key_fallback = FALSE)
  seen_keys <- character(0)
  msgs <- capture_messages(res <- list_files("DDI-IND-NSO-ASI-2020-21"))
  expect_null(res)
  expect_equal(seen_keys, "wrong-global-key")
  full_msg <- paste(msgs, collapse = "\n")
  expect_match(full_msg, "global MOSPI_KEY", fixed = TRUE)
  expect_match(full_msg, "Invalid API key", fixed = TRUE)
  expect_match(full_msg, "catalog/275/get-microdata", fixed = TRUE)
  expect_match(full_msg, "MOSPI_KEY_275", fixed = TRUE)

  # the portal also uses HTTP 400 for a key of another dataset
  local_mocked_bindings(
    .request_with_retry = function(url, api_key = NULL, ...) {
      reject_key(400L, '{"status":false,"message":"Invalid API Key and Study ID"}')
    }
  )
  msgs400 <- capture_messages(res400 <- list_files("DDI-IND-NSO-ASI-2020-21"))
  expect_null(res400)
  full_msg400 <- paste(msgs400, collapse = "\n")
  expect_match(full_msg400, "Invalid API Key and Study ID", fixed = TRUE)
  expect_match(full_msg400, "catalog/275/get-microdata", fixed = TRUE)
})

test_that("mospi_sitrep reports per-dataset keys without leaking raw secrets", {
  isolate_keys()
  suppressMessages(mospi_key_set("DDI-IND-NSO-ASI-2020-21", "top-secret-asi-9999", persist = TRUE))
  withr::local_envvar(MOSPI_KEY_206 = "top-secret-plfs-8888")

  out <- capture.output(sr <- mospi_sitrep())
  txt <- paste(out, collapse = "\n")
  expect_equal(nrow(sr$dataset_keys), 2L)
  expect_match(txt, "2 configured")
  expect_false(grepl("top-secret-asi|top-secret-plfs", txt))
})

test_that("CLI key subcommands (url, set, list, remove) and completions work end-to-end", {
  store <- isolate_keys()

  u_out <- capture.output(code_u <- mospiR:::.cli_main(c("key", "url", "206")))
  expect_equal(code_u, 0L)
  expect_equal(u_out, "https://microdata.gov.in/NADA/index.php/catalog/206/get-microdata")

  u_json <- capture.output(code_uj <- mospiR:::.cli_main(c("key", "url", "206", "--format", "json")))
  expect_equal(code_uj, 0L)
  expect_equal(jsonlite::fromJSON(paste(u_json, collapse = "\n"))$microdata_url, u_out)

  local_mocked_bindings(
    .cli_read_secret_line = function(prompt = NULL) "cli-secret-key-4321"
  )
  expect_message(
    expect_equal(mospiR:::.cli_main(c("key", "set", "DDI-IND-NSO-ASI-2020-21", "--stdin")), 0L),
    "\\*\\*\\*\\*4321"
  )
  expect_true(file.exists(store))

  mospiR:::.clear_session_keys()
  l_json <- capture.output(code_l <- mospiR:::.cli_main(c("keys", "list", "--format", "json")))
  expect_equal(code_l, 0L)
  parsed <- jsonlite::fromJSON(paste(l_json, collapse = "\n"))
  expect_equal(parsed$dataset_id, "DDI-IND-NSO-ASI-2020-21")
  expect_equal(parsed$key_masked, "****4321")
  expect_false(grepl("cli-secret-key", paste(l_json, collapse = "\n")))

  seen_key <- NULL
  local_mocked_bindings(
    .request_with_retry = function(url, api_key = NULL, ...) {
      seen_key <<- api_key
      httr2::response(200L, body = charToRaw('{"files":[{"name":"f.zip","base64":"Zg==","size":"2 KB"}]}'))
    }
  )
  expect_output(expect_equal(mospiR:::.cli_main(c("files", "DDI-IND-NSO-ASI-2020-21")), 0L), "f.zip")
  expect_equal(seen_key, "cli-secret-key-4321")

  expect_message(
    expect_equal(mospiR:::.cli_main(c("key", "remove", "DDI-IND-NSO-ASI-2020-21")), 0L),
    "Removed"
  )
  expect_false(file.exists(store))
  expect_message(
    expect_equal(mospiR:::.cli_main(c("key", "remove", "DDI-IND-NSO-ASI-2020-21")), 1L),
    "No saved API key"
  )

  bash_out <- paste(capture.output(mospiR:::.cli_main(c("completion", "bash"))), collapse = "\n")
  zsh_out <- paste(capture.output(mospiR:::.cli_main(c("completion", "zsh"))), collapse = "\n")
  expect_match(bash_out, "key_cmds=\"url set list remove\"", fixed = TRUE)
  expect_match(zsh_out, "key_cmds=", fixed = TRUE)
})

test_that("unique shorthand env vars and options match unambiguously and reject ambiguous shorthands", {
  isolate_keys()
  catalog <- fake_catalog(catalog_rows[c("nhts", "hces23", "hces22", "plfs")])

  local_mocked_bindings(
    .fetch_catalog_page = function(page, page_size = 500L) catalog
  )

  withr::local_envvar(
    MOSPI_KEY_NHTS = "nhts-key-1111",
    MOSPI_KEY_HCES_2023_24 = "hces23-key-2222"
  )
  expect_equal(mospi_key_get("DDI-IND-NSO-DTES-2025-26"), "nhts-key-1111")
  expect_equal(mospi_key_get(310), "nhts-key-1111")
  expect_equal(mospi_key_get("NHTS"), "nhts-key-1111")
  expect_equal(mospi_key_get("DDI-IND-MOSPI-NSS-HCES23-24"), "hces23-key-2222")
  expect_equal(mospi_key_get(237), "hces23-key-2222")

  withr::local_options(mospiR.keys = c(NHTS = "opt-nhts-key"))
  expect_equal(mospi_key_get("DDI-IND-NSO-DTES-2025-26"), "opt-nhts-key")

  withr::local_envvar(MOSPI_KEY_310 = "exact-310-key")
  expect_equal(mospi_key_get("DDI-IND-NSO-DTES-2025-26"), "exact-310-key")

  # a family key serves every HCES round
  withr::local_options(mospiR.keys = NULL)
  withr::local_envvar(
    MOSPI_KEY_NHTS = "",
    MOSPI_KEY_310 = "",
    MOSPI_KEY_HCES_2023_24 = "",
    MOSPI_KEY_HCES = "family-hces-key"
  )
  expect_equal(mospi_key_get("DDI-IND-MOSPI-NSS-HCES23-24"), "family-hces-key")
  expect_equal(mospi_key_get("DDI-IND-MOSPI-NSSO-HCES22-23"), "family-hces-key")
  # PLFS must not pick up the HCES key
  expect_message(expect_null(mospi_key_get("DDI-IND-CSO-PLFS-2020-21")), "not set")

  withr::local_envvar(MOSPI_KEY_HCES_2023_24 = "specific-hces23-key")
  expect_equal(mospi_key_get("DDI-IND-MOSPI-NSS-HCES23-24"), "specific-hces23-key")

  withr::local_envvar(MOSPI_KEY_206 = "plfs-key-3333")
  expect_no_message(expect_equal(mospi_key_get("DDI-IND-CSO-PLFS-2020-21"), "plfs-key-3333"))
})

test_that("list_files and downloads try HCES family key first and fall back through other MOSPI_ keys", {
  isolate_keys()
  catalog <- fake_catalog(catalog_rows[c("hces23", "hces22", "plfs")])

  # only MOSPI_BACKUP_KEY is valid; MOSPI_DEMO_DIR, MOSPI_USERNAME and MOSPI_FLAG are not keys
  withr::local_envvar(
    MOSPI_KEY_HCES = "hces-22-wrong-key",
    MOSPI_KEY = "old-global-key",
    MOSPI_PLFS_KEY = "plfs-only-key",
    MOSPI_BACKUP_KEY = "realhces23token1234567890",
    MOSPI_DEMO_DIR = "/tmp/not-a-key",
    MOSPI_USERNAME = "some-user-name-0001",
    MOSPI_FLAG = "true"
  )

  ks <- mospi_key_list()
  expect_false(any(grepl("DEMO_DIR|FLAG|USERNAME", ks$source)))
  expect_true("env:MOSPI_PLFS_KEY" %in% ks$source)
  expect_true("env:MOSPI_BACKUP_KEY" %in% ks$source)

  tried_fileslist <- character(0)
  tried_download <- character(0)
  dir <- withr::local_tempdir()

  local_mocked_bindings(
    .fetch_catalog_page = function(page, page_size = 500L) catalog,
    .request_with_retry = function(url, api_key = NULL, path = NULL, ...) {
      if (grepl("/fileslist$", url)) {
        tried_fileslist <<- c(tried_fileslist, api_key)
        if (identical(api_key, "realhces23token1234567890")) {
          return(httr2::response(
            200L,
            body = charToRaw('{"files":[{"name":"a.xml","base64":"YQ==","size":"5 B"},{"name":"b.xlsx","base64":"Yg==","size":"5 B"}]}')
          ))
        }
        reject_key(400L, '{"status":false,"message":"Invalid API Key and Study ID"}')
      }
      tried_download <<- c(tried_download, api_key)
      if (!identical(api_key, "realhces23token1234567890")) {
        reject_key(400L, '{"status":false,"message":"Invalid API Key and Study ID"}')
      }
      writeBin(as.raw(1:5), path)
      httr2::response(200L)
    }
  )

  # the winning key is reused for both files, with no retry of rejected keys
  msgs <- capture_messages(paths <- download_dataset("DDI-IND-MOSPI-NSS-HCES23-24", dir))
  expect_equal(length(paths), 2L)
  expect_equal(tried_fileslist, c("hces-22-wrong-key", "old-global-key", "realhces23token1234567890"))
  expect_equal(tried_download, c("realhces23token1234567890", "realhces23token1234567890"))
  expect_match(paste(msgs, collapse = "\n"), "Using API key from env:MOSPI_BACKUP_KEY", fixed = TRUE)

  # .files_cache skips fileslist, so the download itself must fall back
  mospiR:::.clear_verified_key("DDI-IND-MOSPI-NSS-HCES23-24")
  tried_download <- character(0)
  cache_df <- data.frame(name = "c.xml", base64 = "Yw==", size = "5 B", stringsAsFactors = FALSE)
  out_c <- suppressMessages(download_file("DDI-IND-MOSPI-NSS-HCES23-24", "c.xml", dir, .files_cache = cache_df))
  expect_equal(basename(out_c), "c.xml")
  expect_equal(tried_download, c("hces-22-wrong-key", "old-global-key", "realhces23token1234567890"))

  # an explicit api_key never falls back
  mospiR:::.clear_verified_key("DDI-IND-MOSPI-NSS-HCES23-24")
  tried_fileslist <- character(0)
  expect_null(suppressMessages(list_files("DDI-IND-MOSPI-NSS-HCES23-24", api_key = "explicit-wrong")))
  expect_equal(tried_fileslist, "explicit-wrong")

  withr::local_envvar(MOSPI_KEY_FALLBACK = "false")
  tried_fileslist <- character(0)
  expect_null(suppressMessages(list_files("DDI-IND-MOSPI-NSS-HCES23-24")))
  expect_equal(tried_fileslist, "hces-22-wrong-key")

  withr::local_envvar(MOSPI_KEY_FALLBACK = "")
  withr::local_options(mospiR.max_key_attempts = 2L)
  tried_fileslist <- character(0)
  expect_message(
    expect_null(list_files("DDI-IND-MOSPI-NSS-HCES23-24")),
    "tried 2 keys"
  )
  expect_equal(tried_fileslist, c("hces-22-wrong-key", "old-global-key"))
})

test_that("mospi_key_set, mospi_key_remove, mospi_key_url, and CLI support unique shorthands", {
  store <- isolate_keys()
  catalog <- fake_catalog(catalog_rows[c("nhts", "hces23", "hces22")])

  local_mocked_bindings(
    .fetch_catalog_page = function(page, page_size = 500L) catalog
  )

  expect_equal(
    mospi_key_url("NHTS"),
    "https://microdata.gov.in/NADA/index.php/catalog/310/get-microdata"
  )
  expect_equal(
    mospi_key_url("HCES 2023-24"),
    "https://microdata.gov.in/NADA/index.php/catalog/237/get-microdata"
  )
  expect_message(expect_null(mospi_key_url("HCES")), "matches 2 datasets")
  expect_message(expect_null(mospi_key_url("HTES")), "No dataset matched")

  expect_message(expect_null(mospi_key_set("HCES", "ambig-key")), "matches 2 datasets")
  expect_message(expect_null(mospi_key_set("HTES", "typo-key")), "No dataset matched")
  expect_message(
    expect_true(mospi_key_set("NHTS", "saved-nhts-9999", persist = TRUE)),
    "Resolved 'NHTS' to 'DDI-IND-NSO-DTES-2025-26'"
  )
  expect_equal(mospi_key_get("DDI-IND-NSO-DTES-2025-26"), "saved-nhts-9999")
  expect_equal(mospi_key_get("NHTS"), "saved-nhts-9999")
  expect_message(
    expect_true(mospi_key_remove("NHTS", persist = TRUE)),
    "Removed saved API key for 'DDI-IND-NSO-DTES-2025-26'"
  )
  expect_false(file.exists(store))

  # an unquoted multi-word shorthand arrives as separate arguments
  u_multi <- capture.output(code_u <- mospiR:::.cli_main(c("key", "url", "HCES", "2023-24")))
  expect_equal(code_u, 0L)
  expect_equal(u_multi, "https://microdata.gov.in/NADA/index.php/catalog/237/get-microdata")

  withr::local_envvar(MOSPI_KEY_NHTS = "cli-nhts-key-7777")
  seen_url <- NULL
  seen_key <- NULL
  local_mocked_bindings(
    .request_with_retry = function(url, api_key = NULL, ...) {
      seen_url <<- url
      seen_key <<- api_key
      httr2::response(200L, body = charToRaw('{"files":[{"name":"nhts.zip","base64":"YQ==","size":"5 MB"}]}'))
    }
  )
  expect_message(
    expect_output(expect_equal(mospiR:::.cli_main(c("files", "NHTS")), 0L), "nhts.zip"),
    "Matched dataset: DDI-IND-NSO-DTES-2025-26"
  )
  expect_match(seen_url, "DDI-IND-NSO-DTES-2025-26/fileslist$")
  expect_equal(seen_key, "cli-nhts-key-7777")

  expect_message(
    expect_equal(mospiR:::.cli_main(c("files", "HCES")), 1L),
    "matches 2 datasets"
  )
})

test_that("a full rejection is probed once, not again for every file", {
  isolate_keys()
  withr::local_envvar(MOSPI_KEY = "key-one", MOSPI_API_KEY = "key-two", MOSPI_KEY_OTHER = "key-three")
  tried <- character(0)
  local_mocked_bindings(
    .fetch_catalog_page = function(page, page_size = 500L) fake_catalog(catalog_rows["plfs"]),
    .request_with_retry = function(url, api_key = NULL, ...) {
      if (grepl("/fileslist$", url)) {
        files <- '{"files":[{"name":"a","base64":"YQ=="},{"name":"b","base64":"Yg=="},{"name":"c","base64":"Yw=="}]}'
        return(httr2::response(200L, body = charToRaw(files)))
      }
      tried <<- c(tried, api_key)
      reject_key(403L, '{"error":"Invalid API key"}')
    }
  )
  out <- suppressMessages(download_dataset("DDI-IND-CSO-PLFS-2020-21", withr::local_tempdir()))
  expect_length(out, 0L)
  expect_setequal(tried[1:3], c("key-one", "key-two", "key-three"))
  expect_length(tried, 5L)
})

test_that("a failed catalog fetch is not repeated within one command", {
  isolate_keys()
  withr::local_envvar(MOSPI_KEY_NHTS = "nhts-key-1111", MOSPI_KEY_206 = "plfs-key-3333")
  fetches <- 0L
  local_mocked_bindings(
    .fetch_catalog_page = function(page, page_size = 500L) {
      fetches <<- fetches + 1L
      NULL
    },
    .request_with_retry = function(url, api_key = NULL, ...) reject_key(403L, "{}")
  )
  expect_null(suppressMessages(list_files("DDI-IND-NSO-DTES-2025-26")))
  expect_equal(fetches, 1L)
})

test_that("dataset functions accept survey names and explain bad ones", {
  isolate_keys()
  urls <- character(0)
  local_mocked_bindings(
    .fetch_catalog_page = function(page, page_size = 500L) fake_catalog(catalog_rows),
    .request_with_retry = function(url, ...) {
      urls <<- c(urls, url)
      httr2::response(200L, body = charToRaw('{"dataset":{"id":"310"},"files":[]}'))
    }
  )
  dir <- withr::local_tempdir()

  expect_message(get_metadata("NHTS"), "Matched dataset: DDI-IND-NSO-DTES-2025-26")
  expect_match(urls, "catalog/DDI-IND-NSO-DTES-2025-26$")
  expect_message(list_files("NHTS", api_key = "k-explicit"), "Matched dataset")
  expect_match(urls[2], "DDI-IND-NSO-DTES-2025-26/fileslist$")

  for (f in list(get_metadata, list_files, get_ddi, function(id) download_dataset(id, dir))) {
    expect_message(f("HCES"), "matches 2 datasets")
    expect_message(f("HTES"), "No dataset matched 'HTES'")
  }
  expect_length(urls, 2L)
  expect_equal(nrow(list_datasets("HCES")), 2L)
})

test_that("a key saved for another dataset is never sent", {
  isolate_keys()
  local_mocked_bindings(
    .fetch_catalog_page = function(page, page_size = 500L) fake_catalog(catalog_rows),
    .request_with_retry = function(url, api_key = NULL, ...) {
      seen <<- c(seen, api_key)
      reject_key(403L, '{"error":"Invalid API key"}')
    }
  )
  withr::local_envvar(
    MOSPI_KEY = "global-key", MOSPI_KEY_NHTS = "nhts-key",
    MOSPI_KEY_310 = "nhts-id-key", MOSPI_BACKUP_KEY = "backup-key"
  )
  seen <- character(0)
  expect_message(expect_null(list_files("DDI-IND-MOSPI-NSS-HCES23-24")), "tried 2 keys")
  expect_equal(seen, c("global-key", "backup-key"))
})

test_that("HTTP 401 is not transient", {
  req <- NULL
  local_mocked_bindings(req_perform = function(r, ...) {
    req <<- r
    httr2::response(200L)
  })
  .request_with_retry("https://example.org/a")
  expect_false(req$policies$retry_is_transient(httr2::response(401L)))
  expect_true(req$policies$retry_is_transient(httr2::response(503L)))
})

test_that("mospi_key_remove keeps the stored key unless persist = TRUE", {
  isolate_keys()
  suppressMessages(mospi_key_set("DDI-1", "stored-key-1", persist = TRUE))
  suppressMessages(mospi_key_set("DDI-1", "session-key-1"))
  expect_message(expect_true(mospi_key_remove("DDI-1")), "set persist = TRUE")
  expect_equal(mospi_key_get("DDI-1"), "stored-key-1")
  suppressMessages(expect_true(mospi_key_remove("DDI-1", persist = TRUE)))
  expect_length(.read_key_store(), 0L)
})

test_that("mospi key set refuses a key in the command and does not show it", {
  isolate_keys()
  local_mocked_bindings(.cli_read_secret_line = function(prompt = NULL) stop("prompted"))
  for (args in list(c("237", "short-key"), c("DDI-X", "short-key"), c("NHTS", "a-long-secret-key-1234"))) {
    msgs <- capture_messages(code <- .cli_main(c("key", "set", args)))
    expect_equal(code, 1L)
    expect_match(msgs, "Give only the dataset ID", all = FALSE)
    expect_false(any(grepl(args[2L], msgs, fixed = TRUE)))
  }
})

test_that("the 0.2.0 names still work", {
  expect_identical(mospi_api_key, mospi_key_get)
  expect_identical(get_ddi, get_codebook)
})
