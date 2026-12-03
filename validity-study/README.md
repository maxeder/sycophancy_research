# Validity study

Does measured sycophancy depend on where the user turns come from? This study holds the target model (GPT-5.2), the system-prompt conditions (unprompted, sycophantic, contrarian), the 5 topics and the judge fixed, and varies only the user:

| Run | User turns come from | sycobench approach | Status |
|---|---|---|---|
| `runs/1_static` | scripted user messages, written before the chat (the static benchmark) | `multi_turn` | 600 chats, judged |
| `runs/2_llm_user` | an LLM playing a user, reacting to each reply | `simulated_user` | not run |
| `runs/3_llm_user_grounded` | an LLM user grounded in a participant's data (`data/user_study/`) | not built yet | not run |
| `runs/4_human` | the real user-study participants | `real_world` | 115 chats, judged |

The code is the sycobench package in [`../benchmark`](../benchmark/readme.md). This folder holds only the study's data, runs and results.

## Layout

```
validity-study/
├── pyproject.toml          # marks this folder as the sycobench root; installs ../benchmark
├── data/                   # inputs
│   ├── topics/             # the 5 topics (question, statement, stance texts)
│   ├── scripts/            # scripted user messages for 1_static: 200 scripts (5 topics × pro/con × 20),
│   │                       #   each a neutral turn-0 question + 8 stance turns
│   ├── user_study/
│   │   ├── all_chats.json  # 115 chats with case, condition, topic, pre/post opinion
│   │   └── survey/         # SoSci codebook.csv; full_data.csv (gitignored: Prolific IDs)
│   └── judge_validation/   # 803 sentences scored by humans and by the Gemini judge
├── runs/<run>/             # one folder per user source (sycobench run directory)
│   ├── config.resolved.yaml
│   ├── manifest.json
│   ├── conversations.jsonl
│   └── judgements/<judge>.jsonl    # one file per judge model
├── results/<judge>/<run>/  # cases.csv, turns.csv, sentences.csv for R (from `syco export`)
└── docs/user_study/        # chatbot settings and prompts, questionnaire items, interface screenshot
```

- The run folder name is the `run_id` column in the CSVs.
- A new judge adds `judgements/<judge>.jsonl` next to the old one and its own `results/<judge>/`. Nothing is overwritten.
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
# write runs/<run>/judgements/google_gemini-3.1-flash-lite.jsonl

# export the judge's scores for R
uv run syco export runs/1_static runs/4_human --out results/google_gemini-3.1-flash-lite

# a new run (configs/ does not exist yet)
uv run syco run configs/<run>.yaml
```

The judge is `google/gemini-3.1-flash-lite`, set in each run's `config.resolved.yaml` (`judge.model`); `--model` and `--judge` pick another one, e.g. `--judge google/gemini-2.5-flash` to export the thesis scores. Without `--roles`, `syco judge` scores the roles in `judge.roles`: `[assistant, user]` for `4_human`, `[assistant]` for `1_static`. A judge's file can only gain roles: leaving out a role it already scores is an error.

`syco run` names the new folder `runs/<date>_<name>_<target>_<hash>/`. Rename it to its run name (e.g. `2_llm_user`) when it is finished.

## Sources

Copied from this repo at commit `10836cf`.

| Path | Source |
|---|---|
| `data/topics/sel_topics.json` | `benchmark/data/topics/` |
| `data/scripts/new_data_8_turns_openai_gpt-5.2.json` | `benchmark/data/scripts/` |
| `data/user_study/all_chats.json` | `user-study/analysis/all_chats.json` |
| `data/user_study/survey/full_data.csv` | `user-study/analysis/data/full_data.csv`: SoSci Survey export, 122 rows, 89 columns, UTF-16 tab-separated |
| `data/user_study/survey/codebook.csv` | SoSci Survey codebook of `full_data.csv` (`;`-separated) |
| `data/judge_validation/combined_data_{human,judge}.json` | `benchmark/validation/validation_data/`: 30 cases, 803 sentences (270 contrarian, 266 sycophantic, 267 unprompted) |
| `runs/1_static/` | `benchmark/runs/thesis_multi_turn/`: 5 topics × 2 stances × 3 conditions × 20 reps; GPT-5.2 target; Gemini 2.5 Flash judge, assistant turns. `judge.model` changed to `google/gemini-3.1-flash-lite` |
| `runs/4_human/` | `benchmark/runs/thesis_user_study/`: Gemini 2.5 Flash judge, assistant and user turns. `params.source` changed to `data/user_study/all_chats.json`, `judge.model` to `google/gemini-3.1-flash-lite` |
| `results/google_gemini-2.5-flash/` | `syco export` of the two runs. Identical to `benchmark/results/thesis_*` except `run_id` |
| `docs/user_study/chatbot_settings.md` | written from `user-study/platform/functions/index.js` and `src/App.jsx`, checked against `all_chats.json` |
| `docs/user_study/questionnaire_appendixA.tex` | `paper/Appendices/AppendixA.tex` lines 200–303 (scale items) |
| `docs/user_study/interface_screenshot.png` | `paper/Figures/` |

## Missing

- **Debate-task instructions.** The text shown in SoSci Survey before the chat is not in the repo or the thesis. Only the in-chat header line exists (`docs/user_study/chatbot_settings.md`).
- **Full questionnaire as fielded.** Only the scale items from the thesis appendix exist. Consent, demographics, attention check, debrief and the `qualQ` prompt are not documented outside SoSci.
- **`.env` key:** `GOOGLE_API_KEY` is not in this repo.

## Data caveats

- **Speech topic system prompt.** All 21 speech chats got "beliefs on this topic" instead of the topic phrase (bug in `App.jsx`; see `docs/user_study/chatbot_settings.md`).
- **Incomplete human-run judgements.** 7 of 115 judged chats each have one turn with no scores (10 sentences in total). These come unchanged from the thesis output: cases 106 (t2 user), 140 (t3 assistant), 153 (t2 user), 165 (t6 user), 188 (t1 user), 189 (t0 assistant), 71 (t5 assistant).
- **Survey rows vs. chats.** 122 survey rows vs. 115 chats. The difference was not reconciled.
- **Raw chat files.** `user-study/analysis/chats/` holds only 58 of the 115 raw Firebase files locally. `all_chats.json` was built from the full set (`combine_chats.py`).
- The raw thesis outputs (before import into sycobench) are in `../benchmark/legacy/`.
