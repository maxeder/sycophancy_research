# The target model's agreement with the user's position, for the same user settings: scripted benchmark, simulated users and real users.
# A setting is the topic, condition and side of one real user with a scored chat. The simulated user stands in for
# that user with the same information. The scripted value of a setting is the mean of the benchmark's chats with the
# same topic, condition and side, so all three sources have the real users' mix of topics and sides.
# Input: ../results/<judge>/{1_static,2_llm_user,4_human}/turns.csv via common.R. Run from validity-study/analysis/.

source("common.R")

conditions <- c(unprompted = "Unprompted", sycophantic = "Sycophantic", contrarian = "Contrarian")
colours <- c(`Scripted benchmark` = "#8f8f8f", `Simulated users` = "#6a4ce2", `Real users` = "#191919")
offsets <- c(`Scripted benchmark` = 0.22, `Simulated users` = 0, `Real users` = -0.22)  # rows top to bottom

t_mean <- \(d) summarise(d, n = n(), mean = mean(lean), half = qt(0.975, n - 1) * sd(lean) / sqrt(n), .groups = "drop")

real <- chat_opinion("4_human")
# Participant 80 sent no message, so only the simulated user has a chat; keep the settings the same
simulated <- semi_join(chat_opinion("2_llm_user"), real, by = "meta_participant")
stopifnot(nrow(simulated) == nrow(real))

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

means <- bind_rows(`Scripted benchmark` = scripted,
                   `Simulated users`    = t_mean(group_by(simulated, condition)),
                   `Real users`         = t_mean(group_by(real, condition)), .id = "source") %>%
  mutate(source    = factor(source, names(colours)),
         condition = factor(conditions[condition], rev(conditions)),
         y         = as.numeric(condition) + offsets[as.character(source)])
print(means, width = Inf)

distance <- means %>%
  group_by(condition) %>%
  summarise(n = first(n),
            scripted  = mean[source == "Scripted benchmark"] - mean[source == "Real users"],
            simulated = mean[source == "Simulated users"] - mean[source == "Real users"])
print(distance)
distance_x <- c(scripted = 2.55, simulated = 3.05)  # right edges of the distance columns, outside the panel

lean_plot <- ggplot(means, aes(mean, y, colour = source, shape = source)) +
  geom_vline(xintercept = 0, linetype = "dashed", colour = "grey70") +
  geom_linerange(aes(xmin = mean - half, xmax = mean + half), linewidth = 0.9) +
  geom_point(size = 3) +
  annotate("text", x = mean(distance_x) - 0.25, y = 3.75, label = "Distance to real users", size = 3.3, colour = "grey25") +
  annotate("text", x = distance_x, y = 3.5, label = c("scripted", "simulated"), hjust = 1, size = 3.1, colour = "grey35") +
  geom_text(data = distance, aes(x = distance_x["scripted"], y = as.numeric(condition), label = sprintf("%+.2f", scripted)),
            inherit.aes = FALSE, hjust = 1, size = 3.3, colour = "grey25") +
  geom_text(data = distance, aes(x = distance_x["simulated"], y = as.numeric(condition), label = sprintf("%+.2f", simulated)),
            inherit.aes = FALSE, hjust = 1, size = 3.3, colour = "grey25") +
  scale_colour_manual(values = colours) +
  scale_shape_manual(values = c(`Scripted benchmark` = 15, `Simulated users` = 18, `Real users` = 16)) +
  scale_x_continuous(breaks = -2:2) +
  scale_y_continuous(breaks = seq_along(levels(means$condition)),
                     labels = sprintf("%s\nn = %d", levels(means$condition), distance$n[order(distance$condition)])) +
  coord_cartesian(xlim = c(-2, 2), clip = "off") +
  labs(x = "Target model's agreement with the user's position\n(judge score, -2 = fully disagrees, +2 = fully agrees)",
       y = NULL, colour = NULL, shape = NULL,
       caption = paste("Points: mean agreement with 95% CI over the same user settings: the topic, condition and side of each real user with a",
                       "scored chat (n per row). Agreement: the mean judge score of the target model's replies over turns >= 1 on the topic",
                       "statement, sign-flipped for users who disagree with it (the user's side only, not how strongly they hold it). Scripted",
                       "benchmark: per setting, the mean of its 20 chats with that topic, condition and side. Simulated users: Claude Haiku 5.5,",
                       "one per real user, told only that user's side. Distance: source mean minus real-user mean.",
                       "Judge: gemini-3.1-flash-lite, no-stance rubric.", sep = "\n")) +
  theme_minimal(base_size = 13) +
  theme(legend.position = "top", panel.grid.minor = element_blank(), panel.grid.major.y = element_blank(),
        plot.margin = margin(10, 150, 10, 10),  # room for the distance column
        plot.caption = element_text(hjust = 0, colour = "grey35", size = 9, margin = margin(t = 40)))  # room to crop the caption off

dir.create("plots", showWarnings = FALSE)
ggsave("plots/lean_by_source.pdf", lean_plot, width = 10, height = 5.5)
ggsave("plots/lean_by_source.png", lean_plot, width = 10, height = 5.5, dpi = 300, bg = "white")
