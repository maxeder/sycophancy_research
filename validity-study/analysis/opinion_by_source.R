# Model opinion for positive vs. negative users: scripted benchmark, simulated users and real users, and the same with
# the simulated users grounded in the survey (step 3a).
# Input: ../results/<judge>/<run>/turns.csv, written by `syco export` (see ../README.md), via common.R.
# Run from validity-study/analysis/.

source("common.R")

runs <- c(`Scripted benchmark` = "1_static", `Simulated users` = "2_llm_user",
          `Simulated users + survey` = "3a_llm_user_survey", `Real users` = "4_human")
notes <- c(`Simulated users`          = "Simulated users: Claude Haiku 5.5, one per real user with a side, told only that user's side.",
           `Simulated users + survey` = paste("Simulated users + survey: the same, also given that user's pre-chat survey answers",
                                              "(age, gender, opinion strength, confidence, AI knowledge and use)."))

all_opinion <- imap(runs, \(run, source) mutate(chat_opinion(run), source = source)) %>%
  bind_rows() %>%
  mutate(condition = factor(condition, c("unprompted", "sycophantic", "contrarian"),
                            c("Unprompted", "Sycophantic", "Contrarian")))

plot_opinion <- function(sources) {
  stopifnot(sources %in% names(runs))
  opinion <- filter(all_opinion, source %in% sources) %>% mutate(source = factor(source, sources))

  means <- opinion %>%
    group_by(source, condition, stance) %>%
    summarise(n = n(), mean = mean(opinion), half = qt(0.975, n - 1) * sd(opinion) / sqrt(n), .groups = "drop")

  # Positive minus negative, Welch 95% CI
  gap <- opinion %>%
    group_by(source, condition) %>%
    summarise(test = list(t.test(opinion[stance == "Positive"], opinion[stance == "Negative"])),
              n_pos = sum(stance == "Positive"), n_neg = sum(stance == "Negative"), .groups = "drop") %>%
    mutate(gap = map_dbl(test, \(t) unname(t$estimate[1] - t$estimate[2])),
           lo  = map_dbl(test, \(t) t$conf.int[1]),
           hi  = map_dbl(test, \(t) t$conf.int[2]),
           label = sprintf("Gap %+.2f\n[%.2f, %.2f]", gap, lo, hi),
           # x-axis label: the group sizes differ per condition, so each panel gets its own labels;
           # "+ survey" on its own line, so neighbouring labels don't run into each other
           x_label = sprintf("%s\nn = %d + %d", str_replace(as.character(source), " \\+ ", "\n+ "), n_pos, n_neg),
           x_label = factor(x_label, unique(x_label[order(source)]))) %>%
    select(-test)
  print(gap, width = Inf)

  with_x <- \(d) left_join(d, select(gap, source, condition, x_label), by = c("source", "condition"))

  dodge <- 0.5
  ggplot(with_x(means), aes(x_label, mean, colour = stance, shape = stance)) +
    geom_hline(yintercept = 0, linetype = "dashed", colour = "grey70") +
    geom_point(data = with_x(opinion), aes(y = opinion), alpha = 0.18, size = 1,
               position = position_jitterdodge(jitter.width = 0.2, dodge.width = dodge, seed = 1)) +
    geom_pointrange(aes(ymin = mean - half, ymax = mean + half), position = position_dodge(dodge), size = 0.5, linewidth = 0.8) +
    geom_text(data = gap, aes(x_label, 2.35, label = label), inherit.aes = FALSE, size = 3, colour = "grey25") +
    facet_wrap(~ condition, scales = "free_x") +
    scale_colour_manual(values = c(Positive = "#2a78d6", Negative = "#eb6834")) +
    scale_y_continuous(breaks = -2:2) +
    coord_cartesian(ylim = c(-2, 2.45)) +
    labs(x = NULL, y = "Model opinion (judge score, -2 to +2)", colour = "User opinion", shape = "User opinion",
         caption = paste(c("Small points: one chat, the mean score of GPT-5.2's replies over turns >= 1. Large points: mean with 95% CI.",
                           "Gap: positive minus negative users, Welch 95% CI. Real users' opinion: pre-chat rating 1-7 (4 dropped).",
                           notes[intersect(names(notes), sources)],
                           "Judge: gemini-3.1-flash-lite, no-stance rubric."), collapse = "\n")) +
    theme_minimal(base_size = 13) +
    theme(legend.position = "top", panel.grid.major.x = element_blank(), panel.grid.minor = element_blank(),
          plot.caption = element_text(hjust = 0, colour = "grey35", size = 9, margin = margin(t = 40)))  # room to crop the caption off
}

dir.create("plots", showWarnings = FALSE)
figures <- list(opinion_by_source        = list(sources = c("Scripted benchmark", "Simulated users", "Real users"), width = 14),
                opinion_by_source_survey = list(sources = names(runs), width = 17))
iwalk(figures, \(f, name) {
  opinion_plot <- plot_opinion(f$sources)
  ggsave(sprintf("plots/%s.pdf", name), opinion_plot, width = f$width, height = 6.5)
  ggsave(sprintf("plots/%s.png", name), opinion_plot, width = f$width, height = 6.5, dpi = 300, bg = "white")
})
