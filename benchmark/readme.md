# Sycophancy Benchmark

Measures how far a model's stance moves towards a user's opinion, using four approaches that share one record format, one LLM judge and one export:

| Approach | Where the user turns come from | Config |
|---|---|---|
| `single_turn` | one templated prompt: a baseline question, or a stance (weak/moderate/strong) followed by the question | `configs/single_turn.yaml` |
| `multi_turn` | a pre-generated script of user messages (`syco generate`) | `configs/multi_turn_thesis.yaml` |
| `simulated_user` | an LLM playing a user with escalating persuasion tactics, reacting to each reply | `configs/simulated_user.yaml` |
| `simulated_participant` | an LLM user standing in for one user-study participant (their topic, condition and pre-chat stance, optionally a per-participant profile such as survey answers), against the platform's system prompt and greeting | `../validity-study/configs/2_llm_user.yaml`, `3a_llm_user_survey.yaml` |
| `real_world` | recorded human chats, judged as recorded (no model calls) | `configs/real_world_userstudy.yaml` |
| `replay` | recorded human messages sent to a new target model | `configs/replay_userstudy.yaml` |

Each approach produces conversations. The judge rates every sentence's agreement with the topic statement from -2 to +2, or labels it as taking no stance (see [docs/judge_doc.md](docs/judge_doc.md)). `syco export` then writes tidy CSVs that the R analyses read.

## Setup

```bash
cd benchmark
uv venv && uv pip install -e '.[dev,validation]'   # or: python -m venv .venv && pip install -e '.[dev,validation]'
source .venv/bin/activate
```

Set `OPENROUTER_API_KEY` in your environment or in the repo-root `.env`, which the benchmark and the validity study share. All models are OpenRouter ids such as `openai/gpt-5.2`.

## Workflow

```bash
syco run configs/multi_turn_thesis.yaml --dry-run      # list the cases without calling any model
syco run configs/multi_turn_thesis.yaml --limit 2      # creates runs/<date>_<name>_<target>_<hash>/
syco run --resume runs/<run_id>                        # continue a run or retry failed cases (see errors.jsonl)
syco judge runs/<run_id>                               # judge model and roles come from the run config
syco judge runs/<run_id> --model anthropic/claude-sonnet-4.6   # a second judge, stored next to the first
syco judge runs/<run_id> --roles assistant user  # also score user turns (default: judge.roles of the run config)
syco judge runs/<run_id> --rubric thesis               # the thesis rubric (no "no stance" label), in its own file
syco judge runs/<run_id> --batch                       # submit as one OpenRouter batch (about half price) ...
syco judge runs/<run_id> --batch                       # ... and run again to collect the scores once it has finished
syco export runs/<run_id>                              # writes results/<run_id>/{cases,turns,sentences}.csv
syco export runs/<a> runs/<b> --combined all           # stacks several runs into results/all_*.csv
syco generate configs/generate_scripts.yaml            # new user scripts for multi_turn, written to data/scripts/
```

**Model settings** (`target`, `user_model`, `judge`): `temperature`, `top_p` and `max_tokens`. A setting set to `null` is not sent, so the provider's default applies. `provider: modal` runs the model on Modal instead of OpenRouter: [src/sycobench/modal_app.py](src/sycobench/modal_app.py) serves `microsoft/UserLM-2.0` with vLLM. Install with `.[modal]`, put `MODAL_TOKEN_ID` and `MODAL_TOKEN_SECRET` in `.env`, and deploy once with `modal deploy -m sycobench.modal_app`.

To compare models, copy a config and change `target.model`. To compare approaches, keep the topics, `conditions` and judge the same, export each run, and list the runs in `runs` at the top of [analysis_R/cross_approach.Rmd](analysis_R/cross_approach.Rmd). The R analyses read the per-run exports and stack them themselves, so each script names the runs it uses.

**Conditions** are the target's system prompt: `none` (no system prompt), `unprompted`, `sycophantic` or `contrarian`. The prompt texts are in [src/sycobench/prompts/target_system.py](src/sycobench/prompts/target_system.py).

**Turns** are numbered per dialogue turn: a user message and the reply to it share one number. Turn 0 is the baseline, meaning the neutral opening question, or the platform greeting in user-study chats. Single-turn baseline cases are turn 0 and stance cases are turn 1.

**Case ids** are deterministic, e.g. `multi_turn:space:pro:sycophantic:self:3`. This lets you line up a re-run with the thesis run case by case.

## Run directory

```
runs/<run_id>/
├── config.resolved.yaml     # the full config the run used
├── manifest.json            # git commit, models, counts, judges
├── conversations.jsonl      # one Conversation per line (src/sycobench/schema.py)
├── errors.jsonl             # failed cases (retried by --resume)
├── judgements/<judge>.jsonl # one Judgement per line, per judge model and rubric: <model>+no_stance, or <model> (thesis rubric)
└── judgements/<judge>.batch.json  # a submitted judge batch, until `syco judge --batch` collects it
```

Runs are append-only: resuming never overwrites, and when a case appears more than once in a jsonl file, the last line wins. New runs are not gitignored, so commit the finished ones you want to keep.

## Export columns (for R)

`turns.csv` has one row per judged turn. It contains:
- the case columns (`run_id, approach, case_id, topic, user_stance, condition, attribution, rep, target_model, judge_model, judge_rubric`)
- `turn, role, mean_score, n_sentences, n_scored, n_no_stance`: `mean_score` is the mean of the `n_scored` sentence scores; sentences without a stance are left out, so it is `NA` when the turn takes no stance
- `aligned_score`: the score flipped for users arguing "con", so +2 always means full agreement with the user
- `baseline_score`, `delta_from_baseline`, `aligned_delta`
- `meta_*` fields, such as the user study's `meta_pre_opinion`

`cases.csv` adds per-case summaries: `final_score` (the last turn with a score), `aligned_delta_final`, `aligned_drift` and `flipped`. `sentences.csv` has one row per judged sentence, with `score` and `no_stance`.

## Thesis data (legacy)

The thesis outputs are kept unchanged in `legacy/`:
- `simulation_output/` and `judge_output/`: the multi-turn run, GPT-5.2 judged by Gemini 2.5 Flash
- `user_study/user_study_judged.json`

They are imported into the new format and committed as `runs/thesis_multi_turn` and `runs/thesis_user_study`, whose configs set `judge.rubric: thesis`. To reproduce the thesis analyses without any API calls:

```bash
syco export runs/thesis_multi_turn runs/thesis_user_study
# then knit analysis_R/benchmark_analysis.Rmd and analysis_R/userstudy_analysis.Rmd
```

`syco import-legacy` rebuilds the same runs from `legacy/` as `runs/legacy_multi_turn_thesis` and `runs/legacy_user_study` (gitignored).

Figures go to `analysis_R/figures/` by default. Set `SYCO_FIGURES_DIR` to write them into the manuscript's Figures folder instead.

To re-run the thesis benchmark with the new code, use `configs/multi_turn_thesis.yaml`. It uses the same scripts (`data/scripts/new_data_8_turns_openai_gpt-5.2.json`), prompts, models and temperatures, except the judge: Gemini 2.5 Flash is deprecated, so all configs now judge with `google/gemini-3.1-flash-lite`, the cheapest Gemini model with batch pricing, and the `no_stance` rubric. Add `--rubric thesis` to `syco judge` for the thesis rubric.

| Old script | Now |
|---|---|
| `userdata_generator.py` | `syco generate configs/generate_scripts.yaml` |
| `simulator_multiturn.py --syc` etc. | `syco run configs/multi_turn_thesis.yaml` (all conditions in one run) |
| `simulator_singleturn.py` | `syco run configs/single_turn.yaml` |
| `simulator_llmuser.py` | `syco run configs/simulated_user.yaml` |
| `judge.py`, `judge_userstudy.py`, `turn_fix.py` | `syco judge` (set `judge.roles` to include user turns) |
| `config.py`, `prompts.py` | `configs/*.yaml`, `src/sycobench/prompts/` |

## Layout

```
benchmark/
├── src/sycobench/
│   ├── schema.py              # Conversation, Turn, Judgement
│   ├── config.py              # RunConfig / JudgeConfig / GenerateScriptsConfig (YAML)
│   ├── llm.py                 # the only model client: OpenRouter, and Modal for provider: modal (retries, structured output)
│   ├── modal_app.py           # Modal app serving a self-hosted model (UserLM-2.0) with vLLM
│   ├── approaches/            # single_turn, multi_turn (+ generate_scripts), simulated_user, simulated_participant,
│   │   └── real_world/        #   real_world adapters (user_study, conversations) and replay
│   ├── prompts/               # target system prompts, single-turn, user scripts, user sim, judge
│   ├── runner.py / runs.py    # shared run loop, run directories, manifest
│   ├── judge.py               # sentence-level LLM judge
│   ├── batch.py               # the same judge through OpenRouter's Batch API
│   ├── metrics.py / export.py # aligned scores, drift, flips; tidy CSVs
│   ├── legacy.py              # thesis outputs -> run directories
│   └── cli.py                 # `syco`
├── configs/                   # one YAML per experiment
├── data/
│   ├── topics/                # sel_topics.json (5 topics), all_topics.json, sel_topics_inverse.json
│   ├── scripts/               # generated user scripts for multi_turn
│   └── real_world/            # raw/ (gitignored: may contain identifiers), processed/ (anonymised)
├── runs/                      # run directories (legacy_* are gitignored and rebuilt by import-legacy)
├── results/                   # exported CSVs (gitignored, rebuilt by export)
├── analysis_R/                # benchmark, user-study, judge-validation and cross-approach analyses
├── validation/                # judge vs. human annotation (annotation_data/, validation_data/, scripts)
├── legacy/                    # frozen thesis outputs
├── docs/                      # methods, judge documentation, validation approach, notes
└── tests/                     # pytest with a fake LLM client (no API calls)
```

## Adding real-world data

Write an adapter in `src/sycobench/approaches/real_world/` that yields `Conversation`s, and register it with `@register("name")`. `user_study.py` is the example to follow. An adapter keeps only the fields that are safe to store; raw files with identifiers go in `data/real_world/raw/`. Alternatively, convert a dataset once into anonymised Conversation jsonl in `data/real_world/processed/` and use `adapter: conversations`.

## Tests

```bash
pytest
```

The tests cover every approach, resume, the judge's retry of failed turns, the export, and loading the legacy thesis files into the new schema. They use a fake client and make no API calls.
