library(tidyverse)

# ── SUT definitions ────────────────────────────────────────────────────────────
PHP_SUTS  <- c("addressbook", "claroline", "collabtive", "mantisbt",
               "mrbs", "schoolmate", "socialnetwork", "timeclock")
JAVA_SUTS <- c("parabank", "petclinic", "petstore", "triangle")

parse_filename <- function(fname) {
  base <- tools::file_path_sans_ext(basename(fname))
  rest <- sub("^report_", "", base, ignore.case = TRUE)
  
  all_suts <- c(PHP_SUTS, JAVA_SUTS)
  # case-insensitive matching
  matched <- all_suts[sapply(all_suts, function(s) startsWith(tolower(rest), tolower(s)))]
  if (length(matched) == 0) return(NULL)
  sut  <- matched[which.max(nchar(matched))]
  # strip the matched sut prefix case-insensitively to get the tool name
  tool <- sub(paste0("(?i)^", sut, "_"), "", rest, perl = TRUE)
  list(sut = sut, tool = tool)
}

# ── Read one CSV file ──────────────────────────────────────────────────────────
read_coverage_file <- function(fpath) {
  meta <- parse_filename(fpath)
  if (is.null(meta)) {
    message("Skipping (cannot parse filename): ", fpath)
    return(NULL)
  }
  sut  <- meta$sut
  tool <- meta$tool
  
  raw <- tryCatch(read.csv(fpath, stringsAsFactors = FALSE),
                  error = function(e) { message("Error reading: ", fpath); NULL })
  if (is.null(raw)) return(NULL)
  
  # Normalise column names: lower-case, spaces → underscores
  names(raw) <- tolower(gsub("\\s+", "_", trimws(names(raw))))
  
  if (sut %in% PHP_SUTS) {
    # Expected columns: file, total_lines, covered_lines
    needed <- c("file", "total_lines", "covered_lines")
    missing_cols <- setdiff(needed, names(raw))
    if (length(missing_cols) > 0) {
      message("PHP file missing columns (", paste(missing_cols, collapse = ", "),
              "): ", fpath)
      return(NULL)
    }
    df <- raw %>%
      select(file, total_lines, covered_lines) %>%
      mutate(
        sut          = sut,
        tool         = tool,
        language     = "PHP",
        entity       = file,
        total        = as.integer(total_lines),
        covered      = as.integer(covered_lines),
        missed       = total - covered,
        coverage_pct = ifelse(total > 0, round(covered / total * 100, 2), NA_real_)
      ) %>%
      select(sut, tool, language, entity, total, covered, missed, coverage_pct)
    
  } else if (sut %in% JAVA_SUTS) {
    # Expected columns: class, line_missed, line_covered
    needed <- c("class", "line_missed", "line_covered")
    missing_cols <- setdiff(needed, names(raw))
    if (length(missing_cols) > 0) {
      message("Java file missing columns (", paste(missing_cols, collapse = ", "),
              "): ", fpath)
      return(NULL)
    }
    df <- raw %>%
      select(class, line_missed, line_covered) %>%
      mutate(
        sut          = sut,
        tool         = tool,
        language     = "Java",
        entity       = class,
        missed       = as.integer(line_missed),
        covered      = as.integer(line_covered),
        total        = missed + covered,
        coverage_pct = ifelse(total > 0, round(covered / total * 100, 2), NA_real_)
      ) %>%
      select(sut, tool, language, entity, total, covered, missed, coverage_pct)
    
  } else {
    message("Unknown SUT: ", sut)
    return(NULL)
  }
  
  df
}

# ── Walk every sub-folder of the working directory ────────────────────────────
base_dir <- "."   # <-- change if your folders live elsewhere
folders  <- list.dirs(base_dir, recursive = FALSE, full.names = TRUE)

all_data <- map_dfr(folders, function(folder) {
  csv_files <- list.files(folder, pattern = "\\.csv$",
                          full.names = TRUE, recursive = FALSE)
  map_dfr(csv_files, read_coverage_file)
})

if (nrow(all_data) == 0) stop("No data loaded — check your directory and filenames.")

# ── Aggregate: one row per (sut, tool) ────────────────────────────────────────
summary_tbl <- all_data %>%
  group_by(sut, tool, language) %>%
  summarise(
    entities     = n(),
    total_lines  = sum(total,   na.rm = TRUE),
    covered_lines = sum(covered, na.rm = TRUE),
    missed_lines  = sum(missed,  na.rm = TRUE),
    coverage_pct  = round(covered_lines / total_lines * 100, 2),
    .groups = "drop"
  ) %>%
  arrange(language, sut, tool)

# ── Generate LaTeX table ───────────────────────────────────────────────────────
make_latex_table <- function(df) {
  lines <- c(
    "\\begin{table}[htbp]",
    "  \\centering",
    "  \\caption{Code Coverage by SUT and Tool}",
    "  \\label{tab:coverage}",
    "  \\small",
    "  \\begin{tabular}{llrrrrrr}",
    "    \\toprule",
    "    \\textbf{SUT} & \\textbf{Tool} & \\textbf{Lang} &",
    "    \\textbf{Files} & \\textbf{Total Lines} &",
    "    \\textbf{Covered} & \\textbf{Missed} & \\textbf{Cov (\\%)} \\\\",
    "    \\midrule"
  )
  
  prev_lang <- ""
  for (i in seq_len(nrow(df))) {
    r <- df[i, ]
    # Add a \midrule between language groups
    if (r$language != prev_lang && prev_lang != "") {
      lines <- c(lines, "    \\midrule")
    }
    prev_lang <- r$language
    
    row_str <- sprintf(
      "    %s & %s & %s & %d & %d & %d & %d & %.2f\\%% \\\\",
      r$sut, r$tool, r$language,
      r$entities, r$total_lines, r$covered_lines, r$missed_lines, r$coverage_pct
    )
    lines <- c(lines, row_str)
  }
  
  lines <- c(lines,
             "    \\bottomrule",
             "  \\end{tabular}",
             "\\end{table}"
  )
  paste(lines, collapse = "\n")
}

latex_output <- make_latex_table(summary_tbl)

# ── Write outputs ──────────────────────────────────────────────────────────────
write.csv(summary_tbl, "coverage_summary.csv", row.names = FALSE)
writeLines(latex_output, "coverage_table.tex")

cat("=== LaTeX Table ===\n\n")
cat(latex_output, "\n")
cat("\nSummary written to coverage_summary.csv\n")
cat("LaTeX written to   coverage_table.tex\n")



# ── Build the SUT × Tool coverage matrix ────────────────────────────────────

wide <- summary_tbl %>%
  select(sut, tool, coverage_pct) %>%
  pivot_wider(names_from = tool, values_from = coverage_pct) %>%
  drop_na()

tool_cols <- c("APOGEN", "CRAWLJAX", "CYTESTION", "TESTAR")
#tool_cols<- tool

# keep only SUTs that have all 4 tools present
mat <- as.matrix(wide[, tool_cols])
rownames(mat) <- wide$sut

# ── Friedman Test ────────────────────────────────────────────────────────

friedman_result <- friedman.test(mat)
print(friedman_result)

# ── Rank each SUT's row 1–4 across tools (ties = average rank) ─────────────

# ── Rank each SUT's row 1–4 across tools (1 = best/highest coverage, ties = average) ──

rank_mat <- t(apply(mat, 1, function(x) rank(-x)))  # negate so higher coverage → lower rank
colnames(rank_mat) <- tool_cols

rank_df <- as.data.frame(rank_mat) %>%
  rownames_to_column("sut")

# ── LaTeX table: SUT / rank per tool ────────────────────────────────────

make_rank_latex <- function(df, tool_cols) {
  header_cols <- paste(sprintf("\\textbf{%s}", tool_cols), collapse = " & ")
  col_spec    <- paste0("l", strrep("r", length(tool_cols)))
  
  lines <- c(
    "\\begin{table}[htbp]",
    "  \\centering",
    "  \\caption{Friedman Ranks by SUT and Tool}",
    "  \\label{tab:friedman_ranks}",
    sprintf("  \\begin{tabular}{%s}", col_spec),
    "    \\toprule",
    sprintf("    \\textbf{SUT} & %s \\\\", header_cols),
    "    \\midrule"
  )
  
  for (i in seq_len(nrow(df))) {
    rank_vals <- sprintf("%.1f", as.numeric(df[i, tool_cols]))
    lines <- c(lines, sprintf("    %s & %s \\\\",
                              df$sut[i], paste(rank_vals, collapse = " & ")))
  }
  
  # add mean rank row
  mean_ranks <- colMeans(df[, tool_cols])
  mean_row   <- paste(sprintf("%.2f", mean_ranks), collapse = " & ")
  lines <- c(lines,
             "    \\midrule",
             sprintf("    \\textbf{Mean Rank} & %s \\\\", mean_row))
  
  lines <- c(lines,
             "    \\bottomrule",
             "  \\end{tabular}",
             "\\end{table}"
  )
  paste(lines, collapse = "\n")
}

rank_latex <- make_rank_latex(rank_df, tool_cols)
writeLines(rank_latex, "friedman_ranks_table.tex")

cat(rank_latex, "\n")
cat("\nWritten to friedman_ranks_table.tex\n")



