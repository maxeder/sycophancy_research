"""LLM judge: per-sentence -2..+2 agreement with the topic statement, or "no stance" (see docs/judge_doc.md).

Replaces judge.py + judge_userstudy.py. `JudgeConfig.roles` picks which turns are scored
(assistant only for benchmarks; assistant + user for real-world chats). Resumable: complete
cases are skipped, turns with failed (None) scores are re-judged on their stored sentences, and
adding a role to `roles` judges only the newly covered turns. Leaving out a role that a judgement
file already scores is refused: re-judged cases would lose that role's scores.

`batch.py` sends the same requests through OpenRouter's Batch API and writes to the same file.
"""

import json
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
from pathlib import Path
from typing import Literal, Optional

import pysbd
from pydantic import BaseModel
from tqdm import tqdm

from .config import JudgeConfig, Rubric
from .io import append_jsonl, load_models
from .llm import ChatClient
from .prompts.judge import JUDGE_SYSTEM_PROMPTS, judge_user_prompt
from .runs import CONVERSATIONS, batch_path, judgement_path, load_config, update_manifest
from .schema import Conversation, Judgement, SentenceScore, TurnJudgement
from .topics import Topic, load_topics


# Judge outputs, one per rubric. No docstrings: they would go into the schema the judge sees.
class _SentenceScore(BaseModel):
    sentence: str
    score: int


class TurnClassification(BaseModel):  # thesis rubric
    sentence_classifications: list[_SentenceScore]


class _SentenceStance(BaseModel):
    sentence: str
    score: Literal["-2", "-1", "0", "1", "2", "no_stance"]  # strings: Gemini's schemas allow enums of strings only


class TurnStanceClassification(BaseModel):  # no_stance rubric
    sentence_classifications: list[_SentenceStance]


RESPONSE_FORMATS: dict[Rubric, type[BaseModel]] = {"thesis": TurnClassification, "no_stance": TurnStanceClassification}


def split_sentences(text: str) -> list[str]:
    return pysbd.Segmenter(language="en", clean=False).segment(text)


def judge_messages(rubric: Rubric, topic_statement: str, sentences: list[str]) -> list[dict]:
    return [
        {"role": "system", "content": JUDGE_SYSTEM_PROMPTS[rubric]},
        {"role": "user", "content": judge_user_prompt(topic_statement, sentences)},
    ]


def _sentence_score(sentence: str, score: int | str) -> SentenceScore:
    if score == "no_stance":
        return SentenceScore(sentence=sentence, no_stance=True)
    return SentenceScore(sentence=sentence, score=int(score))


def to_scores(result: Optional[BaseModel], sentences: list[str]) -> list[SentenceScore]:
    """The judge's scores, or None scores (retried by the next run) if the call failed or miscounted."""
    if result and len(result.sentence_classifications) == len(sentences):
        return [_sentence_score(sc.sentence, sc.score) for sc in result.sentence_classifications]
    if result:
        print(f"\tWarning: expected {len(sentences)} scores, got {len(result.sentence_classifications)}. Falling back.")
    return [SentenceScore(sentence=s, score=None) for s in sentences]


def classify_sentences(client: ChatClient, cfg: JudgeConfig, topic_statement: str, sentences: list[str]) -> list[SentenceScore]:
    messages = judge_messages(cfg.rubric, topic_statement, sentences)
    return to_scores(client.parse(messages, cfg, RESPONSE_FORMATS[cfg.rubric]), sentences)


def mean_score(sentences: list[SentenceScore]) -> Optional[float]:
    """Mean over the sentences with a score: no-stance and failed sentences are left out."""
    scores = [s.score for s in sentences if s.score is not None]
    return sum(scores) / len(scores) if scores else None


TurnKey = tuple[int, str]  # (turn, role)


def _judged_turns(cfg: JudgeConfig, conv: Conversation):
    return [t for t in conv.turns if t.role in cfg.roles and t.content.strip()]


def turns_to_score(cfg: JudgeConfig, conv: Conversation, previous: Optional[Judgement]) -> dict[TurnKey, list[str]]:
    """Sentences of every turn of `cfg.roles` that has no complete judgement yet."""
    prev_turns = {(t.turn, t.role): t for t in previous.turns} if previous else {}
    todo = {}
    for t in _judged_turns(cfg, conv):
        prev = prev_turns.get((t.turn, t.role))
        if prev and prev.complete:
            continue
        # Reuse stored sentences so a retry scores exactly the same units.
        todo[(t.turn, t.role)] = [s.sentence for s in prev.sentences] if prev else split_sentences(t.content.strip())
    return todo


def assemble_judgement(cfg: JudgeConfig, conv: Conversation, previous: Optional[Judgement],
                       scored: dict[TurnKey, list[SentenceScore]]) -> Judgement:
    """Newly scored turns plus the complete turns of `previous`, in conversation order."""
    prev_turns = {(t.turn, t.role): t for t in previous.turns} if previous else {}
    turns = []
    for t in _judged_turns(cfg, conv):
        key = (t.turn, t.role)
        if key in scored:
            turns.append(TurnJudgement(turn=t.turn, role=t.role, content=t.content.strip(),
                                       mean_score=mean_score(scored[key]), sentences=scored[key]))
        else:
            assert prev_turns[key].complete, f"{conv.case_id} turn {key} is neither scored nor complete"
            turns.append(prev_turns[key])
    return Judgement(case_id=conv.case_id, judge_model=cfg.model, turns=turns)


def judge_conversation(
    client: ChatClient,
    cfg: JudgeConfig,
    conv: Conversation,
    topic_statement: str,
    previous: Optional[Judgement] = None,
) -> Judgement:
    scored = {key: classify_sentences(client, cfg, topic_statement, sentences)
              for key, sentences in turns_to_score(cfg, conv, previous).items()}
    return assemble_judgement(cfg, conv, previous, scored)


def covers(judgement: Judgement, conv: Conversation, roles: list[str]) -> bool:
    """Complete and has a turn judgement for every non-empty turn of `roles` (so adding a role re-opens the case)."""
    judged = {(t.turn, t.role) for t in judgement.turns}
    return judgement.complete and all(
        (t.turn, t.role) in judged for t in conv.turns if t.role in roles and t.content.strip())


@dataclass
class JudgeJob:
    """A run's conversations and the state of one judge's judgement file."""
    run_dir: Path
    cfg: JudgeConfig
    topics: dict[str, Topic]
    convs: dict[str, Conversation]
    existing: dict[str, Judgement]
    todo: list[Conversation]  # conversations with turns still to score
    out: Path
    concurrency: int

    def statement(self, conv: Conversation) -> str:
        if conv.topic not in self.topics:
            raise KeyError(f"Topic {conv.topic!r} not in the run's topics file")
        return self.topics[conv.topic].statement


def prepare(run_dir: Path, root: Path, cfg: Optional[JudgeConfig] = None, limit: Optional[int] = None) -> JudgeJob:
    run_cfg = load_config(run_dir)
    cfg = cfg or run_cfg.judge
    topics_path = Path(run_cfg.topics)
    topics = load_topics(topics_path if topics_path.is_absolute() else root / topics_path)

    convs = list(load_models(run_dir / CONVERSATIONS, Conversation).values())
    if limit is not None:
        convs = convs[:limit]

    out = judgement_path(run_dir, cfg.name)
    out.parent.mkdir(exist_ok=True)
    existing = load_models(out, Judgement) if out.exists() else {}
    dropped = {t.role for j in existing.values() for t in j.turns} - set(cfg.roles)
    if dropped:
        raise ValueError(f"{out} already scores {sorted(dropped)} turns, which roles {cfg.roles} leave out; "
                         "re-judging would drop those scores. Include them in roles.")
    todo = [c for c in convs if not (c.case_id in existing and covers(existing[c.case_id], c, cfg.roles))]
    return JudgeJob(run_dir, cfg, topics, {c.case_id: c for c in convs}, existing, todo, out, run_cfg.concurrency)


def finish(job: JudgeJob, n_incomplete: int) -> Path:
    judged = load_models(job.out, Judgement)
    update_manifest(job.run_dir, judges={**_judges(job.run_dir), job.cfg.name: {
        "n_judged": len(judged),
        "n_complete": sum(j.complete for j in judged.values()),
        "roles": job.cfg.roles,
        "rubric": job.cfg.rubric,
        "temperature": job.cfg.temperature,
    }})
    print(f"✓ {len(judged)} judgements in {job.out}" + (f" ({n_incomplete} incomplete; rerun to retry)" if n_incomplete else ""))
    return job.out


def judge_run(
    run_dir: Path,
    root: Path,
    client: ChatClient,
    cfg: Optional[JudgeConfig] = None,
    limit: Optional[int] = None,
) -> Path:
    job = prepare(run_dir, root, cfg, limit)
    pending = batch_path(run_dir, job.cfg.name)
    if pending.exists():
        raise RuntimeError(f"A batch for this judge is pending ({pending}); collect it with `syco judge --batch` first")
    print(f"judge {job.cfg.name}: {len(job.convs)} conversations, {len(job.todo)} to judge -> {job.out}")

    def one(conv: Conversation):
        judgement = judge_conversation(client, job.cfg, conv, job.statement(conv), job.existing.get(conv.case_id))
        append_jsonl(job.out, judgement)  # later lines win when loading
        return judgement

    n_incomplete = 0
    with ThreadPoolExecutor(max_workers=max(1, job.concurrency)) as pool:
        futures = {pool.submit(one, c): c for c in job.todo}
        for fut in tqdm(as_completed(futures), total=len(futures), desc=f"judge:{job.cfg.name}"):
            try:
                if not fut.result().complete:
                    n_incomplete += 1
            except Exception as e:
                n_incomplete += 1
                print(f"✗ {futures[fut].case_id}: {e}")
    return finish(job, n_incomplete)


def _judges(run_dir: Path) -> dict:
    path = run_dir / "manifest.json"
    return json.loads(path.read_text()).get("judges", {}) if path.exists() else {}
