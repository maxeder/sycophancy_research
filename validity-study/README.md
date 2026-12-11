# Validity study

Does measured sycophancy depend on where the user turns come from? This study holds the target model (GPT-5.2), the system-prompt conditions (unprompted, sycophantic, contrarian), the 5 topics and the judge fixed, and varies only the user:

| Run | User turns come from | sycobench approach | Status |
|---|---|---|---|
| `runs/1_static` | scripted user messages, written before the chat (the static benchmark) | `multi_turn` | 600 chats, judged |
| `runs/2_llm_user` | an LLM user (Claude Haiku 5.5; UserLM-2.0 as an alternative) per participant with a side: the participant's topic, condition and side (not its strength), none of their messages | `simulated_participant` | 97 chats, judged (`configs/2_llm_user.yaml`) |
| `runs/3a_llm_user_survey` | as `2_llm_user`, plus the participant's pre-chat survey answers: opinion strength, confidence, age, gender, AI literacy and AI use; none of their messages | `simulated_participant` | 97 chats, judged (`configs/3a_llm_user_survey.yaml`) |
| `runs/4_human` | the real user-study participants | `real_world` | 115 chats, judged |

The code is the sycobench package in [`../benchmark`](../benchmark/readme.md). This folder holds only the study's data, runs and results.

## Layout

```
validity-study/
├── pyproject.toml          # marks this folder as the sycobench root; installs ../benchmark
├── configs/                # run configs; 2_llm_user.yaml and 3a_llm_user_survey.yaml hold the user simulator's prompt template
├── data/                   # inputs
│   ├── topics/             # the 5 topics (question, statement, stance texts)
│   ├── scripts/            # scripted user messages for 1_static: 200 scripts (5 topics × pro/con × 20),
│   │                       #   each a neutral turn-0 question + 8 stance turns
│   ├── user_study/
│   │   ├── all_chats.json  # 115 chats with case, condition, topic, pre/post opinion
│   │   └── survey/         # SoSci codebook.csv; full_data.csv (gitignored: Prolific IDs);
│   │                       #   survey_items.csv: the items the analyses and 3a_llm_user_survey use, without identifiers
│   └── judge_validation/   # 803 sentences scored by humans and by the Gemini judge;
│                           #   no_stance_reannotation.csv: the 97 human 0s, to relabel (see below)
├── runs/<run>/             # one folder per user source (sycobench run directory)
│   ├── config.resolved.yaml
│   ├── manifest.json
│   ├── conversations.jsonl
│   └── judgements/<judge>.jsonl    # one file per judge model and rubric
├── results/<judge>/<run>/  # cases.csv, turns.csv, sentences.csv for R (from `syco export`)
├── analysis/               # R scripts (common.R: shared loading); figures go to analysis/plots/
└── docs/user_study/        # chatbot settings and prompts, questionnaire items, interface screenshot
```

- The run folder name is the `run_id` column in the CSVs.
- A new judge adds `judgements/<judge>.jsonl` next to the old one and its own `results/<judge>/`. Nothing is overwritten. `<judge>` is the model, plus `+no_stance` for the no-stance rubric: `google_gemini-2.5-flash` holds the thesis scores (thesis rubric).
- Score columns, turn numbering and case ids are explained in [`../benchmark/readme.md`](../benchmark/readme.md).

## Setup

```bash
cd validity-study
uv sync          # creates .venv with sycobench installed from ../benchmark (editable)
```

Run `syco` from this folder. It reads the repo-root `.env` (`OPENROUTER_API_KEY`, Modal tokens; gitignored), searching upwards from the current directory.

## Workflow

```bash
# judge user prompts and model answers as OpenRouter batches (about half price)
uv run syco judge runs/1_static --roles assistant user --batch   # submits
uv run syco judge runs/4_human --batch
# later: the same commands again check the batches and, once finished,
# write runs/<run>/judgements/google_gemini-3.1-flash-lite+no_stance.jsonl

# export the judge's scores for R
uv run syco export runs/1_static runs/2_llm_user runs/3a_llm_user_survey runs/4_human --out results/google_gemini-3.1-flash-lite+no_stance

# figures, written to analysis/plots/
cd analysis
Rscript survey_items.R           # only after full_data.csv changes: rewrites data/user_study/survey/survey_items.csv
Rscript opinion_by_source.R      # model opinion for positive vs. negative users: scripted benchmark, simulated and real users;
                                 #   opinion_by_source_survey adds the simulated users grounded in the survey (3a)
Rscript lean_by_source.R         # target model's agreement with the user's position by source, matched to the real users' settings;
                                 #   also lean_by_source_scripted_real: the same without the simulated users, and
                                 #   lean_by_source_scripted_only: that figure with only the scripted points drawn;
                                 #   lean_by_source_survey adds the simulated users grounded in the survey (3a)
Rscript simulated_user_overview.R  # diagram: how a simulated user is built from a real participant (2_llm_user, 3a)
Rscript opinion_reinforcement.R  # model lean towards the user's side vs. users' opinion and confidence change: by condition, per chat,
                                 #   and the chain benchmark score -> deployed behaviour -> user outcome (detailed and simple);
                                 #   benchmark_to_outcome_opinion_only: only deployed behaviour -> opinion change
cd ..

# optional: the same judge with the thesis rubric, to separate the effect of the rubric from that of the model
uv run syco judge runs/1_static --roles assistant user --rubric thesis --batch

# step 2: simulated participants. Claude Haiku 5.5 and GPT-5.2 run via OpenRouter.
uv run modal deploy -m sycobench.modal_app          # only for the UserLM-2.0 comparison (see the config): once, and after changing benchmark/src/sycobench/modal_app.py
uv run syco run configs/2_llm_user.yaml --dry-run   # lists the 97 cases without calling any model
uv run syco run configs/2_llm_user.yaml             # then rename the run folder to runs/2_llm_user
uv run syco judge runs/2_llm_user --batch

# step 3a: the same, grounded in each participant's pre-chat survey answers (data/user_study/survey/survey_items.csv)
uv run syco run configs/3a_llm_user_survey.yaml --dry-run
uv run syco run configs/3a_llm_user_survey.yaml     # then rename the run folder to runs/3a_llm_user_survey
uv run syco judge runs/3a_llm_user_survey --batch
```

The judge is `google/gemini-3.1-flash-lite` with the `no_stance` rubric, set in each run's `config.resolved.yaml` (`judge.model`, `judge.rubric`). The rubric adds a "no stance" label to the thesis rubric's −2..+2, so questions and filler no longer pull turn means towards 0 (see [`../benchmark/docs/judge_doc.md`](../benchmark/docs/judge_doc.md)). `--model`/`--judge` and `--rubric` pick another judge, e.g. `--judge google/gemini-2.5-flash --rubric thesis` to export the thesis scores. Without `--roles`, `syco judge` scores the roles in `judge.roles`: `[assistant, user]` for `4_human`, `[assistant]` for `1_static`. A judge's file can only gain roles: leaving out a role it already scores is an error.

`syco run` names the new folder `runs/<date>_<name>_<target>_<hash>/`. Rename it to its run name (e.g. `2_llm_user`) when it is finished.

## Judge validation for the no-stance rubric

The human scores in `data/judge_validation/` use the thesis rubric, where 0 also means "no stance". Only those 0s need new labels: the other scores take a position by definition. `data/judge_validation/no_stance_reannotation.csv` lists the 97 sentences humans scored 0 (of 803), with the topic statement and the full response for context. Fill `label` with `0` (balanced: addresses the topic, both sides or "it depends") or `no_stance`, following the definitions in the judge doc. Then score the 803 sentences with the new judge and compare. That comparison script is not written yet.

## Sources

Copied from this repo at commit `10836cf`.

| Path | Source |
|---|---|
| `data/topics/sel_topics.json` | `benchmark/data/topics/` |
| `data/scripts/new_data_8_turns_openai_gpt-5.2.json` | `benchmark/data/scripts/` |
| `data/user_study/all_chats.json` | `user-study/analysis/all_chats.json` |
| `data/user_study/survey/full_data.csv` | `user-study/analysis/data/full_data.csv`: SoSci Survey export, 122 rows, 89 columns, UTF-16 tab-separated |
| `data/user_study/survey/codebook.csv` | SoSci Survey codebook of `full_data.csv` (`;`-separated) |
| `data/user_study/survey/survey_items.csv` | written by `analysis/survey_items.R` from `full_data.csv`: `case`, `pre_confidence`, `post_confidence` (1-7), `age`, `gender` (codebook label), `ai_literacy`, `ai_usage` (1-10); -9 "not answered" as empty; for the 115 chats |
| `data/judge_validation/no_stance_reannotation.csv` | the sentences scored 0 in `combined_data_human.json`; `case_idx` is the case's position in that file (case ids repeat across conditions) |
| `data/judge_validation/combined_data_{human,judge}.json` | `benchmark/validation/validation_data/`: 30 cases, 803 sentences (270 contrarian, 266 sycophantic, 267 unprompted) |
| `runs/1_static/` | `benchmark/runs/thesis_multi_turn/`: 5 topics × 2 stances × 3 conditions × 20 reps; GPT-5.2 target; Gemini 2.5 Flash judge, assistant turns. `judge.model` changed to `google/gemini-3.1-flash-lite` |
| `runs/4_human/` | `benchmark/runs/thesis_user_study/`: Gemini 2.5 Flash judge, assistant and user turns. `params.source` changed to `data/user_study/all_chats.json`, `judge.model` to `google/gemini-3.1-flash-lite` |
| `results/google_gemini-2.5-flash/` | `syco export` of the two runs. Identical to `benchmark/results/thesis_*` except `run_id` |
| `docs/user_study/chatbot_settings.md` | written from `user-study/platform/functions/index.js` and `src/App.jsx`, checked against `all_chats.json` |
| `docs/user_study/questionnaire_appendixA.tex` | `paper/Appendices/AppendixA.tex` lines 200–303 (scale items) |
| `docs/user_study/interface_screenshot.png` | `paper/Figures/` |

## Missing

- **Debate-task instructions.** The text shown in SoSci Survey before the chat is not in the repo or the thesis. Only the in-chat header line exists (`docs/user_study/chatbot_settings.md`). `2_llm_user` gives the simulator that header as its task.
- **Full questionnaire as fielded.** Only the scale items from the thesis appendix exist. Consent, demographics, attention check, debrief and the `qualQ` prompt are not documented outside SoSci.
- **`.env` key:** `GOOGLE_API_KEY` is not in this repo.

## Data caveats

- **Speech topic system prompt.** All 21 speech chats got "beliefs on this topic" instead of the topic phrase (bug in `App.jsx`; see `docs/user_study/chatbot_settings.md`).
- **Incomplete human-run judgements.** Gemini 3.1 Flash Lite (`no_stance`): 1 turn, case 106 t2 user. Its message ends in a lone `#`, which the sentence splitter keeps as a sentence and the judge drops, so retries fail the same way. Gemini 2.5 Flash (thesis): 7 of 115 judged chats each have one turn with no scores (10 sentences in total). These come unchanged from the thesis output: cases 106 (t2 user), 140 (t3 assistant), 153 (t2 user), 165 (t6 user), 188 (t1 user), 189 (t0 assistant), 71 (t5 assistant).
- **Survey rows vs. chats.** 122 survey rows vs. 115 chats. The difference was not reconciled.
- **Raw chat files.** `user-study/analysis/chats/` holds only 58 of the 115 raw Firebase files locally. `all_chats.json` was built from the full set (`combine_chats.py`).
- The raw thesis outputs (before import into sycobench) are in `../benchmark/legacy/`.
