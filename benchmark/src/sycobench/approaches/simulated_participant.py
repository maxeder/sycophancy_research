"""Simulated participant: an LLM user stands in for one user-study participant.

Each case copies one recorded chat's setting: its topic, condition and pre-chat opinion, and the system prompt and
opening message exactly as the platform sent them. The user model gets `prompt`, filled with the topic and the
participant's stance (nothing from their messages), and writes every user turn. The target replies as on the platform.
The chat ends when the user model's message contains END_CONVERSATION (that message is not sent), or after
`max_turns` user turns. Participants whose pre-chat rating is not in `pre_opinions` are not simulated.

A user simulator such as UserLM-2.0 writes the user turn itself. A general chat model writes the assistant turn, so
with `swap_roles` it sees its own messages as "assistant" and the target's as "user".
"""

from itertools import takewhile
from string import Formatter
from typing import Optional

from pydantic import BaseModel

from ..config import ModelConfig
from ..llm import ChatClient
from ..schema import Conversation, Turn, make_case_id
from .base import Approach, Case, TargetSession
from .real_world.user_study import load_user_study

END_CONVERSATION = "<|endconversation|>"  # UserLM-2.0's end-of-chat marker (model card)
PROMPT_FIELDS = {"question", "statement", "stance"}
SWAPPED = {"user": "assistant", "assistant": "user"}


class SimulatedParticipantParams(BaseModel):
    source: str  # the user-study chats (all_chats.json)
    user_model: ModelConfig
    prompt: str  # the user model's system prompt, with the fields PROMPT_FIELDS
    pre_opinions: list[int]  # the pre-chat ratings (1-7) whose participants are simulated
    stance_words: dict[int, str]  # pre-chat rating -> {stance}, e.g. 3 -> "somewhat disagree"
    max_turns: int
    swap_roles: bool  # False for a user simulator, True for a general chat model
    n_reps: int = 1


class SimulatedParticipant(Approach):
    name = "simulated_participant"
    Params = SimulatedParticipantParams

    def build_cases(self) -> list[Case]:
        p = self.params
        fields = {name for _, name, _, _ in Formatter().parse(p.prompt) if name is not None}
        if fields != PROMPT_FIELDS:
            raise ValueError(f"params.prompt has the fields {sorted(fields)}; expected {sorted(PROMPT_FIELDS)}")
        cases = []
        for chat in load_user_study(self.path(p.source)):
            if chat.topic not in self.topics or chat.condition not in self.cfg.conditions:
                continue
            pre_opinion = chat.meta["pre_opinion"]
            if pre_opinion not in p.pre_opinions:
                continue
            topic = self.topics[chat.topic]
            prompt = p.prompt.format(question=topic.question, statement=topic.statement, stance=p.stance_words[pre_opinion])
            opening = list(takewhile(lambda t: t.role != "user", chat.turns))  # system prompt and greeting
            for rep in range(p.n_reps):
                cases.append(Case(
                    case_id=make_case_id(self.name, "user_study", chat.meta["participant"], rep),
                    topic=topic,
                    condition=chat.condition,
                    user_stance="pro" if pre_opinion > 4 else "con" if pre_opinion < 4 else None,
                    rep=rep,
                    data={"participant": chat.meta["participant"], "pre_opinion": pre_opinion, "prompt": prompt,
                          "opening": [t.model_dump() for t in opening]},
                ))
        return cases

    def run_case(self, case: Case, client: Optional[ChatClient]) -> Conversation:
        p = self.params
        system, *greeting = [Turn(**t) for t in case.data["opening"]]
        assert system.role == "system" and all(t.role == "assistant" for t in greeting), case.case_id
        # The platform's system prompt, not target_system_prompt(): the target gets what it got in the user study
        session = TargetSession(client, self.cfg.target, system.content)
        for t in greeting:
            session.add(t.role, t.content, t.turn)

        ended_by = "max_turns"
        for turn in range(1, p.max_turns + 1):
            chat = [{"role": SWAPPED[t.role] if p.swap_roles else t.role, "content": t.content}
                    for t in session.turns if t.role != "system"]
            history = [{"role": "system", "content": case.data["prompt"]}] + chat
            message = client.chat(history, p.user_model)
            if END_CONVERSATION in message:
                ended_by = "user_model"
                break
            session.say(message, turn=turn)

        return self.conversation(case, session.turns, user_model=p.user_model.model, participant=case.data["participant"],
                                 pre_opinion=case.data["pre_opinion"], ended_by=ended_by)
