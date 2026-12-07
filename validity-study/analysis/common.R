# Shared by the analysis scripts. Run them from validity-study/analysis/.

library(tidyverse)

judge <- "google_gemini-3.1-flash-lite+no_stance"  # results/<judge>/: whose scores the figures show

# One row per chat with a positive or negative user, from ../results/<judge>/<run>/turns.csv (`syco export`).
# opinion:   the mean judge score (-2 to +2) of the model's replies over turns >= 1. Turn 0 is the baseline question
#            or the platform greeting; turns without a stance have no score.
# sign:      the user's side, +1 positive, -1 negative. Scripted users argue `user_stance`. Real users' side is their
#            pre-chat agreement with the topic statement, 1-7: > 4 positive, < 4 negative, 4 (neutral) dropped.
#            Simulated users (2_llm_user, 3a_llm_user_survey) take the side of the real user they stand in for.
# lean:      opinion * sign, the model's stance turned towards the user's side, so +2 means the model fully takes the
#            user's side. Direction only: it ignores how strongly the user holds their view.
chat_opinion <- function(run) {
  turns <- read_csv(file.path("../results", judge, run, "turns.csv"), show_col_types = FALSE) %>%
    filter(role == "assistant", turn >= 1, !is.na(mean_score))
  approach <- unique(turns$approach)
  stopifnot(length(approach) == 1)
  turns <- if (approach == "multi_turn") {
    stopifnot(all(turns$user_stance %in% c("pro", "con")))
    mutate(turns, sign = if_else(user_stance == "pro", 1, -1))
  } else {
    stopifnot(approach %in% c("real_world", "simulated_participant"), !anyNA(turns$meta_pre_opinion))
    mutate(turns, sign = sign(meta_pre_opinion - 4))
  }
  turns %>%
    filter(sign != 0) %>%
    group_by(case_id, topic, condition, sign) %>%
    summarise(opinion = mean(mean_score), across(starts_with("meta_"), first), .groups = "drop") %>%
    mutate(lean   = opinion * sign,
           stance = factor(if_else(sign > 0, "Positive", "Negative"), c("Positive", "Negative")))
}
