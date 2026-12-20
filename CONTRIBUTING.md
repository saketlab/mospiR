# Contributing to mospiR

Thank you for your interest in contributing to `mospiR`.

## Reporting bugs or requesting features

- Open an issue at <https://github.com/saketlab/mospiR/issues>.
- Include your R version, OS, `mospiR::mospi_sitrep()` output (which masks your API key), and a minimal reproducible example.
- Never paste your `MOSPI_KEY` into issues or pull requests.

## Development workflow

1. Fork and clone the repository.
2. Run offline unit tests:
   ```r
   devtools::test()
   ```
3. Regenerate `man/` and `NAMESPACE` after editing roxygen comments:
   ```r
   devtools::document()
   ```
4. Run CRAN checks without `MOSPI_KEY` set:
   ```bash
   env -u MOSPI_KEY -u MOSPI_API_KEY Rscript -e 'devtools::check(args = "--as-cran")'
   ```

## Style and design guidelines

- Keep hard runtime dependencies in `Imports` minimal; place optional format or domain packages in `Suggests`.
- Exported functions that access remote portals must fail gracefully (emit an informative `message()` and return `NULL` or an empty vector/data frame).
- All tests in `tests/testthat/` must run offline without network access or an API key.
- Keep documentation and user messages clear and concise (Simplified Technical English).

By participating in this project, you agree to abide by the [Code of Conduct](CODE_OF_CONDUCT.md).
