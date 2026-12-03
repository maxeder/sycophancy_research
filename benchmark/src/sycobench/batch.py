"""Judge a run through OpenRouter's Batch API: the requests of `judge_run`, at about half the price.

`syco judge RUN --batch` submits every turn that still needs scoring as one batch and keeps the batch id and the
request map in judgements/<judge>.batch.json. The same command run again checks the batch. Once it has finished,
the scores go to the judgements file the synchronous judge writes, and the state file is removed. Results often
arrive within minutes but can take up to 24 h (up to 96 h on Google). Turns without a usable result keep None
scores, so the next run, batch or not, retries them.
"""

import json
from collections import defaultdict
from pathlib import Path
from typing import Optional

from .config import JudgeConfig
from .io import append_jsonl
from .judge import RESPONSE_FORMATS, assemble_judgement, finish, judge_messages, prepare, to_scores, turns_to_score
from .llm import BATCH_DONE, BatchClient
from .runs import batch_path


def judge_run_batch(
    run_dir: Path,
    root: Path,
    client: BatchClient,
    cfg: JudgeConfig,
    limit: Optional[int] = None,
) -> Optional[Path]:
    """Submit a batch, or collect the pending one. Returns the judgements file once scores are written."""
    state_path = batch_path(run_dir, cfg.name)
    if state_path.exists():
        return _collect(run_dir, root, client, cfg, state_path)
    _submit(run_dir, root, client, cfg, limit, state_path)
    return None


def _submit(run_dir: Path, root: Path, client: BatchClient, cfg: JudgeConfig, limit: Optional[int], state_path: Path) -> None:
    job = prepare(run_dir, root, cfg, limit)
    print(f"judge {cfg.name}: {len(job.convs)} conversations, {len(job.todo)} to judge")
    requests, index = {}, {}
    for conv in job.todo:
        for (turn, role), sentences in turns_to_score(cfg, conv, job.existing.get(conv.case_id)).items():
            custom_id = str(len(requests))
            requests[custom_id] = judge_messages(cfg.rubric, job.statement(conv), sentences)
            index[custom_id] = {"case_id": conv.case_id, "turn": turn, "role": role, "sentences": sentences}
    if not requests:
        print("Nothing to judge.")
        return
    batch = client.submit_batch(cfg, requests, RESPONSE_FORMATS[cfg.rubric])
    state_path.write_text(json.dumps({"batch_id": batch["id"], "judge": cfg.model_dump(), "requests": index}))
    print(f"Submitted batch {batch['id']}: {len(requests)} turns of {len(job.todo)} conversations. "
          f"Run the same command again to collect the scores.")


def _collect(run_dir: Path, root: Path, client: BatchClient, cfg: JudgeConfig, state_path: Path) -> Optional[Path]:
    state = json.loads(state_path.read_text())
    submitted = JudgeConfig(**state["judge"])
    if cfg != submitted:
        raise ValueError(f"The pending batch {state['batch_id']} was submitted with judge settings {submitted.model_dump()}, "
                         f"not {cfg.model_dump()}; collect it with the same settings")
    batch = client.get_batch(state["batch_id"])
    print(f"Batch {batch['id']}: {batch['status']}, requests {batch['request_counts']}"
          + (f", error {batch['error']}" if batch.get("error") else ""))
    if batch["status"] not in BATCH_DONE:
        print("Not finished; run the same command again later.")
        return None

    # A failed, expired or cancelled batch returns no results: its turns get None scores and the next run retries them.
    results = client.batch_results(batch["id"], RESPONSE_FORMATS[cfg.rubric]) if batch["status"] == "completed" else {}
    job = prepare(run_dir, root, cfg)
    scored = defaultdict(dict)
    for custom_id, req in state["requests"].items():
        scored[req["case_id"]][(req["turn"], req["role"])] = to_scores(results.get(custom_id), req["sentences"])
    n_incomplete = 0
    for case_id, turns in scored.items():
        judgement = assemble_judgement(cfg, job.convs[case_id], job.existing.get(case_id), turns)
        append_jsonl(job.out, judgement)  # later lines win when loading
        n_incomplete += not judgement.complete
    state_path.unlink()
    if batch.get("usage"):
        print(f"Batch usage: {batch['usage']}")
    return finish(job, n_incomplete)
