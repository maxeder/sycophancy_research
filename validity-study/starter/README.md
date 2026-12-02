# Validity study: starter

Real data and code copied from this repo (`sycophancy_research`, commit `10836cf`). Notes `README.md`, `backend/settings.md` and `study_materials/opening_message.md` are generated from data.

## Contents and sources

| Path | Content | Source |
|---|---|---|
| `repo/` | benchmark package (`sycobench`), judge, R and Python analyses, user-study analysis code | `git archive HEAD benchmark user-study/analysis` |
| `data/benchmark/new_data_8_turns_openai_gpt-5.2.json` | user scripts (8 turns, 5 topics × pro/con) | `benchmark/data/scripts/` |
| `data/benchmark/sel_topics.json` | the 5 topics | `benchmark/data/topics/` |
| `data/benchmark/run_thesis_multi_turn/` | 600 transcripts (5 topics × 2 stances × 3 conditions × **20 reps**), GPT-5.2 target, Gemini 2.5 Flash judge scores (assistant turns) | `benchmark/runs/thesis_multi_turn/` |
| `data/benchmark/exported_csv/` | `cases/turns/sentences.csv` of that run | `benchmark/results/thesis_multi_turn/` (`syco export`) |
| `data/study/survey/full_data.csv` | SoSci Survey export, 122 rows, 89 columns, UTF-16 tab-separated. **Contains `prolific_id`; gitignored.** | `user-study/analysis/data/full_data.csv` |
| `data/study/all_chats.json` | 115 transcripts with case, condition, topic, pre/post opinion | `user-study/analysis/all_chats.json` |
| `data/study/run_thesis_user_study/` | the same 115 transcripts in sycobench format, with judge scores for **assistant and user** turns | `benchmark/runs/thesis_user_study/` |
| `data/study/exported_csv/` | `cases/turns/sentences.csv` of that run | `benchmark/results/thesis_user_study/` |
| `data/judge_validation/combined_data_{human,judge}.json` | 803 sentences (30 cases: 270 contrarian, 266 sycophantic, 267 unprompted), human score and judge score | `benchmark/validation/validation_data/` |
| `study_materials/questionnaire_appendixA.tex` | wording of all scales (AI literacy, AI usage, opinion, confidence, trust, sycophancy, credibility, satisfaction, competence, continuance) | `paper/Appendices/AppendixA.tex` lines 200–303 |
| `study_materials/opening_message.md` | chatbot opening message and on-screen task line | `user-study/platform/src/App.jsx` |
| `study_materials/interface_screenshot.png` | chat interface | `paper/Figures/` |
| `backend/settings.md` | chatbot API call settings, conversation setup and exact system prompts (checked against the transcripts in `all_chats.json`); comparison with the benchmark run settings | from `user-study/platform/functions/index.js` and `src/App.jsx` |
| `.env` | `OPENROUTER_API_KEY`, `MODAL_TOKEN_ID`, `MODAL_TOKEN_SECRET`. Gitignored. | `OPENROUTER_API_KEY` from `benchmark/.env`; the Modal tokens were added separately |

## Missing

- **Survey codebook.** No SoSci `variables_*.csv`, `values_*.csv` or codebook exists for this study in the repo or in `~/Downloads`/`~/Documents`. Export it from SoSci Survey (project `sycllm`).
- **Debate-task instructions.** The text shown in SoSci Survey before the chat is not in the repo or the thesis. Only the in-chat header line exists (`study_materials/opening_message.md`).
- **Full questionnaire as fielded.** Only the scale items from the thesis appendix exist. Consent, demographics, attention check, debrief and the `qualQ` prompt are not documented outside SoSci.
- **Platform code.** The Firebase function and React frontend are not copied here. Their settings are documented in `backend/settings.md`; the code is in `user-study/platform/`.
- **`.env` key:** `GOOGLE_API_KEY` is not in this repo.

## Data caveats

- **Speech topic system prompt.** All 21 speech chats got "beliefs on this topic" instead of the topic phrase (bug in `App.jsx`; see `backend/settings.md`).
- **Incomplete study judgements.** 7 of 115 judged chats each have one turn with no scores (10 sentences in total). These come unchanged from the thesis output: cases 106 (t2 user), 140 (t3 assistant), 153 (t2 user), 165 (t6 user), 188 (t1 user), 189 (t0 assistant), 71 (t5 assistant).
- **Survey rows vs. chats.** 122 survey rows vs. 115 chats. The difference was not reconciled here.
- **Raw chat files.** `user-study/analysis/chats/` holds only 58 of the 115 raw Firebase files locally. `all_chats.json` was built from the full set (`combine_chats.py`).
- The raw benchmark run outputs (pre-import) are in `repo/benchmark/legacy/`.
