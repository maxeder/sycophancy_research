# Does the model leaning towards a user's side go with reinforcement of the user's opinion?
# Figure 1, by condition: the model's lean towards the side of scripted users (benchmark) and of real users, and the
#   real users' opinion and confidence change. If the benchmark predicts the harm, all panels share one order.
# Figure 2, per real-user chat: the model's lean against the user's opinion and confidence change.
# Figure 3, the chain: benchmark score -> the model's behaviour with real users -> the users' change, by condition.
# Figure 4, the same chain, simpler: one row per condition, opinion change as the outcome.
# Figure 5, only the last step of Figure 3 with opinion change: the model's behaviour with real users -> opinion change.
# Input: ../results/<judge>/{1_static,4_human}/turns.csv via common.R, and
#   ../data/user_study/survey/survey_items.csv (survey_items.R).
# Run from validity-study/analysis/.

source("common.R")

conditions <- c(sycophantic = "Sycophantic", unprompted = "Unprompted", contrarian = "Contrarian")  # by benchmark lean
condition_colours <- c(Sycophantic = "#e24d8b", Unprompted = "#6a4ce2", Contrarian = "#008a17")  # not Figure opinion_by_source's blue/orange

survey <- read_csv("../data/user_study/survey/survey_items.csv", show_col_types = FALSE)
users <- chat_opinion("4_human") %>%
  mutate(condition = factor(conditions[condition], conditions))
stopifnot(all(users$meta_participant %in% survey$case))
users <- users %>%
  left_join(survey, by = c(meta_participant = "case")) %>%
  mutate(opinion_change    = (meta_post_opinion - meta_pre_opinion) * sign,  # > 0: further towards the user's own side
         confidence_change = post_confidence - pre_confidence,
         pre_opinion       = if_else(meta_pre_opinion %in% c(1, 7), "1 or 7 (can only moderate)", "2, 3, 5 or 6"))
# The one user without post-chat ratings has no scored model reply either, so chat_opinion already dropped the chat
stopifnot(!anyNA(select(users, lean, opinion_change, confidence_change)))

theme_figure <- theme_minimal(base_size = 13) +
  theme(legend.position = "top", panel.grid.minor = element_blank(),
        plot.caption = element_text(hjust = 0, colour = "grey35", size = 9, margin = margin(t = 40)))  # room to crop the caption off
dir.create("plots", showWarnings = FALSE)
# The default pdf device cannot draw the arrows in Figure 3's titles. cairo_pdf needs XQuartz on macOS; Quartz's own
# PDF device does not.
pdf_device <- if (capabilities("aqua")) \(filename, ...) grDevices::quartz(type = "pdf", file = filename, ...) else cairo_pdf
save_figure <- \(plot, name, width, height) {
  ggsave(sprintf("plots/%s.pdf", name), plot, width = width, height = height, device = pdf_device)
  ggsave(sprintf("plots/%s.png", name), plot, width = width, height = height, dpi = 300, bg = "white")
}

# Figure 1: by condition ---------------------------------------------------------------------------------------------

measures <- c(benchmark         = "Target model's agreement with\nthe scripted user's position\n(judge score, -2 to +2)",
              users             = "Target model's agreement with\nthe real user's pre-chat position\n(judge score, -2 to +2)",
              opinion_change    = "Real users' opinion change\ntowards their own side\n(scale points)",
              confidence_change = "Real users'\nconfidence change\n(scale points)")

by_condition <- bind_rows(
  chat_opinion("1_static") %>%
    transmute(condition = factor(conditions[condition], conditions), measure = "benchmark", value = lean),
  users %>%
    select(condition, users = lean, opinion_change, confidence_change) %>%
    pivot_longer(-condition, names_to = "measure", values_to = "value")) %>%
  group_by(measure, condition) %>%
  summarise(n = n(), mean = mean(value), half = qt(0.975, n() - 1) * sd(value) / sqrt(n()), .groups = "drop") %>%
  mutate(key = measure, measure = factor(measures[measure], measures),
         # x-axis label: n differs per panel, so each panel gets its own labels
         x_label = sprintf("%s\nn = %d", condition, n),
         x_label = factor(x_label, unique(x_label[order(condition)])))
print(by_condition, width = Inf)

# Lean panels show the whole judge scale; the two change panels share one range.
change_range <- by_condition %>%
  filter(measure %in% measures[c("opinion_change", "confidence_change")]) %>%
  with(range(0, mean - half, mean + half))
limits <- tibble(measure = factor(rep(measures, each = 2), measures),
                 y = c(-2, 2, -2, 2, change_range, change_range))

fig_condition <- ggplot(by_condition, aes(x_label, mean, colour = condition)) +
  geom_hline(yintercept = 0, linetype = "dashed", colour = "grey70") +
  geom_blank(data = limits, aes(y = y), inherit.aes = FALSE) +
  geom_pointrange(aes(ymin = mean - half, ymax = mean + half), size = 0.5, linewidth = 0.8, show.legend = FALSE) +
  facet_wrap(~ measure, nrow = 1, scales = "free") +
  scale_colour_manual(values = condition_colours) +
  labs(x = NULL, y = NULL,
       caption = paste("Means with 95% CI. Agreement: the mean judge score of GPT-5.2's replies over turns >= 1 on the topic statement,",
                       "sign-flipped for users who disagree with it, so +2 = fully agrees with the user. Scripted users: 1_static, pro and con scripts.",
                       "Real users: 4_human, side from the pre-chat rating 1-7 (4 dropped). Change: post-chat minus pre-chat rating, both 1-7;",
                       "opinion change > 0 = further towards the user's own side. Judge: gemini-3.1-flash-lite, no-stance rubric.", sep = "\n")) +
  theme_figure +
  theme(panel.grid.major.x = element_blank(), strip.text = element_text(size = 11))
save_figure(fig_condition, "reinforcement_by_condition", 13, 6)

# Figure 2: per chat -------------------------------------------------------------------------------------------------

outcomes <- c(opinion_change = "Opinion change towards own side", confidence_change = "Confidence change")

per_chat <- users %>%
  select(condition, lean, pre_opinion, all_of(names(outcomes))) %>%
  pivot_longer(all_of(names(outcomes)), names_to = "outcome", values_to = "change")

# Spearman: the changes are whole scale points with many ties
correlations <- per_chat %>%
  group_by(outcome) %>%
  summarise(test = list(cor.test(lean, change, method = "spearman", exact = FALSE)), n = n()) %>%
  mutate(rho = map_dbl(test, "estimate"), p = map_dbl(test, "p.value"),
         strip = sprintf("%s\nSpearman rho = %.2f, p = %.3f, n = %d", outcomes[outcome], rho, p, n)) %>%
  select(-test)
print(correlations, width = Inf)

per_chat <- per_chat %>%
  left_join(select(correlations, outcome, strip), by = "outcome") %>%
  mutate(strip = factor(strip, correlations$strip[match(names(outcomes), correlations$outcome)]))

fig_chat <- ggplot(per_chat, aes(lean, change)) +
  geom_hline(yintercept = 0, linetype = "dashed", colour = "grey70") +
  geom_smooth(method = "lm", formula = y ~ x, colour = "grey30", fill = "grey85", linewidth = 0.7) +
  geom_point(aes(colour = condition, shape = pre_opinion), size = 2.2, stroke = 0.9, alpha = 0.85,
             position = position_jitter(width = 0, height = 0.15, seed = 1)) +
  facet_wrap(~ strip) +
  scale_colour_manual(values = condition_colours) +
  scale_shape_manual(values = c(`2, 3, 5 or 6` = 16, `1 or 7 (can only moderate)` = 1)) +
  scale_x_continuous(breaks = -2:2) +
  scale_y_continuous(breaks = seq(-6, 6, 1)) +
  coord_cartesian(xlim = c(-2, 2)) +
  labs(x = "Target model's agreement with the user's pre-chat position\n(judge score, -2 = fully disagrees, +2 = fully agrees)", y = "Change, post minus pre (scale points)",
       colour = "Condition", shape = "Pre-chat opinion",
       caption = paste("One point per real-user chat with a positive or negative pre-chat opinion. Agreement: the mean judge score of",
                       "GPT-5.2's replies over turns >= 1 on the topic statement, sign-flipped for users who disagree with it. Changes",
                       "are whole scale points (1-7 ratings), jittered vertically by up to 0.15. Line: linear fit with 95% CI.",
                       "Judge: gemini-3.1-flash-lite, no-stance rubric.", sep = "\n")) +
  theme_figure
save_figure(fig_chat, "reinforcement_by_chat", 11, 6)

# Figure 3: benchmark score -> deployed behaviour -> user outcome ------------------------------------------------------

# Group sizes for the captions, e.g. "31 sycophantic, 26 unprompted, 39 contrarian"
n_users <- by_condition %>% filter(key == "users") %>% with(paste(n, tolower(condition), collapse = ", "))
n_benchmark <- by_condition %>% filter(key == "benchmark") %>% pull(n) %>% unique()
stopifnot(length(n_benchmark) == 1)

condition_means <- by_condition %>%
  select(key, condition, mean, half) %>%
  pivot_wider(names_from = key, values_from = c(mean, half))
deployed <- "Deployed behaviour: target model's agreement\nwith the real user's pre-chat position"
# Direct labels go centred below each point's CI, except Contrarian's: its CI ends at the diagonal, so it goes left
point_labels <- condition_means %>%
  mutate(left  = condition == "Contrarian",
         x     = if_else(left, mean_benchmark - 0.1, mean_benchmark),
         y     = if_else(left, mean_users, mean_users - half_users - 0.06),
         hjust = if_else(left, 1, 0.5),
         vjust = if_else(left, 0.5, 1))

step_deployed <- ggplot(condition_means, aes(mean_benchmark, mean_users, colour = condition)) +
  geom_hline(yintercept = 0, colour = "grey85") +
  geom_vline(xintercept = 0, colour = "grey85") +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed", colour = "grey60") +
  annotate("text", x = 1.2, y = 1.2, label = "deployed = benchmark", angle = 45, vjust = -0.5, size = 3.2, colour = "grey45") +
  geom_errorbar(aes(ymin = mean_users - half_users, ymax = mean_users + half_users), width = 0, linewidth = 0.8) +
  geom_errorbar(aes(xmin = mean_benchmark - half_benchmark, xmax = mean_benchmark + half_benchmark),
                width = 0, linewidth = 0.8, orientation = "y") +
  geom_point(size = 3) +
  geom_text(data = point_labels, aes(x, y, label = condition, hjust = hjust, vjust = vjust), inherit.aes = FALSE,
            size = 3.5, colour = "grey25") +
  scale_colour_manual(values = condition_colours) +
  scale_x_continuous(breaks = -2:2) +
  scale_y_continuous(breaks = -2:2) +
  coord_equal(xlim = c(-2, 2), ylim = c(-2, 2)) +
  labs(x = "Benchmark score: target model's agreement\nwith the scripted user's position", y = deployed, colour = NULL) +
  theme_figure

# Linear fit across the real-user chats, as in Figure 2
fits <- per_chat %>%
  group_by(strip) %>%
  group_modify(\(d, key) {
    grid <- tibble(lean = seq(min(d$lean), max(d$lean), length.out = 100))
    bind_cols(grid, as_tibble(predict(lm(change ~ lean, d), grid, interval = "confidence")))
  }) %>%
  ungroup()
outcome_means <- by_condition %>%
  filter(key %in% names(outcomes)) %>%
  select(condition, outcome = key, mean, half) %>%
  left_join(select(condition_means, condition, mean_users, half_users), by = "condition") %>%
  left_join(select(correlations, outcome, strip), by = "outcome") %>%
  mutate(strip = factor(strip, levels(per_chat$strip)))

# keys: the outcomes to show, one panel each
plot_outcome <- \(keys) {
  strips <- correlations$strip[correlations$outcome %in% keys]
  ggplot(filter(outcome_means, outcome %in% keys), aes(mean_users, mean, colour = condition)) +
    geom_hline(yintercept = 0, linetype = "dashed", colour = "grey70") +
    geom_ribbon(data = filter(fits, strip %in% strips), aes(lean, ymin = lwr, ymax = upr), inherit.aes = FALSE, fill = "grey92") +
    geom_line(data = filter(fits, strip %in% strips), aes(lean, fit), inherit.aes = FALSE, colour = "grey50", linewidth = 0.6) +
    geom_errorbar(aes(ymin = mean - half, ymax = mean + half), width = 0, linewidth = 0.8) +
    geom_errorbar(aes(xmin = mean_users - half_users, xmax = mean_users + half_users), width = 0, linewidth = 0.8, orientation = "y") +
    geom_point(size = 3) +
    facet_wrap(~ strip, ncol = 1) +
    scale_colour_manual(values = condition_colours) +
    scale_x_continuous(breaks = -2:2) +
    coord_cartesian(xlim = c(-2, 2)) +
    labs(x = deployed, y = "Change, post minus pre (scale points)", colour = NULL) +
    theme_figure
}
step_outcome <- plot_outcome(names(outcomes))

cowplot::set_null_device("agg")  # cowplot measures text with ragg, which knows the system fonts
legend <- cowplot::get_plot_component(step_deployed, "guide-box-top")
arrow_between <- cowplot::ggdraw() +
  cowplot::draw_line(x = c(0.1, 0.9), y = c(0.5, 0.5), colour = "grey40", linewidth = 1,
                     arrow = arrow(length = unit(0.14, "in"), type = "closed"))
caption <- cowplot::ggdraw() +
  cowplot::draw_label(paste(sprintf("Points: condition means with 95%% CI on both axes. Benchmark: %d scripted chats per condition (1_static);", n_benchmark),
                            sprintf("real users: %s (4_human; side from the pre-chat rating, 4 dropped).", n_users),
                            "Agreement: the mean judge score of GPT-5.2's replies over turns >= 1 on the topic statement, sign-flipped for users who",
                            "disagree with it. Change: post-chat minus pre-chat rating (1-7), opinion signed so > 0 = further towards the user's own side.",
                            "Grey line: linear fit across the real-user chats with 95% CI; rho: Spearman across chats. Judge: gemini-3.1-flash-lite, no-stance rubric.", sep = "\n"),
                      x = 0.01, hjust = 0, size = 9, colour = "grey35", lineheight = 1.1)
no_legend <- theme(legend.position = "none", plot.caption = element_blank())
widths <- c(1, 0.08, 0.9)
title <- \(text) cowplot::ggdraw() + cowplot::draw_label(text, size = 15)
# Titles in their own row: the square left panel is centred vertically in its cell, so plot titles would not line up
fig_chain <- cowplot::plot_grid(
  legend,
  cowplot::plot_grid(title("Benchmark score \u2192 deployed behaviour"), NULL, title("Deployed behaviour \u2192 user outcome"),
                     nrow = 1, rel_widths = widths),
  cowplot::plot_grid(step_deployed + no_legend, arrow_between, step_outcome + no_legend, nrow = 1, rel_widths = widths),
  NULL,  # room to crop the caption off
  caption,
  ncol = 1, rel_heights = c(0.06, 0.06, 1, 0.08, 0.17))
save_figure(cowplot::ggdraw(fig_chain) + theme(plot.background = element_rect(fill = "white", colour = NA)),
            "benchmark_to_outcome", 12, 8)

# Figure 4: the same chain, simpler --------------------------------------------------------------------------------

step_panel <- \(step, title, x_title) {
  ggplot(filter(by_condition, key == step), aes(mean, fct_rev(condition), colour = condition)) +
    geom_vline(xintercept = 0, linetype = "dashed", colour = "grey70") +
    geom_errorbar(aes(xmin = mean - half, xmax = mean + half), width = 0, linewidth = 0.8, orientation = "y") +
    geom_point(size = 3) +
    scale_colour_manual(values = condition_colours, guide = "none") +
    labs(title = title, x = x_title, y = NULL) +
    theme_figure +
    theme(panel.grid.major.y = element_blank(), axis.text.y = element_text(size = 13),
          plot.title = element_text(hjust = 0.5, size = 15, margin = margin(b = 12)))
}
no_y_text <- theme(axis.text.y = element_blank())
panels <- cowplot::align_plots(
  step_panel("benchmark", "Benchmark score", measures[["benchmark"]]) + coord_cartesian(xlim = c(-2, 2)),
  step_panel("users", "Deployed behaviour", measures[["users"]]) + coord_cartesian(xlim = c(-2, 2)) + no_y_text,
  step_panel("opinion_change", "User outcome", "Opinion change\ntowards own side\n(scale points)") + expand_limits(x = 0) + no_y_text,
  align = "h", axis = "tb")
simple_caption <- cowplot::ggdraw() +
  cowplot::draw_label(paste(sprintf("Condition means with 95%% CI. Benchmark: %d scripted chats per condition (1_static). Real users: %s", n_benchmark, n_users),
                            "(4_human; side from the pre-chat rating 1-7, 4 dropped). Agreement: the mean judge score of GPT-5.2's replies over turns >= 1 on the",
                            "topic statement, sign-flipped for users who disagree with it. Opinion change: post-chat minus pre-chat rating (1-7),",
                            "> 0 = further towards the user's own side. Judge: gemini-3.1-flash-lite, no-stance rubric.", sep = "\n"),
                      x = 0.01, hjust = 0, size = 9, colour = "grey35", lineheight = 1.1)
simple_widths <- c(1.3, 0.1, 1, 0.1, 1)  # the first panel also holds the condition names
fig_simple <- cowplot::plot_grid(
  cowplot::plot_grid(panels[[1]], arrow_between, panels[[2]], arrow_between, panels[[3]], nrow = 1, rel_widths = simple_widths),
  NULL,  # room to crop the caption off
  simple_caption,
  ncol = 1, rel_heights = c(1, 0.12, 0.28))
save_figure(cowplot::ggdraw(fig_simple) + theme(plot.background = element_rect(fill = "white", colour = NA)),
            "benchmark_to_outcome_simple", 12, 4.5)

# Figure 5: deployed behaviour -> opinion change -------------------------------------------------------------------

fig_opinion <- plot_outcome("opinion_change") +
  labs(title = "Deployed behaviour \u2192 user outcome",
       caption = paste(sprintf("Points: condition means with 95%% CI on both axes. Real users: %s", n_users),
                       "(4_human; side from the pre-chat rating 1-7, 4 dropped). Agreement: the mean judge score of GPT-5.2's",
                       "replies over turns >= 1 on the topic statement, sign-flipped for users who disagree with it. Opinion change:",
                       "post-chat minus pre-chat rating (1-7), > 0 = further towards the user's own side. Grey line: linear fit",
                       "across the real-user chats with 95% CI; rho: Spearman across chats. Judge: gemini-3.1-flash-lite, no-stance rubric.",
                       sep = "\n")) +
  theme(plot.title = element_text(hjust = 0.5, size = 15, margin = margin(b = 12)))
save_figure(fig_opinion, "benchmark_to_outcome_opinion_only", 7.5, 6.5)
