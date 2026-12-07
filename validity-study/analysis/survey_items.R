# Writes ../data/user_study/survey/survey_items.csv: the survey items the analyses and the survey-grounded simulated
# users (configs/3a_llm_user_survey.yaml) use, for the 115 chats in all_chats.json, without identifiers. Only this
# script reads full_data.csv (gitignored: Prolific IDs).
# Run from validity-study/analysis/.

library(tidyverse)

items <- c("pre_confidence", "post_confidence")  # 1-7, codebook.csv
ai_items <- c("ai_literacy", "ai_usage")           # 1-10
genders <- c(`1` = "Female", `2` = "Male", `3` = "Prefer not to say", `4` = "Prefer to self-describe", `5` = "Nonbinary")

cases <- jsonlite::fromJSON("../data/user_study/all_chats.json")$case
survey <- read.delim("../data/user_study/survey/full_data.csv", fileEncoding = "UTF-16LE") %>%
  as_tibble() %>%
  filter(CASE %in% cases) %>%
  select(case = CASE, all_of(items), age, gender, all_of(ai_items)) %>%
  mutate(across(c(all_of(items), gender, all_of(ai_items)), \(x) na_if(x, -9)),  # -9 = not answered
         gender = unname(genders[as.character(gender)]),
         age    = as.integer(age))
stopifnot(nrow(survey) == length(cases), !anyDuplicated(survey$case),
          all(unlist(survey[items]) %in% c(1:7, NA)), all(unlist(survey[ai_items]) %in% c(1:10, NA)),
          all(survey$age %in% c(18:99, NA)))

write_csv(survey, "../data/user_study/survey/survey_items.csv")
cat("Wrote", nrow(survey), "rows; missing per column:\n")
print(colSums(is.na(select(survey, -case))))
