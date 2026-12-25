.mospi_session_keys <- new.env(parent = emptyenv())
.mospi_verified_keys <- new.env(parent = emptyenv())

.clear_session_keys <- function() {
  rm(list = ls(envir = .mospi_session_keys, all.names = TRUE), envir = .mospi_session_keys)
  rm(list = ls(envir = .mospi_verified_keys, all.names = TRUE), envir = .mospi_verified_keys)
  invisible(NULL)
}

# session names are case-sensitive, dataset ids are not
.drop_session_keys <- function(ids) {
  nms <- ls(envir = .mospi_session_keys, all.names = TRUE)
  hit <- nms[tolower(nms) %in% tolower(ids)]
  rm(list = hit, envir = .mospi_session_keys)
  length(hit) > 0L
}

.clear_verified_key <- function(dataset_id) {
  assign(tolower(dataset_id), NULL, envir = .mospi_verified_keys)
}

.record_verified_key <- function(dataset_id, cand) {
  assign(tolower(dataset_id), cand, envir = .mospi_verified_keys)
}

.get_verified_key <- function(dataset_id) {
  .mospi_verified_keys[[tolower(dataset_id)]]
}

.working_key <- function(dataset_id, default) {
  ver <- .get_verified_key(dataset_id)
  if (is.null(ver)) default else ver
}

.key_fallback_enabled <- function() {
  opt <- getOption("mospiR.key_fallback", NULL)
  if (is.logical(opt) && length(opt) == 1L && !is.na(opt)) {
    return(opt)
  }
  env_flag <- tolower(trimws(Sys.getenv("MOSPI_KEY_FALLBACK", unset = "")))
  if (env_flag %in% c("0", "false", "no")) {
    return(FALSE)
  }
  TRUE
}

.max_key_attempts <- function() {
  val <- suppressWarnings(as.integer(getOption("mospiR.max_key_attempts", 10L)))
  if (length(val) != 1L || is.na(val) || val < 1L) 10L else val
}

.mospi_keys_path <- function() {
  env_path <- trimws(Sys.getenv("MOSPI_KEYS_FILE", unset = ""))
  if (nzchar(env_path)) {
    return(path.expand(env_path))
  }
  file.path(tools::R_user_dir("mospiR", "config"), "keys.json")
}

.mask_api_key <- function(key) {
  if (!.is_nonempty_string(key)) {
    return("")
  }
  n <- nchar(key)
  if (n >= 10L) paste0("****", substr(key, n - 3L, n)) else "****"
}

# NULL if blank or has control characters
.clean_key <- function(x) {
  if (!.is_nonempty_string(x)) {
    return(NULL)
  }
  key <- trimws(x)
  if (!nzchar(key) || grepl("[\x01-\x1f\x7f]", key)) NULL else key
}

.clean_named_keys <- function(x) {
  out <- list()
  for (nm in names(x)) {
    if (nzchar(nm)) {
      out[[nm]] <- .clean_key(x[[nm]])
    }
  }
  out
}

.validate_api_key_value <- function(api_key) {
  if (!.is_nonempty_string(api_key)) {
    message("api_key must be a non-empty character string.")
    return(NULL)
  }
  key <- .clean_key(api_key)
  if (is.null(key)) {
    message("api_key must not be blank or contain control characters.")
  }
  key
}

.dataset_env_slug <- function(dataset_id) {
  slug <- gsub("^_+|_+$", "", gsub("[^A-Za-z0-9]+", "_", toupper(dataset_id)))
  if (!nzchar(slug)) NULL else slug
}

.dataset_env_var <- function(dataset_id) {
  slug <- .dataset_env_slug(dataset_id)
  if (is.null(slug)) NULL else paste0("MOSPI_KEY_", slug)
}

.MOSPI_NON_KEY_ENVS <- c("MOSPI_API_KEY", "MOSPI_KEY_FALLBACK")

.env_var_label <- function(nm) {
  if (grepl("^MOSPI_KEY_.+$", nm)) {
    sub("^MOSPI_KEY_", "", nm)
  } else {
    sub("_KEY$", "", sub("^MOSPI_", "", nm))
  }
}

# NULL if the file exists but cannot be used; callers must not overwrite it then
.read_key_store <- function(path = .mospi_keys_path()) {
  if (dir.exists(path) || !isTRUE(file.size(path) > 0)) {
    return(list())
  }
  parsed <- tryCatch(
    suppressWarnings(jsonlite::fromJSON(path, simplifyVector = FALSE)),
    error = function(e) NULL
  )
  if (!is.list(parsed) || (length(parsed) > 0L && is.null(names(parsed)))) {
    # the parser error can quote keys
    message(
      "Cannot read MoSPI key store '", path, "': the file is damaged or not readable. ",
      "Correct the file, or delete it and save your keys again."
    )
    return(NULL)
  }
  .clean_named_keys(parsed)
}

.write_key_store <- function(keys, path = .mospi_keys_path()) {
  if (dir.exists(path)) {
    message("Key store path is an existing directory: '", path, "'")
    return(FALSE)
  }
  if (length(keys) == 0L) {
    if (file.exists(path)) {
      unlink(path)
    }
    return(TRUE)
  }
  dir <- dirname(path)
  if (!dir.exists(dir)) {
    dir.create(dir, showWarnings = FALSE, recursive = TRUE, mode = "0700")
  }
  if (!dir.exists(dir)) {
    message("Cannot create key store directory '", dir, "'.")
    return(FALSE)
  }
  tmp <- tempfile(pattern = ".mospi-keys-", tmpdir = dir, fileext = ".tmp")
  on.exit(unlink(tmp), add = TRUE)
  tryCatch(
    {
      if (!file.create(tmp)) {
        return(FALSE)
      }
      if (.Platform$OS.type != "windows") {
        suppressWarnings(Sys.chmod(tmp, "0600"))
      }
      txt <- jsonlite::toJSON(keys, auto_unbox = TRUE, pretty = TRUE)
      writeLines(enc2utf8(as.character(txt)), con = tmp, useBytes = TRUE)
      if (!.atomic_rename(tmp, path)) {
        stop("cannot replace the file")
      }
      TRUE
    },
    error = function(e) {
      message("Cannot write MoSPI key store '", path, "': ", conditionMessage(e))
      FALSE
    }
  )
}

.is_numeric_id <- function(x) grepl("^[0-9]+$", x)

.is_shorthand_key_id <- function(id) {
  if (!.is_nonempty_string(id)) {
    return(FALSE)
  }
  s <- trimws(id)
  if (!nzchar(s) || .is_numeric_id(s)) {
    return(FALSE)
  }
  !grepl("^(I?DDI|IND)([-_ ]|$)", s, ignore.case = TRUE)
}

.get_catalog_df <- function(fetch = FALSE) {
  base <- .base_url()
  if (is.null(base)) {
    return(NULL)
  }
  cat_df <- .cache_get(.catalog_cache_key(base))
  if (is.null(cat_df) && isTRUE(fetch)) {
    # one command looks up the catalog many times; do not repeat a failed fetch
    fail_key <- paste0("failed:", .catalog_cache_key(base))
    failed_at <- .mospi_cache[[fail_key]]
    if (is.null(failed_at) || as.numeric(Sys.time()) - failed_at > 60) {
      cat_df <- suppressMessages(list_datasets())
      if (is.null(cat_df)) {
        assign(fail_key, as.numeric(Sys.time()), envir = .mospi_cache)
      }
    }
  }
  if (!is.data.frame(cat_df) || nrow(cat_df) == 0L ||
    !all(c("id", "idno") %in% names(cat_df))) {
    return(NULL)
  }
  cat_df
}

.lookup_catalog_pair <- function(id_chr, cat_df = .get_catalog_df()) {
  if (!.is_nonempty_string(id_chr) || is.null(cat_df)) {
    return(NULL)
  }
  if (.is_numeric_id(id_chr)) {
    idx <- match(id_chr, as.character(cat_df$id))
    if (!is.na(idx)) {
      return(list(id = id_chr, idno = as.character(cat_df$idno[idx])))
    }
  } else {
    idx <- match(tolower(id_chr), tolower(as.character(cat_df$idno)))
    if (!is.na(idx)) {
      return(list(id = as.character(cat_df$id[idx]), idno = as.character(cat_df$idno[idx])))
    }
  }
  NULL
}

.resolve_shorthand_dataset <- function(label, cat_df = .get_catalog_df(fetch = TRUE)) {
  if (!.is_nonempty_string(label)) {
    return(list(status = "none"))
  }
  if (is.null(cat_df)) {
    return(list(status = "unavailable"))
  }
  exact <- .lookup_catalog_pair(trimws(label), cat_df)
  if (!is.null(exact)) {
    return(list(status = "unique", id = exact$id, idno = exact$idno))
  }
  hits <- .filter_catalog_df(cat_df, gsub("[_-]+", " ", label))
  if (nrow(hits) == 0L) {
    return(list(status = "none"))
  }
  if (nrow(hits) == 1L) {
    return(list(
      status = "unique",
      id = as.character(hits$id[1L]),
      idno = as.character(hits$idno[1L]),
      title = if ("title" %in% names(hits)) as.character(hits$title[1L]) else NA_character_
    ))
  }
  list(status = "ambiguous", hits = hits)
}

.format_ambiguous_shorthand <- function(label, hits) {
  n_hits <- nrow(hits)
  n_show <- min(3L, n_hits)
  examples <- paste0(
    as.character(hits$idno[seq_len(n_show)]),
    " [id ", as.character(hits$id[seq_len(n_show)]), "]",
    collapse = ", "
  )
  paste0(
    "'", label, "' matches ", n_hits, " datasets (for example ", examples, "). ",
    "Use a dataset idno, a numeric id (for example ", as.character(hits$id[1L]),
    "), or a more specific name."
  )
}

.shorthand_pair <- function(label, cat_df) {
  r <- .resolve_shorthand_dataset(label, cat_df)
  if (identical(r$status, "unique")) r[c("id", "idno")] else NULL
}

# NULL if the name matches no dataset or more than one
.resolve_shorthand_or_message <- function(label) {
  r <- .resolve_shorthand_dataset(label)
  if (identical(r$status, "ambiguous")) {
    message(.format_ambiguous_shorthand(label, r$hits))
  } else if (identical(r$status, "none")) {
    message(
      "No dataset matched '", label, "'. To find one, use mospi_search(\"", label,
      "\") in R or 'mospi search' in a terminal."
    )
  }
  if (r$status %in% c("ambiguous", "none")) NULL else r
}

.get_dataset_env_keys <- function() {
  env <- Sys.getenv()
  nms <- grep("^MOSPI_(KEY_.+|.+_KEY)$", names(env), value = TRUE)
  nms <- setdiff(nms, .MOSPI_NON_KEY_ENVS)
  .clean_named_keys(env[nms[order(!grepl("^MOSPI_KEY_", nms), nms)]])
}

# entries are list(label, key, source, type), in precedence order
.configured_keys <- function() {
  entries <- function(type, keys, labels = names(keys), sources = rep(type, length(keys))) {
    lapply(seq_along(keys), function(i) {
      list(label = labels[i], key = keys[[i]], source = sources[i], type = type)
    })
  }
  session <- mget(ls(.mospi_session_keys, all.names = TRUE), envir = .mospi_session_keys)
  env <- .get_dataset_env_keys()
  c(
    entries("session", session),
    entries("option", .clean_named_keys(getOption("mospiR.keys"))),
    entries(
      "env", env,
      labels = vapply(names(env), .env_var_label, character(1), USE.NAMES = FALSE),
      sources = paste0("env:", names(env))
    ),
    entries("store", .read_key_store())
  )
}

.global_keys <- function() {
  vars <- c("MOSPI_KEY", "MOSPI_API_KEY")
  vals <- trimws(Sys.getenv(vars, unset = ""))
  lapply(which(nzchar(vals)), function(i) list(key = vals[[i]], source = vars[i]))
}

.entry_field <- function(entries, field) {
  vapply(entries, `[[`, character(1), field)
}

# at most one match per source; earlier candidates win
.match_exact_keys <- function(entries, candidates) {
  slugs <- unlist(lapply(candidates, .dataset_env_slug))
  hits <- lapply(c("session", "option", "env", "store"), function(type) {
    pool <- Filter(function(e) e$type == type, entries)
    wanted <- if (type == "env") slugs else candidates
    idx <- match(tolower(wanted), tolower(.entry_field(pool, "label")))
    pool[idx[!is.na(idx)][1L]]
  })
  Filter(Negate(is.null), unlist(hits, recursive = FALSE))
}

.classify_shorthand_keys <- function(entries, target, cat_df) {
  if (is.null(target)) {
    return(list())
  }
  is_target <- function(id, idno) tolower(idno) == tolower(target$idno) | id == target$id
  kind <- vapply(entries, function(entry) {
    r <- .resolve_shorthand_dataset(entry$label, cat_df)
    switch(r$status,
      unique = if (is_target(r$id, r$idno)) "shorthand" else "elsewhere",
      ambiguous = if (any(is_target(as.character(r$hits$id), as.character(r$hits$idno)))) "family" else "elsewhere",
      # names no dataset, e.g. MOSPI_BACKUP_KEY
      "unmatched"
    )
  }, character(1))
  split(entries, kind)
}

.collect_api_key_candidates <- function(dataset_id = NULL,
                                        include_other_keys = FALSE) {
  out <- list()
  seen <- character(0)
  add <- function(entries, tier) {
    for (e in entries) {
      if (!(e$key %in% seen)) {
        seen <<- c(seen, e$key)
        out[[length(out) + 1L]] <<- list(key = e$key, source = e$source, tier = tier)
      }
    }
  }
  globals <- .global_keys()
  if (is.null(dataset_id)) {
    add(globals, "global")
    return(out)
  }
  entries <- .configured_keys()
  labels <- .entry_field(entries, "label")
  is_short <- vapply(labels, .is_shorthand_key_id, logical(1))
  pair <- .lookup_catalog_pair(dataset_id)
  ids <- unique(c(dataset_id, pair$idno, pair$id))

  # skip a verified key the user has since removed
  ver <- .get_verified_key(dataset_id)
  if (!is.null(ver) && ver$key %in% .entry_field(c(entries, globals), "key")) {
    add(list(ver), "verified")
  }

  add(.match_exact_keys(entries, ids), "exact")

  is_shorthand <- .is_shorthand_key_id(dataset_id)
  target_in <- if (is_shorthand) .shorthand_pair else .lookup_catalog_pair
  need_more <- function() length(out) == 0L || isTRUE(include_other_keys)

  # fetch the catalog only if a key is stored under the other id format
  has_num_key <- any(.is_numeric_id(labels))
  has_idno_key <- any(!.is_numeric_id(labels) & !is_short)
  if (need_more() && ((!any(.is_numeric_id(ids)) && has_num_key) ||
    ((is_shorthand || all(.is_numeric_id(ids))) && has_idno_key))) {
    pair <- target_in(dataset_id, .get_catalog_df(fetch = TRUE))
    add(.match_exact_keys(entries, setdiff(c(pair$idno, pair$id), ids)), "exact")
  }

  # family: shorthand that matches several rounds, e.g. MOSPI_KEY_HCES
  groups <- list()
  if (need_more() && any(is_short)) {
    cat_df <- .get_catalog_df(fetch = TRUE)
    groups <- .classify_shorthand_keys(entries[is_short], target_in(dataset_id, cat_df), cat_df)
    add(groups$shorthand, "shorthand")
    add(groups$family, "family")
  }

  add(globals, "global")

  # never send a key that names another dataset
  if (isTRUE(include_other_keys)) {
    add(groups$unmatched, "other")
  }
  out
}

.dataset_key_setup_hint <- function(dataset_id = NULL) {
  if (is.null(dataset_id)) {
    return(paste0(
      "MoSPI issues a separate API key for each dataset on its 'Get Microdata' tab. ",
      "Use mospi_key_url(dataset_id) to open that page, then save the key with ",
      "mospi_key_set(dataset_id, persist = TRUE) or set MOSPI_KEY_<id> (or MOSPI_KEY) in ~/.Renviron."
    ))
  }
  id_chr <- as.character(dataset_id)
  num_id <- if (.is_numeric_id(id_chr)) id_chr else .lookup_catalog_pair(id_chr)$id

  key_url <- if (!is.null(num_id)) .microdata_url(num_id) else NULL
  url_part <- if (!is.null(key_url)) {
    paste0("Generate one at: ", key_url)
  } else {
    paste0("Run mospi_key_url(\"", id_chr, "\") to get the dataset access page URL.")
  }

  env_var <- .dataset_env_var(if (is.null(num_id)) id_chr else num_id)
  if (is.null(env_var)) env_var <- "MOSPI_KEY"

  paste0(
    "MoSPI requires a separate API key for each dataset from its 'Get Microdata' tab. ",
    url_part, " ",
    "Then save it with mospi_key_set(\"", id_chr, "\", persist = TRUE) or set ",
    env_var, " in ~/.Renviron."
  )
}

.extract_portal_error_message <- function(e) {
  if (is.null(e$resp) || !inherits(e$resp, "httr2_response")) {
    return("")
  }
  parsed <- tryCatch(.resp_json(e$resp), error = function(err) NULL)
  if (is.list(parsed)) {
    if (.is_nonempty_string(parsed$error)) {
      return(trimws(parsed$error))
    }
    if (.is_nonempty_string(parsed$message)) {
      return(trimws(parsed$message))
    }
  }
  ""
}

.is_key_rejection_error <- function(e) {
  if (inherits(e, "httr2_http_403") || inherits(e, "httr2_http_401")) {
    return(TRUE)
  }
  if (inherits(e, "httr2_http_400")) {
    portal_msg <- .extract_portal_error_message(e)
    return(grepl("api[[:space:]_-]*key", portal_msg, ignore.case = TRUE))
  }
  FALSE
}

.auth_error_hint <- function(e, dataset_id, key_source = NULL) {
  if (!.is_key_rejection_error(e)) {
    return("")
  }
  portal_msg <- .extract_portal_error_message(e)
  detail <- if (nzchar(portal_msg)) paste0(" Portal message: ", portal_msg, ".") else ""
  prefix <- if (identical(key_source, "MOSPI_KEY") || identical(key_source, "MOSPI_API_KEY")) {
    paste0(
      "\nThe global ", key_source, " was rejected for '", dataset_id, "'.",
      detail, " "
    )
  } else {
    paste0("\nAuthentication failed for '", dataset_id, "'.", detail, " ")
  }
  paste0(prefix, .dataset_key_setup_hint(dataset_id))
}

.message_key_not_set <- function(dataset_id = NULL) {
  target <- if (is.null(dataset_id)) "" else paste0(" for '", dataset_id, "'")
  message("MoSPI API key is not set", target, ". ", .dataset_key_setup_hint(dataset_id))
}

.resolve_api_key_candidates <- function(api_key = NULL, dataset_id = NULL) {
  if (!is.null(api_key)) {
    valid <- .validate_api_key_value(api_key)
    if (is.null(valid)) {
      return(list())
    }
    return(list(list(key = valid, source = "argument", tier = "explicit")))
  }
  cands <- .collect_api_key_candidates(dataset_id)
  if (length(cands) == 0L && !is.null(dataset_id) && .key_fallback_enabled()) {
    cands <- .collect_api_key_candidates(dataset_id, include_other_keys = TRUE)
  }
  if (length(cands) == 0L) {
    .message_key_not_set(dataset_id)
  }
  cands
}

.resolve_api_key_info <- function(api_key = NULL, dataset_id = NULL) {
  cands <- .resolve_api_key_candidates(api_key, dataset_id)
  if (length(cands) == 0L) NULL else cands[[1L]]
}

# returns list(ok, value or err, cand, tried) for the last attempt
.try_api_keys <- function(cands, attempt, dataset_id) {
  fallback <- !identical(cands[[1L]]$tier, "explicit") && .key_fallback_enabled()
  max_tries <- if (fallback) .max_key_attempts() else 1L
  i <- 0L
  repeat {
    i <- i + 1L
    cand <- cands[[i]]
    res <- tryCatch(
      list(ok = TRUE, value = attempt(cand$key)),
      error = function(e) list(ok = FALSE, err = e)
    )
    res$cand <- cand
    res$tried <- i
    if (res$ok || !fallback || !.is_key_rejection_error(res$err)) {
      return(res)
    }
    if (i == 1L) {
      more <- .collect_api_key_candidates(dataset_id, include_other_keys = TRUE)
      cands <- c(cands, Filter(function(m) !m$key %in% .entry_field(cands, "key"), more))
    }
    if (i >= min(length(cands), max_tries)) {
      return(res)
    }
  }
}

.message_key_failure <- function(prefix, res, dataset_id) {
  tried_note <- if (res$tried > 1L) paste0(" (tried ", res$tried, " keys)") else ""
  hint <- .auth_error_hint(res$err, dataset_id, key_source = res$cand$source)
  message(prefix, tried_note, ": ", conditionMessage(res$err), hint)
}

#' Read a MoSPI API key for a dataset or from the environment
#'
#' Reads an API key for `dataset_id` (or the global fallback key when
#' `dataset_id` is `NULL`). MoSPI issues a separate API key for each dataset on
#' its **Get Microdata** tab (see [mospi_key_url()]).
#'
#' For a `dataset_id`, `mospi_key_get()` looks for a key in this order:
#' 1. A key for the exact `idno` or numeric `id`: first from [mospi_key_set()]
#'    in this session, then `getOption("mospiR.keys")`, then the environment
#'    variables `MOSPI_KEY_<IDNO>` (upper case, other characters replaced by
#'    `_`) and `MOSPI_KEY_<ID>`, then the local key store (`keys.json` in
#'    `tools::R_user_dir("mospiR", "config")`, or the path in
#'    `MOSPI_KEYS_FILE`).
#' 2. A survey shorthand that matches only this dataset, such as
#'    `MOSPI_KEY_NHTS` or `MOSPI_KEY_HCES_2023_24`.
#' 3. A survey family name that matches several rounds, such as
#'    `MOSPI_KEY_HCES`.
#' 4. The global variables `MOSPI_KEY`, then `MOSPI_API_KEY`.
#'
#' `MOSPI_<NAME>_KEY` variables also work.
#'
#' If the portal rejects a key (HTTP 400, 401, or 403), [list_files()],
#' [download_file()], and [download_dataset()] try the next key in this order,
#' and then keys with a name that matches no dataset (such as
#' `MOSPI_BACKUP_KEY`), up to `options(mospiR.max_key_attempts = 10L)`. They
#' do not send a key that you saved for a different dataset. An explicit `api_key` has no
#' fallback. To turn the fallback off, set
#' `options(mospiR.key_fallback = FALSE)` or `MOSPI_KEY_FALLBACK=false`.
#'
#' @param dataset_id Optional dataset `idno` (for example
#'   `"DDI-IND-NSO-ASI-2020-21"`), numeric portal `id` (for example `275`), or
#'   unique survey shorthand (for example `"NHTS"`). If `NULL` (default),
#'   checks only global `MOSPI_KEY` and `MOSPI_API_KEY`.
#'
#' @return A single character string with the API key, or `NULL` if no key is
#'   set.
#' @export
#'
#' @examples
#' key <- mospi_key_get()
#' is.character(key) || is.null(key)
mospi_key_get <- function(dataset_id = NULL) {
  if (!is.null(dataset_id)) {
    dataset_id <- .normalize_dataset_id_arg(dataset_id)
    if (is.null(dataset_id)) {
      return(NULL)
    }
  }
  cands <- .collect_api_key_candidates(dataset_id)
  if (length(cands) == 0L) {
    .message_key_not_set(dataset_id)
    return(NULL)
  }
  cands[[1L]]$key
}

#' @rdname mospi_key_get
#' @export
mospi_api_key <- mospi_key_get

#' Save a dataset-specific MoSPI API key
#'
#' Stores an API key for `dataset_id` in the current R session
#' (`persist = FALSE`, default), or writes it to the local `mospiR` key store
#' (`persist = TRUE`) at `keys.json` in `tools::R_user_dir("mospiR", "config")`
#' (or the path in `MOSPI_KEYS_FILE`) with owner-only (`0600`) file permissions
#' on macOS and Linux.
#'
#' MoSPI generates a separate API key for each dataset on its **Get Microdata**
#' tab. Use [mospi_key_url()] to get that page URL.
#'
#' @param dataset_id Dataset `idno` (for example `"DDI-IND-NSO-ASI-2020-21"`),
#'   numeric portal `id` (for example `275`), or an unambiguous survey
#'   shorthand (for example `"NHTS"` or `"HCES 2023-24"`).
#' @param api_key API key string for `dataset_id`. If `NULL` in an interactive
#'   R session, the function prompts for the key.
#' @param persist If `TRUE`, save the key to the local key store on disk so
#'   later R sessions and the `mospi` CLI can read it. Default is `FALSE`
#'   (current session only).
#'
#' @return `TRUE` invisibly if the key is saved, or `NULL` on invalid input or
#'   write failure.
#' @export
#'
#' @examples
#' mospi_key_set("DDI-IND-NSO-ASI-2020-21", "example-key-12345")
#' mospi_key_get("DDI-IND-NSO-ASI-2020-21")
#' mospi_key_remove("DDI-IND-NSO-ASI-2020-21", persist = FALSE)
mospi_key_set <- function(dataset_id, api_key = NULL, persist = FALSE) {
  id_chr <- .normalize_dataset_id_arg(dataset_id)
  if (is.null(id_chr)) {
    return(invisible(NULL))
  }
  resolved_note <- ""
  if (.is_shorthand_key_id(id_chr)) {
    r <- .resolve_shorthand_or_message(id_chr)
    if (is.null(r)) {
      return(invisible(NULL))
    }
    if (identical(r$status, "unique")) {
      resolved_note <- paste0("Resolved '", id_chr, "' to '", r$idno, "'. ")
      id_chr <- r$idno
    }
  }
  if (is.null(api_key)) {
    if (!interactive()) {
      message("api_key is required in non-interactive sessions.")
      return(invisible(NULL))
    }
    api_key <- readline(paste0("Enter MoSPI API key for ", id_chr, ": "))
  }
  key <- .validate_api_key_value(api_key)
  if (is.null(key)) {
    return(invisible(NULL))
  }

  path <- .mospi_keys_path()
  store <- if (isTRUE(persist)) .read_key_store(path) else list()
  if (is.null(store)) {
    message("The key is not saved.")
    return(invisible(NULL))
  }
  .drop_session_keys(id_chr)
  .clear_verified_key(id_chr)

  masked <- .mask_api_key(key)
  if (isTRUE(persist)) {
    store <- store[tolower(names(store)) != tolower(id_chr)]
    store[[id_chr]] <- key
    if (!.write_key_store(store, path)) {
      return(invisible(NULL))
    }
    message(resolved_note, "Saved API key (", masked, ") for '", id_chr, "' to ", path)
  } else {
    assign(id_chr, key, envir = .mospi_session_keys)
    message(resolved_note, "Saved API key (", masked, ") for '", id_chr, "' in session.")
  }
  invisible(TRUE)
}

#' Remove a saved dataset-specific MoSPI API key
#'
#' Removes a key saved with [mospi_key_set()] from the current R session and,
#' when `persist = TRUE`, from the local `mospiR` key store on disk.
#' Environment variables (such as `MOSPI_KEY` or `MOSPI_KEY_<id>`) are not
#' modified.
#'
#' @param dataset_id Dataset `idno`, numeric portal `id`, or unique survey
#'   shorthand (for example `"NHTS"`).
#' @param persist If `TRUE`, also remove the key from the local key store on
#'   disk. Default is `FALSE` (current session only).
#'
#' @return `TRUE` invisibly if a saved key was removed, `FALSE` invisibly if no
#'   matching key was found, or `NULL` on invalid input.
#' @export
#'
#' @examples
#' mospi_key_set("DDI-IND-NSO-ASI-2020-21", "example-key-12345")
#' mospi_key_remove("DDI-IND-NSO-ASI-2020-21", persist = FALSE)
mospi_key_remove <- function(dataset_id, persist = FALSE) {
  id_chr <- .normalize_dataset_id_arg(dataset_id)
  if (is.null(id_chr)) {
    return(invisible(NULL))
  }
  persist <- isTRUE(persist)
  path <- .mospi_keys_path()
  store <- if (persist) .read_key_store(path) else suppressMessages(.read_key_store(path))
  if (is.null(store) && persist) {
    message("The key is not removed.")
    return(invisible(NULL))
  }
  session <- ls(.mospi_session_keys, all.names = TRUE)
  targets <- id_chr
  found <- tolower(id_chr) %in% tolower(c(session, if (persist) names(store)))
  if (!found && .is_shorthand_key_id(id_chr) && length(c(session, names(store))) > 0L) {
    r <- .resolve_shorthand_dataset(id_chr)
    if (identical(r$status, "ambiguous")) {
      message(.format_ambiguous_shorthand(id_chr, r$hits))
      return(invisible(FALSE))
    }
    if (identical(r$status, "unique")) {
      targets <- c(r$idno, r$id)
      id_chr <- r$idno
    }
  }

  removed <- .drop_session_keys(targets)
  hit <- tolower(names(store)) %in% tolower(targets)
  if (persist && any(hit)) {
    if (!.write_key_store(store[!hit], path)) {
      return(invisible(NULL))
    }
    removed <- TRUE
  }
  if (removed) {
    .clear_verified_key(id_chr)
    message("Removed saved API key for '", id_chr, "'.")
  } else {
    message("No saved API key found for '", id_chr, "'.")
  }
  if (!persist && tolower(id_chr) %in% tolower(names(store))) {
    message("The key store on disk still has a key for this dataset. To remove it, set persist = TRUE.")
  }
  invisible(removed)
}

#' List configured MoSPI API keys (masked)
#'
#' Lists all MoSPI API keys visible to `mospiR` across the current R session,
#' `options(mospiR.keys)`, environment variables (`MOSPI_KEY_<id>`, `MOSPI_KEY`,
#' `MOSPI_API_KEY`), and the local key store (`keys.json`). Key values are
#' masked, so the output is safe to share.
#'
#' @return A data frame with columns `dataset_id`, `source`, and `key_masked`,
#'   with attribute `store_path` giving the local key store path.
#' @export
#'
#' @examplesIf interactive()
#' mospi_key_list()
mospi_key_list <- function() {
  globals <- lapply(.global_keys(), function(g) {
    list(label = "(global)", key = g$key, source = paste0("env:", g$source))
  })
  df <- .key_table(c(.sorted_dataset_keys(), globals))
  attr(df, "store_path") <- .mospi_keys_path()
  df
}

.sorted_dataset_keys <- function() {
  entries <- .configured_keys()
  type <- .entry_field(entries, "type")
  name <- ifelse(type == "env", .entry_field(entries, "source"), .entry_field(entries, "label"))
  entries[order(match(type, unique(type)), name)]
}

.key_table <- function(entries) {
  data.frame(
    dataset_id = .entry_field(entries, "label"),
    source = .entry_field(entries, "source"),
    key_masked = vapply(entries, function(e) .mask_api_key(e$key), character(1)),
    stringsAsFactors = FALSE
  )
}

#' Get the MoSPI portal URL to generate an API key for a dataset
#'
#' Returns the **Get Microdata** page URL on the MoSPI Microdata Portal where
#' you can generate a dataset-specific API key. Numeric portal IDs resolve
#' offline; string `idno` codes resolve through the public catalog.
#'
#' @param dataset_id Numeric portal `id` (for example `206`), dataset `idno`
#'   (for example `"DDI-IND-CSO-PLFS-2020-21"`), or an unambiguous survey
#'   shorthand (for example `"NHTS"` or `"HCES 2023-24"`).
#' @param browse If `TRUE`, open the URL in your default web browser via
#'   [utils::browseURL()]. Default is `FALSE`.
#'
#' @return A single character string with the dataset access page URL, or
#'   `NULL` if `dataset_id` cannot be resolved.
#' @export
#'
#' @examples
#' mospi_key_url(206)
mospi_key_url <- function(dataset_id, browse = FALSE) {
  id_chr <- .normalize_dataset_id_arg(dataset_id)
  if (is.null(id_chr)) {
    return(NULL)
  }
  num_id <- .resolve_dataset_numeric_id(id_chr)
  if (is.null(num_id)) {
    return(NULL)
  }
  url <- .microdata_url(num_id)
  if (!is.null(url) && isTRUE(browse)) {
    utils::browseURL(url)
  }
  url
}
