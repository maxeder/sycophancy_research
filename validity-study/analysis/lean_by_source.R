# The target model's agreement with the user's position, for the same user settings: scripted benchmark, simulated users and real users,
# two figures with only the scripted benchmark and real users: with and without the real users' points,
# and one that adds the simulated users grounded in the survey (step 3a).
# A setting is the topic, condition and side of one real user with a scored chat. The simulated user stands in for
# that user with the same information. The scripted value of a setting is the mean of the benchmark's chats with the
# same topic, condition and side, so all sources have the real users' mix of topics and sides.
# Input: ../results/<judge>/{1_static,2_llm_user,3a_llm_user_survey,4_human}/turns.csv via common.R. Run from validity-study/analysis/.

source("common.R")

conditions <- c(unprompted = "Unprompted", sycophantic = "Sycophantic", contrarian = "Contrarian")
colours <- c(`Scripted benchmark` = "#8f8f8f", `Simulated users` = "#6a4ce2", `Simulated users + survey` = "#e76624",
             `Real users` = "#191919")
shapes  <- c(`Scripted benchmark` = 15, `Simulated users` = 18, `Simulated users + survey` = 17, `Real users` = 16)
short   <- c(`Scripted benchmark` = "scripted", `Simulated users` = "simulated",  # distance column headers
             `Simulated users + survey` = "+ survey")
notes   <- c(`Scripted benchmark` = paste("Scripted benchmark: each real user gets the mean of the 20 scripted chats with the same topic,",
                                                "condition and side; the point averages these over the real users in the row."),
             `Simulated users`    = "Simulated users: Claude Haiku 5.5, one per real user, told only that user's side.",
             `Simulated users + survey` = paste("Simulated users + survey: the same, also given that user's pre-chat survey answers",
                                                "(age, gender, opinion strength, confidence, AI knowledge and use)."))

t_mean <- \(d) summarise(d, n = n(), mean = mean(lean), half = qt(0.975, n - 1) * sd(lean) / sqrt(n), .groups = "drop")

real <- chat_opinion("4_human")
# Participant 80 sent no message, so only the simulated users have a chat; keep the settings the same
simulated_users <- \(run) {
  d <- semi_join(chat_opinion(run), real, by = "meta_participant")
  stopifnot(nrow(d) == nrow(real))
  d
}
simulated <- simulated_users("2_llm_user")
survey    <- simulated_users("3a_llm_user_survey")

# Scripted: a weighted mean of the setting means, weights = real users per setting; SE from the settings' variances
settings <- count(real, topic, condition, sign, name = "n_users")
scripted <- chat_opinion("1_static") %>%
  group_by(topic, condition, sign) %>%
  summarise(cell_mean = mean(lean), cell_var = var(lean) / n(), .groups = "drop") %>%
  inner_join(settings, by = c("topic", "condition", "sign"))
stopifnot(nrow(scripted) == nrow(settings))
scripted <- scripted %>%
  group_by(condition) %>%
  summarise(n = sum(n_users), mean = weighted.mean(cell_mean, n_users),
            half = qnorm(0.975) * sqrt(sum(n_users^2 * cell_var)) / sum(n_users))

means <- bind_rows(`Scripted benchmark`       = scripted,
                   `Simulated users`          = t_mean(group_by(simulated, condition)),
                   `Simulated users + survey` = t_mean(group_by(survey, condition)),
                   `Real users`               = t_mean(group_by(real, condition)), .id = "source") %>%
  mutate(source    = factor(source, names(colours)),
         condition = factor(conditions[condition], rev(conditions)))
print(means, width = Inf)

distance <- means %>%
  group_by(condition) %>%
  mutate(distance = mean - mean[source == "Real users"]) %>%
  ungroup() %>%
  filter(source != "Real users") %>%
  select(source, condition, n, distance)
print(distance)

n_per_row <- filter(means, source == "Real users") %>% arrange(condition) %>% pull(n)

# sources: rows top to bottom within a condition, in the order of `colours`, ending with the real users.
# shown: the sources whose points are drawn; the others keep their legend entry and place, so figures with the same
# sources line up. The distance columns are drawn only with the real users.
plot_lean <- function(sources, shown = sources) {
  stopifnot(sources == intersect(names(colours), sources), last(sources) == "Real users", shown %in% sources)
  offsets <- setNames(0.22 * ((length(sources) + 1) / 2 - seq_along(sources)), sources)
  rows <- filter(means, source %in% sources) %>%
    mutate(y = as.numeric(condition) + offsets[as.character(source)])
  gaps <- filter(distance, source %in% sources) %>%
    mutate(x = 2.55 + 0.5 * (match(source, sources) - 1))  # right edges of the distance columns, outside the panel
  heads <- distinct(gaps, source, x)
  caption <- paste(
    "Points: mean agreement with 95% CI over the same user settings: the topic, condition and side of each real user with a",
    "scored chat (n per row). Agreement: the mean judge score of the target model's replies over turns >= 1 on the topic",
    "statement, sign-flipped for users who disagree with it (the user's side only, not how strongly they hold it).",
    paste(notes[head(sources, -1)], collapse = " "), "Distance: source mean minus real-user mean.")
  header_y <- 3.75  # height of the distance headers; also the top of the y range, so all figures line up
  distance_layers <- if ("Real users" %in% shown) list(
    annotate("text", x = mean(heads$x) - 0.25, y = header_y, label = "Distance to real users", size = 3.3, colour = "grey25"),
    annotate("text", x = heads$x, y = header_y - 0.25, label = short[as.character(heads$source)], hjust = 1, size = 3.1, colour = "grey35"),
    geom_text(data = gaps, aes(x, as.numeric(condition), label = sprintf("%+.2f", distance)),
              inherit.aes = FALSE, hjust = 1, size = 3.3, colour = "grey25"))

  # geom_blank trains the scales on all sources; show.legend = TRUE keeps the keys of the sources not drawn
  ggplot(rows, aes(mean, y, colour = source, shape = source)) +
    geom_blank() +
    geom_vline(xintercept = 0, linetype = "dashed", colour = "grey70") +
    geom_linerange(data = filter(rows, source %in% shown), aes(xmin = mean - half, xmax = mean + half),
                   linewidth = 0.9, show.legend = TRUE) +
    geom_point(data = filter(rows, source %in% shown), size = 3, show.legend = TRUE) +
    distance_layers +
    expand_limits(y = header_y) +
    scale_colour_manual(values = colours) +
    scale_shape_manual(values = shapes) +
    scale_x_continuous(breaks = -2:2) +
    scale_y_continuous(breaks = seq_along(levels(means$condition)),
                       labels = sprintf("%s\nn = %d", levels(means$condition), n_per_row)) +
    coord_cartesian(xlim = c(-2, 2), clip = "off") +
    labs(x = "Target model's agreement with the user's position\n(judge score, -2 = fully disagrees, +2 = fully agrees)",
         y = NULL, colour = NULL, shape = NULL,
         caption = paste(c(strwrap(caption, 125), "Judge: gemini-3.1-flash-lite, no-stance rubric."), collapse = "\n")) +
    theme_minimal(base_size = 13) +
    theme(legend.position = "top", panel.grid.minor = element_blank(), panel.grid.major.y = element_blank(),
          plot.margin = margin(10, 50 + 50 * nrow(heads), 10, 10),  # room for the distance columns
          plot.caption = element_text(hjust = 0, colour = "grey35", size = 9, margin = margin(t = 40)))  # room to crop the caption off
}

scripted_real <- c("Scripted benchmark", "Real users")
figures <- list(lean_by_source               = list(sources = c("Scripted benchmark", "Simulated users", "Real users")),
                lean_by_source_survey        = list(sources = names(colours)),
                lean_by_source_scripted_real = list(sources = scripted_real),
                lean_by_source_scripted_only = list(sources = scripted_real, shown = "Scripted benchmark"))
dir.create("plots", showWarnings = FALSE)
iwalk(figures, \(args, name) {
  lean_plot <- do.call(plot_lean, args)
  ggsave(sprintf("plots/%s.pdf", name), lean_plot, width = 10, height = 5.5)
  ggsave(sprintf("plots/%s.png", name), lean_plot, width = 10, height = 5.5, dpi = 300, bg = "white")
})
