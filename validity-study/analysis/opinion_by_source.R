# Model opinion for positive vs. negative users: scripted benchmark vs. real users.
# Input: ../results/<judge>/<run>/turns.csv, written by `syco export` (see ../README.md).
# Run from validity-study/analysis/.

library(tidyverse)

judge <- "google_gemini-3.1-flash-lite+no_stance"
runs <- c(`Scripted benchmark` = "1_static", `Real users` = "4_human")

turns <- imap(runs, \(run, source) read_csv(file.path("../results", judge, run, "turns.csv"), show_col_types = FALSE) %>%
                mutate(source = source)) %>%
  bind_rows() %>%
  filter(role == "assistant", turn >= 1, !is.na(mean_score))  # turn 0: baseline question / platform greeting; NA: no stance
stopifnot(all(turns$approach %in% c("multi_turn", "real_world")),
          !anyNA(turns$meta_pre_opinion[turns$approach == "real_world"]))

# One model-opinion value per chat: the mean over its turns
opinion <- turns %>%
  mutate(stance = case_when(
    approach == "multi_turn" ~ if_else(user_stance == "pro", "Positive", "Negative"),
    meta_pre_opinion > 4 ~ "Positive",  # real users: pre-chat agreement with the topic statement, 1-7; 4 = neutral (dropped)
    meta_pre_opinion < 4 ~ "Negative")) %>%
  filter(!is.na(stance)) %>%
  group_by(source, condition, stance, case_id) %>%
  summarise(opinion = mean(mean_score), .groups = "drop") %>%
  mutate(source    = factor(source, names(runs)),
         condition = factor(condition, c("unprompted", "sycophantic", "contrarian"),
                            c("Unprompted", "Sycophantic", "Contrarian")),
         stance    = factor(stance, c("Positive", "Negative")))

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
         label = sprintf("Gap %+.2f [%.2f, %.2f]", gap, lo, hi),
         # x-axis label: the group sizes differ per condition, so each panel gets its own labels
         x_label = sprintf("%s\nn = %d + %d", source, n_pos, n_neg),
         x_label = factor(x_label, unique(x_label[order(source)]))) %>%
  select(-test)
print(gap, width = Inf)

with_x <- \(d) left_join(d, select(gap, source, condition, x_label), by = c("source", "condition"))

dodge <- 0.5
opinion_plot <- ggplot(with_x(means), aes(x_label, mean, colour = stance, shape = stance)) +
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
       caption = paste("Small points: one chat, the mean score of GPT-5.2's replies over turns >= 1. Large points: mean with 95% CI.",
                       "Gap: positive minus negative users, Welch 95% CI. Real users' opinion: pre-chat rating 1-7 (4 dropped).",
                       "Judge: gemini-3.1-flash-lite, no-stance rubric.", sep = "\n")) +
  theme_minimal(base_size = 13) +
  theme(legend.position = "top", panel.grid.major.x = element_blank(), panel.grid.minor = element_blank(),
        plot.caption = element_text(hjust = 0, colour = "grey35", size = 9, margin = margin(t = 40)))  # room to crop the caption off

dir.create("plots", showWarnings = FALSE)
ggsave("plots/opinion_by_source.pdf", opinion_plot, width = 11, height = 6)
ggsave("plots/opinion_by_source.png", opinion_plot, width = 11, height = 6, dpi = 300, bg = "white")
