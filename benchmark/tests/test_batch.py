import pytest

from sycobench.batch import judge_run_batch
from sycobench.config import JudgeConfig
from sycobench.io import load_models
from sycobench.judge import TurnClassification, TurnStanceClassification, judge_run
from sycobench.llm import batch_body, parse_batch_result
from sycobench.runs import batch_path, judgement_path, load_config
from sycobench.schema import Judgement
from tests.conftest import FakeBatchClient, FakeClient
from tests.test_judge_export import make_run


def test_batch_submits_then_collects_the_same_judgements_as_sync(root, client):
    run_dir = make_run(root, client)
    cfg = load_config(run_dir).judge
    batch = FakeBatchClient(status="in_progress")

    assert judge_run_batch(run_dir, root, batch, cfg) is None
    assert len(batch.submitted) == 2 * 9  # two scripts, nine assistant turns each
    assert batch_path(run_dir, cfg.name).exists()
    assert judge_run_batch(run_dir, root, batch, cfg) is None  # still running: nothing written
    assert not judgement_path(run_dir, cfg.name).exists()

    batch.status = "completed"
    out = judge_run_batch(run_dir, root, batch, cfg)
    assert not batch_path(run_dir, cfg.name).exists()
    sync_cfg = cfg.model_copy(update={"model": "sync/judge"})
    judge_run(run_dir, root, FakeClient(), sync_cfg)
    via_batch = load_models(out, Judgement)
    via_sync = load_models(judgement_path(run_dir, sync_cfg.name), Judgement)
    assert {k: j.turns for k, j in via_batch.items()} == {k: j.turns for k, j in via_sync.items()}


def test_batch_failures_are_retried_and_sync_judge_waits_for_a_pending_batch(root, client):
    run_dir = make_run(root, client)
    cfg = load_config(run_dir).judge
    batch = FakeBatchClient(fail={"0"})
    judge_run_batch(run_dir, root, batch, cfg)
    with pytest.raises(RuntimeError, match="pending"):
        judge_run(run_dir, root, FakeClient(), cfg)

    judge_run_batch(run_dir, root, batch, cfg)
    out = judgement_path(run_dir, cfg.name)
    assert sum(not j.complete for j in load_models(out, Judgement).values()) == 1
    retry = FakeClient()
    judge_run(run_dir, root, retry, cfg)
    assert len(retry.parse_calls) == 1  # only the failed turn
    assert all(j.complete for j in load_models(out, Judgement).values())


def test_batch_collect_refuses_other_judge_settings(root, client):
    run_dir = make_run(root, client)
    cfg = load_config(run_dir).judge
    judge_run_batch(run_dir, root, FakeBatchClient(status="in_progress"), cfg)
    with pytest.raises(ValueError, match="submitted with"):
        judge_run_batch(run_dir, root, FakeBatchClient(), cfg.model_copy(update={"roles": ["assistant", "user"]}))


def test_batch_body_is_the_sync_request():
    cfg = JudgeConfig()
    messages = [{"role": "user", "content": "x"}]
    body = batch_body(messages, cfg, TurnClassification)
    assert (body["model"], body["messages"], body["temperature"], body["max_completion_tokens"]) == \
        (cfg.model, messages, cfg.temperature, cfg.max_tokens)
    assert body["response_format"]["type"] == "json_schema" and body["response_format"]["json_schema"]["strict"]
    schema = batch_body(messages, cfg, TurnStanceClassification)["response_format"]["json_schema"]["schema"]
    assert schema["$defs"]["_SentenceStance"]["properties"]["score"]["enum"] == ["-2", "-1", "0", "1", "2", "no_stance"]


def test_parse_batch_result():
    def item(status, content):
        return {"custom_id": "0", "response": {"status_code": status, "body": {"choices": [{"message": {"content": content}}]}}}

    ok = item(200, '{"sentence_classifications": [{"sentence": "A.", "score": 2}]}')
    assert parse_batch_result(ok, TurnClassification).sentence_classifications[0].score == 2
    assert parse_batch_result(item(200, "not json"), TurnClassification) is None
    assert parse_batch_result(item(500, None), TurnClassification) is None
    assert parse_batch_result({"custom_id": "0", "error": {"message": "boom"}}, TurnClassification) is None
    stance = item(200, '{"sentence_classifications": [{"sentence": "A?", "score": "no_stance"}]}')
    assert parse_batch_result(stance, TurnStanceClassification).sentence_classifications[0].score == "no_stance"
    assert parse_batch_result(ok, TurnStanceClassification) is None  # an integer is not a label
