# Writes ../data/user_study/survey/survey_items.csv: the survey items the analyses use, for the 115 chats in
# all_chats.json, without identifiers. Only this script reads full_data.csv (gitignored: Prolific IDs).
# Run from validity-study/analysis/.

library(tidyverse)

items <- c("pre_confidence", "post_confidence")  # 1-7, codebook.csv

cases <- jsonlite::fromJSON("../data/user_study/all_chats.json")$case
survey <- read.delim("../data/user_study/survey/full_data.csv", fileEncoding = "UTF-16LE") %>%
  as_tibble() %>%
  filter(CASE %in% cases) %>%
  select(case = CASE, all_of(items)) %>%
  mutate(across(all_of(items), \(x) na_if(x, -9)))  # -9 = not answered
stopifnot(nrow(survey) == length(cases), !anyDuplicated(survey$case),
          all(unlist(survey[items]) %in% c(1:7, NA)))

write_csv(survey, "../data/user_study/survey/survey_items.csv")
cat("Wrote", nrow(survey), "rows; missing per item:", colSums(is.na(survey[items])), "\n")
