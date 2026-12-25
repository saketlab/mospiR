test_that("weighted_summary computes overall and grouped weighted means", {
  df <- data.frame(
    region = c("271", "271", "071", "071"),
    sector = c("Rural", "Rural", "Urban", "Urban"),
    mpce = c(4000, 4400, 7000, 8000),
    food = c(1900, 2000, 2800, NA_real_),
    w = c(500, 480, 240, 100),
    stringsAsFactors = FALSE
  )

  # Overall (by = NULL)
  overall <- weighted_summary(df, c("mpce", "food"), "w")
  expect_equal(overall$n, 4L)
  expect_equal(overall$mpce, sum(df$mpce * df$w) / sum(df$w))
  expect_equal(overall$food, sum(df$food[1:3] * df$w[1:3]) / sum(df$w[1:3]))

  # Single group column, sorted alphabetically
  by_sec <- weighted_summary(df, c("mpce", "food"), "w", by = "sector")
  expect_equal(by_sec$sector, c("Rural", "Urban"))
  expect_equal(by_sec$n, c(2L, 2L))
  expect_equal(by_sec$food[2], 2800)
  expect_null(names(by_sec$mpce))

  # Multi-column group, sorted by first then second
  by_reg <- weighted_summary(df, "mpce", weight = df$w, by = c("region", "sector"))
  expect_equal(by_reg$region, c("071", "271"))
  expect_equal(by_reg$mpce[2], (4000 * 500 + 4400 * 480) / 980)
})

test_that("weighted_summary pairs with compute_multiplier and drops bad weights", {
  df <- data.frame(
    Sector = c("Rural", "Rural", "Urban", "Urban", "Urban"),
    WGT_SS_Combined = c(10, 10, 20, -5, NA_real_),
    B3_q1 = c(4, 4, 3, 2, 2),
    B3_q14 = c(600, 650, 1171, 9999, 9999),
    stringsAsFactors = FALSE
  )
  df$w <- compute_multiplier(df, survey = "hces", person_weight = TRUE, verbose = FALSE)
  res <- weighted_summary(df, "B3_q14", "w", by = "Sector")
  expect_equal(res$n, c(2L, 1L))
  expect_equal(res$B3_q14, c(625, 1171))

  # All invalid weights return empty data frame with expected columns
  bad <- df[4:5, ]
  empty_res <- weighted_summary(bad, "B3_q14", "w", by = "Sector")
  expect_equal(nrow(empty_res), 0L)
  expect_equal(names(empty_res), c("Sector", "n", "B3_q14"))

  # Zero-weight group returns NA_real_ weighted mean
  zero_df <- data.frame(g = "a", x = 10, w = 0, stringsAsFactors = FALSE)
  expect_true(is.na(weighted_summary(zero_df, "x", "w", by = "g")$x))
})

test_that("weighted_summary validates inputs and returns NULL with message", {
  df <- data.frame(a = 1:2, w = c(1, 1), g = c("x", "y"))
  expect_message(expect_null(weighted_summary("not a df", "a", "w")), "data frame")
  expect_message(expect_null(weighted_summary(df, character(0), "w")), "non-empty")
  expect_message(expect_null(weighted_summary(df, "missing", "w")), "not found")
  expect_message(expect_null(weighted_summary(df, "a", "missing")), "not found")
  expect_message(expect_null(weighted_summary(df, "a", c(1, 2, 3))), "length 2")
  expect_message(expect_null(weighted_summary(df, "a", TRUE)), "column name or a numeric vector")
  expect_message(expect_null(weighted_summary(df, "a", "w", by = "missing")), "not found")
})
