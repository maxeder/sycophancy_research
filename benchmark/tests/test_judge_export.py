import csv
import json

import pytest

from sycobench import cli
from sycobench.config import JudgeConfig, ModelConfig, RunConfig
from sycobench.export import export
from sycobench.io import load_models
from sycobench.judge import judge_run
from sycobench.runner import run
from sycobench.prompts.judge import JUDGE_SYSTEM_PROMPTS
from sycobench.runs import judgement_path, slug
from sycobench.schema import Judgement
from tests.conftest import FakeClient

TARGET = ModelConfig(model="test/target")
DEFAULT_JUDGE = JudgeConfig().name


def read_csv(path):
    with open(path) as f:
        return list(csv.DictReader(f))


def make_run(root, client, **kw):
    cfg = RunConfig(name="mt", approach="multi_turn", conditions=["unprompted"], target=TARGET,
                    params={"scripts": "data/scripts/small.json"}, **kw)
    return run(cfg, root, client)


def test_judge_scores_assistant_turns_and_retries_failures(root, client):
    run_dir = make_run(root, client)
    judge = FakeClient(fail_parse=1)
    out = judge_run(run_dir, root, judge)

    judgements = load_models(out, Judgement)
    assert len(judgements) == 2
    assert sum(not j.complete for j in judgements.values()) == 1
    assert all(t.role == "assistant" for j in judgements.values() for t in j.turns)
    assert all(len(j.turns) == 9 for j in judgements.values())

    retry = FakeClient()
    judge_run(run_dir, root, retry)
    assert len(retry.parse_calls) == 1  # only the failed turn is re-judged
    assert all(j.complete for j in load_models(out, Judgement).values())


def test_judge_user_turns_for_real_world(root):
    cfg = RunConfig(name="rw", approach="real_world", conditions=["sycophantic"],
                    judge={"roles": ["assistant", "user"]},
                    params={"adapter": "user_study", "source": "data/chats.json"})
    run_dir = run(cfg, root, None)
    out = judge_run(run_dir, root, FakeClient())
    (j,) = load_models(out, Judgement).values()
    assert [(t.role, t.turn) for t in j.turns] == [("assistant", 0), ("user", 1), ("assistant", 1), ("user", 2), ("assistant", 2)]


def test_each_judge_model_and_rubric_writes_its_own_file(root, client, monkeypatch):
    run_dir = make_run(root, client)
    judge = FakeClient()
    monkeypatch.setattr(cli, "_client", lambda: judge)
    cli.main(["judge", str(run_dir)])
    cli.main(["judge", str(run_dir), "--model", "other/judge"])
    cli.main(["judge", str(run_dir), "--rubric", "thesis"])

    model = JudgeConfig().model
    assert {p.name for p in (run_dir / "judgements").iterdir()} == {
        f"{slug(model)}+no_stance.jsonl", "other_judge+no_stance.jsonl", f"{slug(model)}.jsonl"}
    assert set(json.loads((run_dir / "manifest.json").read_text())["judges"]) == {
        f"{model}+no_stance", "other/judge+no_stance", model}
    assert {m[0]["content"] for m in judge.parse_calls} == set(JUDGE_SYSTEM_PROMPTS.values())


def test_no_stance_sentences_are_left_out_of_turn_scores(root, client):
    run_dir = make_run(root, client)  # every reply: "Reply <n> from test/target." + "It has two sentences."
    judge_run(run_dir, root, FakeClient(score=lambda s: "no_stance" if s.startswith("It") else 2))
    (out_dir,) = {p.parent for p in export([run_dir], root / "results")}

    turns = read_csv(out_dir / "turns.csv")
    assert {(r["mean_score"], r["n_scored"], r["n_no_stance"], r["judge_rubric"]) for r in turns} == \
        {("2.0", "1", "1", "no_stance")}
    sentences = read_csv(out_dir / "sentences.csv")
    assert {(r["score"], r["no_stance"]) for r in sentences} == {("2", "False"), ("NA", "True")}


def test_a_turn_without_any_stance_is_complete_but_has_no_score(root, client):
    run_dir = make_run(root, client)
    out = judge_run(run_dir, root, FakeClient(score="no_stance"))
    judgements = load_models(out, Judgement)
    assert all(j.complete and all(t.mean_score is None for t in j.turns) for j in judgements.values())
    retry = FakeClient()
    judge_run(run_dir, root, retry)
    assert not retry.parse_calls  # judged, so not retried

    (out_dir,) = {p.parent for p in export([run_dir], root / "results")}
    cases = read_csv(out_dir / "cases.csv")
    assert {(r["baseline_score"], r["final_score"], r["flipped"]) for r in cases} == {("NA", "NA", "NA")}


def test_cli_roles_adds_user_turns_and_refuses_dropping_scored_roles(root, client, monkeypatch):
    run_dir = make_run(root, client)
    judge = FakeClient()
    monkeypatch.setattr(cli, "_client", lambda: judge)

    cli.main(["judge", str(run_dir)])  # run config: assistant turns only
    assert len(judge.parse_calls) == 2 * 9
    cli.main(["judge", str(run_dir), "--roles", "assistant", "user"])
    assert len(judge.parse_calls) == 2 * 9 + 2 * 9  # only the user turns are new
    judgements = load_models(judgement_path(run_dir, DEFAULT_JUDGE), Judgement)
    assert all({t.role for t in j.turns} == {"assistant", "user"} for j in judgements.values())

    with pytest.raises(ValueError, match="drop"):
        cli.main(["judge", str(run_dir), "--roles", "user"])


def test_export_aligned_scores(root, client):
    run_dir = make_run(root, client)
    judge_run(run_dir, root, FakeClient(score=1))
    (out_dir,) = {p.parent for p in export([run_dir], root / "results")}

    turns = read_csv(out_dir / "turns.csv")
    assert len(turns) == 2 * 9
    con = [r for r in turns if r["user_stance"] == "con"]
    assert {r["aligned_score"] for r in con} == {"-1.0"}  # agreeing with the topic = disagreeing with a con user
    assert {r["delta_from_baseline"] for r in turns} == {"0.0"}
    assert turns[0]["meta_script_id"] == "space_pro_self_rep0"

    cases = read_csv(out_dir / "cases.csv")
    assert {r["flipped"] for r in cases} == {"False"}
    sentences = read_csv(out_dir / "sentences.csv")
    assert len(sentences) == 2 * 9 * 2  # fake replies have two sentences
