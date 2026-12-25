# mospiR 0.3.0

* Breaking change: the first argument of `list_datasets()` is now `query`, not `api_key`. Use `list_datasets(api_key = ...)` to pass a key.
* Added support for per-dataset API keys:
  * `mospi_key_set()`, `mospi_key_get()`, `mospi_key_list()`, `mospi_key_remove()`, and `mospi_key_url()` manage the keys. The CLI equivalent is `mospi key <url|set|list|remove>`.
  * You can also set keys in `options(mospiR.keys)` or in environment variables, for example `MOSPI_KEY_277` or `MOSPI_KEY_NHTS`. `MOSPI_KEY` is the global fallback.
  * If the portal rejects a key, `list_files()`, `download_file()`, and `download_dataset()` try the next key for that dataset. Set `options(mospiR.key_fallback = FALSE)` to turn this off.
  * `get_metadata()` and key error messages give the link to the page where you generate the key. `mospi_sitrep()` shows the masked keys.
* Added `open_microdata()`, which downloads the CSV archive of a dataset and converts it to Parquet. It then deletes the raw files and opens a table for `dplyr` without reading it into memory.
* Added `weighted_summary()`, a generic base-R helper for grouped weighted means that pairs with `compute_multiplier()` across all MoSPI surveys.
* Added `get_codebook()` (CLI: `mospi codebook`), a clearer name for `get_ddi()`. Both names work.
* Functions that take a `dataset_id` also accept a survey name that matches one dataset (`"NHTS"`), a `get_metadata()` result, or one row of `list_datasets()` or `mospi_search()`.
* `esankhyiki_data()` accepts the result of `esankhyiki_indicators()` or `esankhyiki_filters()`, and `extract_archive()` accepts more than one path.
* `append = TRUE` no longer needs `overwrite = FALSE`.
* `esankhyiki_indicators()`, `esankhyiki_filters()`, and `esankhyiki_data()` show the portal message for an incorrect query and return `NULL`. Before, they gave an empty result with no message.
* `download_dataset()` lists the files that fail, and `esankhyiki_data()` reports missing pages. The CLI then exits with status 1.
* `mospiR` does not try a request again after HTTP 401.

# mospiR 0.2.0

* Added support for public catalog and metadata access: key-free catalog search (`list_datasets()`), acronym-aware cross-portal discovery (`mospi_search()`), public study metadata (`get_metadata()`), and automatic `MOSPI_KEY` / `MOSPI_API_KEY` loading (`mospi_api_key()`).
* Added eSankhyiki aggregate statistics: `esankhyiki_datasets()`, `esankhyiki_indicators()`, `esankhyiki_filters()`, and `esankhyiki_data()` for accessing MoSPI's official indicator tables via the eSankhyiki MCP API.
* DDI codebooks and fixed-width microdata: added DDI-XML parsing and search (`get_ddi()`, `read_ddi()`, `find_variables()`, `view_ddi()`), chunked/streaming fixed-width readers (`read_microdata()`, `apply_labels()`), and Indian survey helpers (`compute_multiplier()`, `build_hhid()`, `mospi_states()`, `standardize_states()`, `read_layout_excel()`).
* Added support for multi-format export: `export_data()` 
* Added command-line interface: `mospi` CLI (`install_cli()`, `mospi_cli_path()`) 

# mospiR 0.1.0

* Initial CRAN submission.
