isolate_keys <- function(env = parent.frame()) {
  store <- withr::local_tempfile(fileext = ".json", .local_envir = env)
  # also the real dataset keys of the person who runs the tests
  mine <- grep("^MOSPI_", names(Sys.getenv()), value = TRUE)
  vars <- c(stats::setNames(rep(NA_character_, length(mine)), mine), MOSPI_KEYS_FILE = store)
  withr::local_envvar(vars[!duplicated(names(vars), fromLast = TRUE)], .local_envir = env)
  withr::local_options(
    mospiR.keys = NULL,
    mospiR.cache = FALSE,
    mospiR.key_fallback = NULL,
    mospiR.max_key_attempts = NULL,
    .local_envir = env
  )
  mospiR:::.clear_session_keys()
  mospiR:::.clear_cache()
  withr::defer(
    {
      mospiR:::.clear_session_keys()
      mospiR:::.clear_cache()
    },
    envir = env
  )
  store
}

reject_key <- function(status, body) {
  stop(errorCondition(
    paste0("HTTP ", status, "."),
    class = c(paste0("httr2_http_", status), "httr2_http", "httr2_error"),
    resp = httr2::response(status, body = charToRaw(body))
  ))
}

two_files_json <- '{"files":[{"name":"a.csv","base64":"YQ=="},{"name":"b.csv","base64":"Yg=="}]}'

test_key <- list(key = "key", source = "argument", tier = "explicit")

catalog_rows <- list(
  nhts = list(id = "310", idno = "DDI-IND-NSO-DTES-2025-26", title = "National Household Travel Survey July 2025-June 2026", repo_title = "Other Surveys"),
  hces23 = list(id = "237", idno = "DDI-IND-MOSPI-NSS-HCES23-24", title = "Household Consumption Expenditure Survey: 2023-24", repo_title = "HCES"),
  hces22 = list(id = "224", idno = "DDI-IND-MOSPI-NSSO-HCES22-23", title = "Household Consumption Expenditure Survey: 2022-23", repo_title = "HCES"),
  plfs = list(id = "206", idno = "DDI-IND-CSO-PLFS-2020-21", title = "Periodic Labour Force Survey 2020-21", repo_title = "PLFS")
)

fake_catalog <- function(rows) {
  list(result = list(total = as.character(length(rows)), limit = "500", rows = unname(rows)))
}
